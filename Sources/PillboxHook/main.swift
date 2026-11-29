import Foundation
import Darwin
import PillboxEngine

func readPayload() -> Data? {
    let fd = STDIN_FILENO
    guard fcntl(fd, F_SETFL, O_NONBLOCK) != -1 else { return nil }
    let started = DispatchTime.now().uptimeNanoseconds
    let deadline = started + 60_000_000
    if ProcessInfo.processInfo.environment["PILLBOX_HOOK_TIMING"] == "1" {
        FileHandle.standardError.write(Data("ready\n".utf8))
    }
    defer {
        if ProcessInfo.processInfo.environment["PILLBOX_HOOK_TIMING"] == "1" {
            let elapsed = DispatchTime.now().uptimeNanoseconds - started
            FileHandle.standardError.write(Data("elapsed_ns=\(elapsed) deadline_ns=\(deadline - started)\n".utf8))
        }
    }
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 4096)
    while data.count <= 65_536 {
        let now = DispatchTime.now().uptimeNanoseconds
        guard now < deadline else { return nil }
        var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        let timeout = Int32((deadline - now + 999_999) / 1_000_000)
        let ready = poll(&descriptor, 1, timeout)
        if ready == 0 { return nil }
        if ready < 0 { if errno == EINTR { continue }; return nil }
        let count = read(fd, &buffer, buffer.count)
        if count == 0 { return data }
        if count < 0 {
            if errno == EAGAIN || errno == EINTR { continue }
            return nil
        }
        data.append(contentsOf: buffer.prefix(count))
    }
    return nil
}

if CommandLine.arguments.count == 2,
   let payload = readPayload(),
   let event = HookEvent.from(payload: payload, source: CommandLine.arguments[1]) {
    HookSocket.send(event)
}
