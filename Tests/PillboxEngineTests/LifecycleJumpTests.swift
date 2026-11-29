import Foundation
import Testing
@testable import PillboxEngine

@Suite("Lifecycle and jump")
struct LifecycleJumpTests {
    @Test func acknowledgementClearsOnlyCurrentCompletion() {
        let h = Harness()
        let source = LiveSource()
        let engine = Engine(sources: [source], environment: h.environment)
        source.set("a", .done, at: h.now)
        #expect(engine.refresh().sessions.count == 1)
        engine.acknowledgeDone("a")
        #expect(engine.refresh().sessions.isEmpty)
        h.advance(1)
        source.set("a", .working, at: h.now)
        #expect(engine.refresh().sessions.first?.state == .working)
        h.advance(1)
        source.set("a", .done, at: h.now)
        #expect(engine.refresh().sessions.first?.state == .done)
    }

    @Test func processExitOverridesEarlierHook() throws {
        let h = Harness()
        let source = LiveSource()
        let id = "claude:/tmp/abc.jsonl"
        source.set(id, .working, at: h.now)
        let engine = Engine(sources: [source], environment: h.environment)
        let event = try #require(HookEvent.from(payload: Data(#"{"session_id":"abc","cwd":"/tmp","hook_event_name":"Stop"}"#.utf8), source: "claude"))
        engine.ingest(event)
        #expect(engine.refresh().sessions.first?.state == .done)
        h.advance(1)
        source.set(id, .ended, at: h.now)
        #expect(engine.refresh().sessions.first?.state == .ended)
    }

    @Test func desktopDoneUsesLastFileActivity() {
        let h = Harness()
        let url = h.writeRollout(originator: "Codex Desktop", lines: [Rollout.taskStarted(at: h.now), Rollout.taskComplete(at: h.now)])
        let engine = h.engine()
        h.advance(20 * 60)
        h.append([Rollout.tokenCount(at: h.now)], to: url)
        h.advance(20 * 60)
        #expect(engine.refresh().sessions.first?.state == .done)
        h.advance(10 * 60)
        #expect(engine.refresh().sessions.first?.state == .ended)
        h.advance(10 * 60)
        #expect(engine.refresh().sessions.isEmpty)
    }

    @Test func terminalSessionCarriesMatchedProcess() {
        let h = Harness()
        h.writeRollout(lines: [Rollout.taskStarted(at: h.now)])
        h.processes = [RunningProcess(pid: 42, name: "codex", cwd: "/Users/dev/atlas")]
        #expect(h.engine().refresh().sessions.first?.terminalPID == 42)
    }

    @Test func jumpDispatchUsesInjectedSideEffect() {
        var received: JumpAction?
        let perform = JumpPerformer { received = $0 }
        perform.perform(.application("com.anthropic.claudefordesktop"))
        #expect(received == .application("com.anthropic.claudefordesktop"))
    }

    @Test func resolvesJumpTargets() {
        let parents: [Int32: Int32] = [10: 11, 11: 12, 12: 1]
        let apps: Set<Int32> = [12]
        let resolver = JumpResolver(parent: { parents[$0] }, application: { apps.contains($0) })
        #expect(resolver.resolve(.terminal(pid: 10)) == .process(12))
        #expect(resolver.resolve(.terminal(pid: 99)) == nil)
        #expect(resolver.resolve(.app(bundleID: "com.openai.codex")) == .application("com.openai.codex"))
        let url = URL(string: "t3code://threads/e/t")!
        #expect(resolver.resolve(.url(url)) == .url(url))
    }
}
