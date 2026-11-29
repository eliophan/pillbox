import Foundation
import Darwin
import os

public struct HookEvent: Codable, Sendable {
    public let version: Int
    public let event: String
    public let sessionId: String
    public let cwd: String
    public let source: String
    public let title: String?
    public let pid: Int32?

    public var state: SessionState? {
        switch event {
        case "approval": .needsYou(.approval)
        case "input": .needsYou(.input)
        case "working": .working
        case "done": .done
        case "ended": .ended
        default: nil
        }
    }

    public static func from(payload: Data, source: String) -> HookEvent? {
        guard ["claude", "codex"].contains(source),
              let obj = (try? JSONSerialization.jsonObject(with: payload)) as? [String: Any],
              let id = obj["session_id"] as? String, !id.isEmpty,
              let cwd = obj["cwd"] as? String, !cwd.isEmpty,
              let name = obj["hook_event_name"] as? String else { return nil }
        let event: String
        switch name {
        case "PermissionRequest": event = "approval"
        case "Notification" where source == "claude":
            switch obj["notification_type"] as? String {
            case "permission_prompt": event = "approval"
            case "idle_prompt", "elicitation_dialog", "agent_needs_input": event = "input"
            default: return nil
            }
        case "Stop": event = "done"
        case "SessionEnd" where source == "claude": event = "ended"
        case "UserPromptSubmit", "SessionStart": event = "working"
        default: return nil
        }
        let title = (obj["title"] as? String).map { String($0.prefix(200)) }
        return HookEvent(version: 1, event: event, sessionId: id, cwd: cwd, source: source, title: title, pid: (obj["pid"] as? NSNumber)?.int32Value)
    }
}

public enum HookSocket {
    public static var path: String {
        ProcessInfo.processInfo.environment["PILLBOX_HOOK_SOCKET"] ?? "/tmp/pillbox-\(getuid()).sock"
    }

    private static func address(_ path: String) -> sockaddr_un? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8CString)
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            buffer.copyBytes(from: bytes.map { UInt8(bitPattern: $0) })
        }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        return address
    }

    public static func send(_ event: HookEvent, path: String = path) {
        let encoder = JSONEncoder()
        let limit = 1800
        func encode(cwd: String, title: String?, pid: Int32?) -> Data? {
            try? encoder.encode(HookEvent(version: event.version, event: event.event, sessionId: event.sessionId,
                cwd: cwd, source: event.source, title: title, pid: pid))
        }

        func fittedData() -> Data? {
            if let full = encode(cwd: event.cwd, title: event.title, pid: event.pid), full.count <= limit {
                return full
            }
            if let untitled = encode(cwd: event.cwd, title: nil, pid: event.pid), untitled.count <= limit {
                var title = event.title ?? ""
                while !title.isEmpty {
                    title.removeLast()
                    guard !title.isEmpty else { break }
                    if let data = encode(cwd: event.cwd, title: title, pid: event.pid), data.count <= limit {
                        return data
                    }
                }
                return untitled
            }
            return encode(cwd: "", title: nil, pid: nil)
        }

        guard var addr = address(path), let data = fittedData(), data.count <= limit else { return }
        let fd = socket(AF_UNIX, SOCK_DGRAM, 0)
        guard fd >= 0 else { return }
        defer { close(fd) }
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        data.withUnsafeBytes { bytes in
            withUnsafePointer(to: &addr) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    _ = sendto(fd, bytes.baseAddress, bytes.count, 0, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
        }
    }

    public static func listen(path: String = path, receive: @escaping @Sendable (HookEvent) -> Void) -> DispatchSourceRead? {
        guard var addr = address(path) else { return nil }
        let fd = socket(AF_UNIX, SOCK_DGRAM, 0)
        guard fd >= 0 else { return nil }
        // Only remove a stale socket; never replace another file or a live listener.
        if access(path, F_OK) == 0 {
            let probe = socket(AF_UNIX, SOCK_DGRAM, 0)
            let connected = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(probe, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
            let connectError = errno
            close(probe)
            guard connected != 0, connectError == ECONNREFUSED else { close(fd); return nil }
            var info = stat()
            guard lstat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFSOCK, info.st_uid == getuid() else { close(fd); return nil }
            unlink(path)
        }
        let result = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        guard result == 0 else { close(fd); return nil }
        chmod(path, 0o600)
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: DispatchQueue(label: "pillbox.hooks"))
        source.setEventHandler {
            var bytes = [UInt8](repeating: 0, count: 65536)
            var flags: Int32 = 0
            let count = bytes.withUnsafeMutableBytes { buffer in
                var vector = iovec(iov_base: buffer.baseAddress, iov_len: buffer.count)
                return withUnsafeMutablePointer(to: &vector) { pointer in
                    var message = msghdr()
                    message.msg_iov = pointer
                    message.msg_iovlen = 1
                    let count = recvmsg(fd, &message, 0)
                    flags = message.msg_flags
                    return count
                }
            }
            if flags & MSG_TRUNC != 0 {
                Logger(subsystem: "com.pillbox", category: "hooks").error("Hook frame exceeded 65536 bytes and was truncated")
                return
            }
            guard count > 0, let event = try? JSONDecoder().decode(HookEvent.self, from: Data(bytes.prefix(count))), event.version == 1, event.state != nil, !event.sessionId.isEmpty else { return }
            receive(event)
        }
        source.setCancelHandler { close(fd); unlink(path) }
        source.resume()
        return source
    }
}
