import Foundation
import Darwin
import Testing
@testable import PillboxEngine

@Suite("Hook events")
struct HookTests {
    @Test func fixtureClaudeApproval() throws {
        let fixture = try FixtureTree.load()
        let engine = Engine(sources: [ClaudeSource()], environment: fixture.environment)
        let id = "0000bbbb-0000-4000-8000-000000000001"
        let before = try #require(engine.refresh().sessions.first { $0.sourceSessionID == id && $0.host == .terminal })
        try #require(before.state == .working)

        engine.ingest(HookEvent(version: 1, event: "approval", sessionId: id, cwd: "/Users/dev/harbor",
                                source: "claude", title: nil, pid: nil))

        let after = try #require(engine.refresh().sessions.first { $0.id == before.id })
        #expect(after.state == .needsYou(.approval))
    }

    @Test(arguments: [
        ("tool_use", SessionState.needsYou(.approval)),
        ("tool_result_then_tool_use", .working),
        ("prompt", .working),
        ("tool_result", .working),
        ("end_turn", .done),
    ])
    func claudeApprovalAfterTranscriptWrite(laterRecord: String, expected: SessionState) throws {
        let h = Harness()
        let transcript = Transcript()
        let url = h.writeTranscript(lines: [
            transcript.prompt("Run the checks", at: h.now), transcript.assistant(stopReason: "tool_use", at: h.now),
        ])
        h.processes = [RunningProcess(pid: 42, name: "claude", cwd: transcript.cwd)]
        let engine = h.claudeEngine()
        let before = try #require(engine.refresh().sessions.first { $0.sourceSessionID == transcript.sessionId })
        try #require(before.state == .working)

        h.advance(1)
        engine.ingest(HookEvent(version: 1, event: "approval", sessionId: transcript.sessionId, cwd: transcript.cwd,
                                source: "claude", title: nil, pid: nil))
        try #require(engine.refresh().sessions.first { $0.id == before.id }?.state == .needsYou(.approval))

        h.advance(2)
        let lines = switch laterRecord {
        case "prompt": [transcript.prompt("Try another approach", at: h.now)]
        case "tool_result": [transcript.toolResult(at: h.now)]
        case "tool_use": [transcript.assistant(stopReason: "tool_use", toolID: "toolu_02", at: h.now)]
        case "tool_result_then_tool_use":
            [transcript.toolResult(at: h.now), transcript.assistant(stopReason: "tool_use", toolID: "toolu_02", at: h.now)]
        default: [transcript.assistant(stopReason: laterRecord, at: h.now)]
        }
        h.append(lines, to: url)

        let after = try #require(engine.refresh().sessions.first { $0.id == before.id })
        #expect(after.state == expected)
    }

    @Test func claudeResumeIsKeptWhenTheNextRecordLandsInTheSameRefresh() throws {
        let h = Harness()
        let transcript = Transcript()
        let url = h.writeTranscript(lines: [
            transcript.prompt("Run the checks", at: h.now), transcript.assistant(stopReason: "tool_use", at: h.now),
        ])
        h.processes = [RunningProcess(pid: 42, name: "claude", cwd: transcript.cwd)]
        let engine = h.claudeEngine()
        let before = try #require(engine.refresh().sessions.first { $0.sourceSessionID == transcript.sessionId })

        h.advance(1)
        engine.ingest(HookEvent(version: 1, event: "approval", sessionId: transcript.sessionId, cwd: transcript.cwd,
                                source: "claude", title: nil, pid: nil))
        try #require(engine.refresh().sessions.first { $0.id == before.id }?.state == .needsYou(.approval))

        h.advance(2)
        let resultAt = h.now
        h.advance(1.5)
        h.append([
            transcript.toolResult(at: resultAt), transcript.assistant(stopReason: nil, at: h.now),
        ], to: url)
        #expect(engine.refresh().sessions.first { $0.id == before.id }?.state == .working)

        h.advance(30)
        #expect(engine.refresh().sessions.first { $0.id == before.id }?.state == .working)
    }

    @Test func claudeParallelResultKeepsApprovalUntilTheWholeBatchReturns() throws {
        let h = Harness()
        let transcript = Transcript()
        let url = h.writeTranscript(lines: [
            transcript.prompt("Fetch both pages", at: h.now),
            transcript.assistant(stopReason: nil, toolID: "toolu_A", at: h.now),
            transcript.assistant(stopReason: "tool_use", toolID: "toolu_B", at: h.now),
        ])
        h.processes = [RunningProcess(pid: 42, name: "claude", cwd: transcript.cwd)]
        let engine = h.claudeEngine()
        let before = try #require(engine.refresh().sessions.first { $0.sourceSessionID == transcript.sessionId })

        h.advance(1)
        engine.ingest(HookEvent(version: 1, event: "approval", sessionId: transcript.sessionId, cwd: transcript.cwd,
                                source: "claude", title: nil, pid: nil))
        try #require(engine.refresh().sessions.first { $0.id == before.id }?.state == .needsYou(.approval))

        h.advance(2)
        h.append([transcript.toolResult(id: "toolu_A", at: h.now)], to: url)
        #expect(engine.refresh().sessions.first { $0.id == before.id }?.state == .needsYou(.approval))

        h.advance(2)
        h.append([transcript.toolResult(id: "toolu_B", at: h.now)], to: url)
        #expect(engine.refresh().sessions.first { $0.id == before.id }?.state == .working)
    }

    @Test func aLateClaudeNotificationDoesNotReshowResolvedApproval() throws {
        let h = Harness()
        let transcript = Transcript()
        let file = h.writeTranscript(lines: [
            transcript.prompt("Run the checks", at: h.now),
            transcript.assistant(stopReason: "tool_use", at: h.now),
        ])
        h.processes = [RunningProcess(pid: 42, name: "claude", cwd: transcript.cwd)]
        let engine = h.claudeEngine()
        h.advance(1)
        engine.ingest(HookEvent(version: 1, event: "approval", sessionId: transcript.sessionId,
                                cwd: transcript.cwd, source: "claude", title: nil, pid: nil))
        #expect(engine.refresh().sessions.first?.state == .needsYou(.approval))

        h.advance(2)
        h.append([transcript.toolResult(at: h.now)], to: file)
        #expect(engine.refresh().sessions.first?.state == .working)

        h.advance(4)
        let payload = try JSONSerialization.data(withJSONObject: [
            "session_id": transcript.sessionId, "cwd": transcript.cwd,
            "hook_event_name": "Notification", "notification_type": "permission_prompt",
        ])
        engine.ingest(try #require(HookEvent.from(payload: payload, source: "claude")))
        #expect(engine.refresh().sessions.first?.state == .working)

        h.advance(20)
        engine.ingest(try #require(HookEvent.from(payload: payload, source: "claude")))
        #expect(engine.refresh().sessions.first?.state == .needsYou(.approval))
    }

    @Test func aNewClaudeToolCanStillReportANotificationOnlyApproval() throws {
        let h = Harness()
        let transcript = Transcript()
        let file = h.writeTranscript(lines: [
            transcript.prompt("Run the checks", at: h.now),
            transcript.assistant(stopReason: "tool_use", at: h.now),
        ])
        h.processes = [RunningProcess(pid: 42, name: "claude", cwd: transcript.cwd)]
        let engine = h.claudeEngine()
        h.advance(1)
        engine.ingest(HookEvent(version: 1, event: "approval", sessionId: transcript.sessionId,
                                cwd: transcript.cwd, source: "claude", title: nil, pid: nil))
        #expect(engine.refresh().sessions.first?.state == .needsYou(.approval))
        h.advance(1)
        h.append([transcript.toolResult(at: h.now)], to: file)
        h.advance(1)
        h.append([transcript.assistant(stopReason: "tool_use", toolID: "new-tool", at: h.now)], to: file)
        #expect(engine.refresh().sessions.first?.state == .working)
        h.advance(6)
        engine.ingest(HookEvent(version: 1, event: "permissionNotification", sessionId: transcript.sessionId,
                                cwd: transcript.cwd, source: "claude", title: nil, pid: nil))
        #expect(engine.refresh().sessions.first?.state == .needsYou(.approval))
    }

    @Test func onlyTheRequestingClaudeSubagentCanClearItsApproval() throws {
        let h = Harness()
        let transcript = Transcript()
        let parent = h.writeTranscript(lines: [
            transcript.prompt("Review the change", at: h.now), transcript.agentCall(id: "task", at: h.now),
        ])
        let folder = parent.deletingPathExtension().appendingPathComponent("subagents")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let requesting = folder.appendingPathComponent("agent-a.jsonl")
        let other = folder.appendingPathComponent("agent-b.jsonl")
        let tool = transcript.assistant(stopReason: "tool_use", at: h.now, sidechain: true) + "\n"
        try tool.write(to: requesting, atomically: true, encoding: .utf8)
        try tool.write(to: other, atomically: true, encoding: .utf8)
        h.processes = [RunningProcess(pid: 42, name: "claude", cwd: transcript.cwd)]
        let engine = h.claudeEngine()
        #expect(engine.refresh().sessions.first?.state == .waiting)

        h.advance(1)
        let payload = try JSONSerialization.data(withJSONObject: [
            "session_id": transcript.sessionId, "cwd": transcript.cwd,
            "hook_event_name": "PermissionRequest", "agent_id": "a",
        ])
        engine.ingest(try #require(HookEvent.from(payload: payload, source: "claude")))
        #expect(engine.refresh().sessions.first?.state == .needsYou(.approval))

        h.advance(2)
        h.append([transcript.toolResult(at: h.now)], to: other)
        #expect(engine.refresh().sessions.first?.state == .needsYou(.approval))
        h.append([transcript.toolResult(at: h.now)], to: requesting)
        let snapshot = engine.refresh()
        #expect(snapshot.sessions.count == 1)
        #expect(snapshot.sessions.first?.state == .waiting)
    }

    @Test func hookPIDCannotMoveAnExistingSessionToAnotherDirectory() {
        let h = Harness()
        let transcript = Transcript()
        h.writeTranscript(lines: [transcript.prompt("Run tests", at: h.now)])
        h.processes = [
            RunningProcess(pid: 42, name: "claude", cwd: transcript.cwd),
            RunningProcess(pid: 43, name: "claude", cwd: "/tmp/unrelated"),
        ]
        let engine = h.claudeEngine()
        #expect(engine.refresh().sessions.first?.terminalPID == 42)
        engine.ingest(HookEvent(version: 1, event: "approval", sessionId: transcript.sessionId,
                                cwd: transcript.cwd, source: "claude", title: nil, pid: 43))
        let row = engine.refresh().sessions.first
        #expect(row?.terminalPID == 42)
        #expect(row?.state == .needsYou(.approval))
    }

    @Test func claudeIdlePromptLeavesDoneSessionDone() throws {
        let h = Harness()
        let transcript = Transcript()
        h.writeTranscript(lines: [
            transcript.prompt("Refactor", at: h.now), transcript.assistant(stopReason: "end_turn", at: h.now),
        ])
        h.processes = [RunningProcess(pid: 42, name: "claude", cwd: transcript.cwd)]
        let engine = h.claudeEngine()
        let before = try #require(engine.refresh().sessions.first { $0.sourceSessionID == transcript.sessionId })

        h.advance(1)
        for (name, type) in [("Stop", ""), ("Notification", "idle_prompt")] {
            let payload = try JSONSerialization.data(withJSONObject: [
                "session_id": transcript.sessionId, "cwd": transcript.cwd, "hook_event_name": name, "notification_type": type,
            ])
            if let event = HookEvent.from(payload: payload, source: "claude") { engine.ingest(event) }
            h.advance(60)
        }

        let after = try #require(engine.refresh().sessions.first { $0.id == before.id })
        #expect(after.state == .done)
    }

    @Test(arguments: [
        ("function_call", SessionState.needsYou(.approval)),
        ("function_call_output_then_function_call", .working),
        ("function_call_output", .working),
        ("custom_tool_call_output", .working),
    ])
    func codexApprovalAfterRolloutWrite(laterRecord: String, expected: SessionState) throws {
        let h = Harness()
        let id = "01a226ef-0c48-7c13-b969-6cdb74e5c4b3"
        let cwd = "/Users/dev/atlas"
        let custom = laterRecord == "custom_tool_call_output"
        let url = h.writeRollout(id: id, cwd: cwd, lines: [
            Rollout.taskStarted(at: h.now), Rollout.functionCall(at: h.now, custom: custom),
        ])
        h.processes = [RunningProcess(pid: 42, name: "codex", cwd: cwd, startedAt: h.now)]
        let engine = h.engine()
        let before = try #require(engine.refresh().sessions.first { $0.sourceSessionID == id })
        try #require(before.state == .working)

        h.advance(1)
        engine.ingest(HookEvent(version: 1, event: "approval", sessionId: id, cwd: cwd,
                                source: "codex", title: nil, pid: nil))
        try #require(engine.refresh().sessions.first { $0.id == before.id }?.state == .needsYou(.approval))

        h.advance(2)
        let lines = switch laterRecord {
        case "function_call": [Rollout.functionCall(id: "call_02", at: h.now)]
        case "function_call_output_then_function_call":
            [Rollout.toolOutput(at: h.now), Rollout.functionCall(id: "call_02", at: h.now)]
        default: [Rollout.toolOutput(at: h.now, custom: custom)]
        }
        h.append(lines, to: url)

        let after = try #require(engine.refresh().sessions.first { $0.id == before.id })
        #expect(after.state == expected)
    }

    @Test(arguments: [false, true])
    func codexParallelOutputKeepsApprovalUntilTheWholeBatchReturns(custom: Bool) throws {
        let h = Harness()
        let id = "01a226ef-0c48-7c13-b969-6cdb74e5c4b3"
        let cwd = "/Users/dev/atlas"
        let url = h.writeRollout(id: id, cwd: cwd, lines: [
            Rollout.taskStarted(at: h.now),
            Rollout.functionCall(id: "call_A", at: h.now, custom: custom),
            Rollout.functionCall(id: "call_B", at: h.now, custom: custom),
        ])
        h.processes = [RunningProcess(pid: 42, name: "codex", cwd: cwd, startedAt: h.now)]
        let engine = h.engine()
        let before = try #require(engine.refresh().sessions.first { $0.sourceSessionID == id })

        h.advance(1)
        engine.ingest(HookEvent(version: 1, event: "approval", sessionId: id, cwd: cwd,
                                source: "codex", title: nil, pid: nil))
        try #require(engine.refresh().sessions.first { $0.id == before.id }?.state == .needsYou(.approval))

        h.advance(2)
        h.append([Rollout.toolOutput(id: "call_A", at: h.now, custom: custom)], to: url)
        #expect(engine.refresh().sessions.first { $0.id == before.id }?.state == .needsYou(.approval))

        h.advance(2)
        h.append([Rollout.toolOutput(id: "call_B", at: h.now, custom: custom)], to: url)
        #expect(engine.refresh().sessions.first { $0.id == before.id }?.state == .working)
    }

    @Test func oversizedApprovalWithUnresolvedPIDKeepsLiveBinding() throws {
        let h = Harness()
        let id = "01a226ef-0c48-7c13-b969-6cdb74e5c4b3"
        let cwd = "/" + String(repeating: String(repeating: "p", count: 48) + "/", count: 40) + "atlas"
        h.writeRollout(id: id, cwd: cwd, lines: [Rollout.taskStarted(at: h.now)])
        h.processes = [RunningProcess(pid: 42, name: "codex", cwd: cwd, startedAt: h.now)]
        let engine = h.engine()
        let working = try #require(engine.refresh().sessions.first)
        try #require(working.sourceSessionID == id)
        try #require(working.state == .working && working.terminalPID == 42)

        let path = "/tmp/pb-\(UUID().uuidString).sock"
        let received = expectationBox()
        let listener = try #require(HookSocket.listen(path: path) { event in
            engine.ingest(event)
            received.set(event)
        })
        defer { listener.cancel() }
        h.advance(1)
        HookSocket.send(HookEvent(version: 1, event: "approval", sessionId: id, cwd: cwd,
                                  source: "codex", title: nil, pid: 43), path: path)
        try #require(received.semaphore.wait(timeout: .now() + 1) == .success)
        let event = try #require(received.event)
        #expect(event.cwd.isEmpty && event.pid == 43)

        for refresh in 1...3 {
            let rows = engine.refresh().sessions
            #expect(rows.count == 1)
            let approval = try #require(rows.first { $0.id == working.id })
            #expect(approval.state == .needsYou(.approval), "Refresh \(refresh)")
            #expect(approval.terminalPID == 42, "Refresh \(refresh)")
        }
    }

    @Test func genericHookWithoutPidEndsAfterInactivity() throws {
        let h = Harness()
        let engine = Engine(sources: [], environment: h.environment)
        engine.ingest(HookEvent(version: 1, event: "working", sessionId: "xyz", cwd: "/tmp", source: "gemini", title: nil, pid: nil))
        #expect(try #require(engine.refresh().sessions.first).state == .working)
        h.advance(30 * 60)
        #expect(try #require(engine.refresh().sessions.first).state == .ended)
    }
    @Test(arguments: [
        ("claude", "PermissionRequest", "", SessionState.needsYou(.approval)),
        ("claude", "Notification", "permission_prompt", .needsYou(.approval)),
        ("claude", "Notification", "elicitation_dialog", .needsYou(.input)),
        ("claude", "Notification", "agent_needs_input", .needsYou(.input)),
        ("claude", "Stop", "", .done), ("claude", "SessionEnd", "", .ended),
        ("claude", "UserPromptSubmit", "", .working),
        ("claude", "SessionStart", "", .working),
        ("codex", "SessionStart", "", .working),
        ("codex", "PermissionRequest", "", .needsYou(.approval)),
        ("codex", "Stop", "", .done), ("codex", "UserPromptSubmit", "", .working),
    ])
    func mapping(source: String, name: String, notification: String, expected: SessionState) throws {
        let payload = try JSONSerialization.data(withJSONObject: ["session_id": "abc", "cwd": "/tmp/p", "hook_event_name": name, "notification_type": notification])
        let event = try #require(HookEvent.from(payload: payload, source: source))
        #expect(event.state == expected)
    }

    @Test func idlePromptNotificationIsIgnored() throws {
        let payload = try JSONSerialization.data(withJSONObject: [
            "session_id": "abc", "cwd": "/tmp/p", "hook_event_name": "Notification", "notification_type": "idle_prompt",
        ])
        #expect(HookEvent.from(payload: payload, source: "claude") == nil)
    }

    @Test func unknownSourceCreatesGenericSession() throws {
        let h = Harness()
        h.processes = [RunningProcess(pid: 1, name: "gemini", cwd: "/tmp")]
        let engine = Engine(sources: [], environment: h.environment)
        let event = HookEvent(version: 1, event: "working", sessionId: "xyz", cwd: "/tmp", source: "gemini", title: nil, pid: nil)
        engine.ingest(event)
        let session = try #require(engine.refresh().sessions.first)
        #expect(session.product == .other("gemini"))
        #expect(session.product == .other("gemini"))
    }

    @Test func sessionStartCreatesAndRefreshesWorkingSession() throws {
        let h = Harness()
        h.processes = [RunningProcess(pid: 1, name: "claude", cwd: "/tmp")]
        let engine = Engine(sources: [], environment: h.environment)
        let start = try #require(HookEvent.from(payload: Data(#"{"session_id":"abc","cwd":"/tmp","hook_event_name":"SessionStart"}"#.utf8), source: "claude"))
        engine.ingest(start)
        #expect(engine.refresh().sessions.first?.state == .working)
        let approval = try #require(HookEvent.from(payload: Data(#"{"session_id":"abc","cwd":"/tmp","hook_event_name":"PermissionRequest"}"#.utf8), source: "claude"))
        engine.ingest(approval)
        #expect(engine.refresh().sessions.first?.state == .needsYou(.approval))
        engine.ingest(start)
        #expect(engine.refresh().sessions.first?.state == .working)
    }

    @Test func mergesMatchingSession() throws {
        let h = Harness()
        let source = LiveSource()
        source.set("claude:/tmp/abc.jsonl", .working, at: h.now)
        let engine = Engine(sources: [source], environment: h.environment)
        let event = try #require(HookEvent.from(payload: Data(#"{"session_id":"abc","cwd":"/tmp","hook_event_name":"PermissionRequest"}"#.utf8), source: "claude"))
        engine.ingest(event)
        let sessions = engine.refresh().sessions
        #expect(sessions.count == 1)
        #expect(sessions.first?.state == .needsYou(.approval))
        #expect(sessions.first?.title == "title claude:/tmp/abc.jsonl")
    }
}

@Suite("Hook executable", .serialized)
struct HookExecutableTests {
    func runHook(
        socketPath: String,
        payload: Data = Data(#"{"session_id":"abc","cwd":"/tmp","hook_event_name":"PermissionRequest"}"#.utf8)
    ) throws -> (Int32, TimeInterval) {
        let process = Process()
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        process.executableURL = root.appendingPathComponent(".build/debug/pillbox-hook")
        process.arguments = ["claude"]
        var env = ProcessInfo.processInfo.environment
        env["PILLBOX_HOOK_SOCKET"] = socketPath
        process.environment = env
        let input = Pipe()
        process.standardInput = input
        let start = Date()
        try process.run()
        input.fileHandleForWriting.write(payload)
        try input.fileHandleForWriting.close()
        process.waitUntilExit()
        return (process.terminationStatus, Date().timeIntervalSince(start))
    }

    @Test(arguments: ["open", "closed", "read-error", "missing-socket"])
    func exitsPromptly(input: String) throws {
        let process = Process()
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        process.executableURL = root.appendingPathComponent(".build/debug/pillbox-hook")
        process.arguments = ["claude"]
        var env = ProcessInfo.processInfo.environment
        env["PILLBOX_HOOK_SOCKET"] = "/tmp/pillbox-missing-\(UUID().uuidString).sock"
        env["PILLBOX_HOOK_TIMING"] = "1"
        process.environment = env
        let timing = Pipe()
        process.standardError = timing
        let pipe = Pipe()
        let directory = FileHandle(fileDescriptor: open("/tmp", O_RDONLY), closeOnDealloc: true)
        defer { try? directory.close(); try? pipe.fileHandleForWriting.close() }
        process.standardInput = input == "closed" ? FileHandle.nullDevice : (input == "read-error" ? directory : pipe.fileHandleForReading)
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        try process.run()
        if input == "missing-socket" {
            pipe.fileHandleForWriting.write(Data(#"{"session_id":"abc","cwd":"/tmp","hook_event_name":"Stop"}"#.utf8))
            try pipe.fileHandleForWriting.close()
        }
        // Allow process startup and scheduling contention separately from the hook deadline.
        let result = exited.wait(timeout: .now() + 5)
        if result != .success { process.terminate(); process.waitUntilExit() }
        #expect(result == .success)
        #expect(process.terminationStatus == 0)
        if result == .success {
            let output = String(decoding: timing.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            #expect(output.contains("deadline_ns=60000000"))
            if input == "open" {
                let value = output.components(separatedBy: "elapsed_ns=").last?.split(separator: " ").first.flatMap { UInt64($0) }
                let elapsed = try #require(value)
                // The 60 ms input deadline is measured inside the hook; allow 1 s for OS scheduling.
                #expect(elapsed >= 50_000_000 && elapsed < 1_000_000_000)
            }
        }
    }

    @Test func missingSocketExitsQuickly() throws {
        let (status, duration) = try runHook(socketPath: "/tmp/pillbox-missing-\(UUID().uuidString).sock")
        #expect(status == 0)
        #expect(duration < 1)
    }

    @Test(arguments: [70_000, 2_000_000])
    func deliversLargeStop(size: Int) throws {
        let path = "/tmp/pb-\(UUID().uuidString).sock"
        let received = expectationBox()
        let listener = try #require(HookSocket.listen(path: path) { received.set($0) })
        defer { listener.cancel() }
        let process = Process()
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        process.executableURL = root.appendingPathComponent(".build/debug/pillbox-hook")
        process.arguments = ["claude"]
        var env = ProcessInfo.processInfo.environment
        env["PILLBOX_HOOK_SOCKET"] = path
        process.environment = env
        let input = Pipe()
        process.standardInput = input
        let payload = try JSONSerialization.data(withJSONObject: ["session_id": "abc", "cwd": "/tmp", "hook_event_name": "Stop", "last_assistant_message": String(repeating: "x", count: size)])
        let start = Date()
        try process.run()
        input.fileHandleForWriting.write(payload)
        try input.fileHandleForWriting.close()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
        #expect(Date().timeIntervalSince(start) < 1)
        #expect(received.semaphore.wait(timeout: .now() + 1) == .success)
        #expect(received.event?.state == .done)
    }

    @Test(arguments: [
        (String(repeating: "😀", count: 200), "/tmp"),
        ("a" + String(repeating: "\u{301}", count: 1500), "/tmp"),
        ("title", "/" + String(repeating: "x", count: 1499))
    ])
    func deliversBoundedUnicodeEvent(title: String, cwd: String) throws {
        let path = "/tmp/pb-\(UUID().uuidString).sock"
        let received = expectationBox()
        let listener = try #require(HookSocket.listen(path: path) { received.set($0) })
        defer { listener.cancel() }
        let process = Process()
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        process.executableURL = root.appendingPathComponent(".build/debug/pillbox-hook")
        process.arguments = ["claude"]
        var env = ProcessInfo.processInfo.environment
        env["PILLBOX_HOOK_SOCKET"] = path
        process.environment = env
        let input = Pipe()
        process.standardInput = input
        try process.run()
        input.fileHandleForWriting.write(try JSONSerialization.data(withJSONObject: ["session_id": "abc", "cwd": cwd, "hook_event_name": "Stop", "title": title]))
        try input.fileHandleForWriting.close()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
        #expect(received.semaphore.wait(timeout: .now() + 1) == .success)
        let event = try #require(received.event)
        #expect(try JSONEncoder().encode(event).count <= 1800)
        #expect(event.state == .done)
    }

    @Test func handlesFourMegabyteUnicodeTitleWithoutListener() throws {
        let title = "a" + String(repeating: "\u{301}", count: 2_000_000)
        let payload = try JSONSerialization.data(withJSONObject: [
            "session_id": "abc", "cwd": "/tmp", "hook_event_name": "Stop", "title": title,
        ])
        let (status, elapsed) = try runHook(socketPath: "/tmp/pb-\(UUID().uuidString).sock", payload: payload)
        #expect(status == 0)
        // The release build is measured separately against the 100 ms target.
        #expect(elapsed < 1)
    }

    @Test func deliversEvent() throws {
        let path = "/tmp/pb-\(UUID().uuidString).sock"
        let received = expectationBox()
        let listener = try #require(HookSocket.listen(path: path) { event in received.set(event) })
        defer { listener.cancel() }
        let (status, _) = try runHook(socketPath: path)
        #expect(status == 0)
        #expect(received.semaphore.wait(timeout: .now() + 1) == .success)
        #expect(received.event?.sessionId == "abc")
        #expect(received.event?.state == .needsYou(.approval))
    }

    @Test(arguments: [false, true])
    func longWorkingDirectoryDeliversApproval(usesSessionIDOnly: Bool) throws {
        let h = Harness()
        let component = String(repeating: usesSessionIDOnly ? "🐈‍⬛" : "p", count: 8)
        let cwd = "/" + String(repeating: component + "/", count: 41)
        #expect(cwd.count == 370)
        if !usesSessionIDOnly {
            h.processes = [RunningProcess(pid: 42, name: "claude", cwd: cwd, startedAt: h.now)]
        }
        let engine = h.claudeEngine()
        let path = "/tmp/pb-\(UUID().uuidString).sock"
        let received = expectationBox()
        let listener = try #require(HookSocket.listen(path: path) { event in
            engine.ingest(event)
            received.set(event)
        })
        defer { listener.cancel() }
        let input: [String: Any] = [
            "session_id": "abc", "cwd": cwd, "hook_event_name": "PermissionRequest",
            "title": String(repeating: "🐈‍⬛", count: 200), "pid": 42,
        ]
        let payload = try JSONSerialization.data(withJSONObject: input)
        let (status, _) = try runHook(socketPath: path, payload: payload)
        #expect(status == 0)
        #expect(received.semaphore.wait(timeout: .now() + 1) == .success)
        let event = try #require(received.event)
        #expect(try JSONEncoder().encode(event).count <= 1800)
        #expect(event.sessionId == "abc")
        #expect(event.cwd == (usesSessionIDOnly ? "" : cwd))
        #expect(event.title == nil)
        #expect(event.pid == 42)

        let row = try #require(engine.refresh().sessions.first)
        #expect(row.state == .needsYou(.approval))
        #expect(row.terminalPID == (usesSessionIDOnly ? nil : 42))
        if usesSessionIDOnly {
            #expect(row.project == nil)
            h.advance(Engine.appInactivityEnd - 1)
            #expect(engine.refresh().sessions.first?.state == .needsYou(.approval))
            h.advance(1)
            #expect(engine.refresh().sessions.first?.state == .ended)
        }
    }

    @Test func deliversLongTitleTruncated() throws {
        let path = "/tmp/pb-\(UUID().uuidString).sock"
        let received = expectationBox()
        let listener = try #require(HookSocket.listen(path: path) { received.set($0) })
        defer { listener.cancel() }
        let process = Process()
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        process.executableURL = root.appendingPathComponent(".build/debug/pillbox-hook")
        process.arguments = ["claude"]
        var env = ProcessInfo.processInfo.environment
        env["PILLBOX_HOOK_SOCKET"] = path
        process.environment = env
        let input = Pipe()
        process.standardInput = input
        try process.run()
        input.fileHandleForWriting.write(try JSONSerialization.data(withJSONObject: ["session_id": "abc", "cwd": "/tmp", "hook_event_name": "Stop", "title": String(repeating: "x", count: 3000)]))
        try input.fileHandleForWriting.close()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
        #expect(received.semaphore.wait(timeout: .now() + 1) == .success)
        #expect(received.event?.title == String(repeating: "x", count: 200))
    }
}

private final class expectationBox: @unchecked Sendable {
    let semaphore = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var value: HookEvent?
    var event: HookEvent? { lock.withLock { value } }
    func set(_ event: HookEvent) { lock.withLock { value = event }; semaphore.signal() }
}

private final class SlowSource: AgentSource, @unchecked Sendable {
    let entered = DispatchSemaphore(value: 0)
    let release = DispatchSemaphore(value: 0)
    func sessions(in environment: EngineEnvironment) -> [AgentSession] {
        entered.signal()
        release.wait()
        return []
    }
}

@Test func hookIngestionDoesNotWaitForSourceIO() throws {
    let source = SlowSource()
    let h = Harness()
    let engine = Engine(sources: [source], environment: h.environment)
    let event = try #require(HookEvent.from(payload: Data(#"{"session_id":"abc","cwd":"/tmp","hook_event_name":"PermissionRequest"}"#.utf8), source: "claude"))
    let finished = DispatchSemaphore(value: 0)
    let refreshed = DispatchSemaphore(value: 0)
    Thread.detachNewThread {
        _ = engine.refresh()
        refreshed.signal()
    }
    defer {
        source.release.signal()
        _ = refreshed.wait(timeout: .now() + 5)
    }
    try #require(source.entered.wait(timeout: .now() + 5) == .success)
    Thread.detachNewThread {
        engine.ingest(event)
        finished.signal()
    }
    #expect(finished.wait(timeout: .now() + 5) == .success)
}

@Test func hookOnlySessionEndsAndHidesWithoutProcess() throws {
    let h = Harness()
    let engine = Engine(sources: [], environment: h.environment)
    let event = try #require(HookEvent.from(payload: Data(#"{"session_id":"absent","cwd":"/tmp/project","hook_event_name":"PermissionRequest"}"#.utf8), source: "claude"))
    engine.ingest(event)
    #expect(engine.refresh().sessions.first?.state == .ended)
    h.advance(601)
    #expect(engine.refresh().sessions.isEmpty)
}
