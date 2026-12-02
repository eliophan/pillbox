import Darwin
import Foundation

/// The live process scan used by the app. Tests inject a fake list instead.
public enum SystemProcesses {
    /// The PID tree, with cwd and arguments collected for the named provider processes.
    public static func list(named names: Set<String> = ["codex", "claude", "opencode", "opencode-cli", "OpenCode"]) -> [RunningProcess] {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/ps")
        task.arguments = ["-axww", "-o", "pid=,ppid=,comm="]
        let pipe = Pipe()
        task.standardOutput = pipe
        guard (try? task.run()) != nil else { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else { return [] }
        let output = String(decoding: data, as: UTF8.self)
        return output.split(separator: "\n").compactMap { line in
            let parts = line.split(maxSplits: 2, whereSeparator: \.isWhitespace)
            guard parts.count == 3, let pid = Int32(parts[0]), let ppid = Int32(parts[1]) else { return nil }
            let executable = parts[2].trimmingCharacters(in: .whitespaces)
            let name = URL(fileURLWithPath: executable).lastPathComponent
            let provider = names.contains(name)
            return RunningProcess(pid: pid, name: name, cwd: provider ? cwd(of: pid) : nil,
                                  ppid: ppid, arguments: provider ? arguments(of: pid) : [],
                                  startedAt: provider ? startTime(of: pid) : nil)
        }
    }

    private static func startTime(of pid: pid_t) -> Date? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return Date(timeIntervalSince1970: Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1_000_000)
    }

    private static func arguments(of pid: pid_t) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return [] }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &bytes, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return [] }

        // Darwin returns argc, the executable path, NUL padding, then argv and the environment.
        let argc = bytes.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
        let payload = bytes[MemoryLayout<Int32>.size..<size]
        guard argc > 0, let pathEnd = payload.firstIndex(of: 0),
              let argvStart = payload[pathEnd...].firstIndex(where: { $0 != 0 }) else { return [] }
        return payload[argvStart...].split(separator: 0, maxSplits: argc, omittingEmptySubsequences: false)
            .prefix(argc).map { String(decoding: $0, as: UTF8.self) }
    }

    public static func parent(of pid: Int32) -> Int32? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return Int32(info.pbi_ppid)
    }

    private static func cwd(of pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        return withUnsafePointer(to: &info.pvi_cdir.vip_path) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
        }
    }
}
