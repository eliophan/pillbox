import Foundation
import Testing
@testable import PillboxEngine

/// The pill and panel behave like Live Activities: a session shows while it is working, waiting or
/// needs the user; a finished one flashes Done and goes; closing its terminal or quitting its app
/// removes it at once.
@Suite("Activity lifetime")
struct ActivityLifetimeTests {
    @Test("closing the terminal removes the session at once")
    func terminalClosed() {
        let h = Harness()
        h.writeRollout(lines: [Rollout.taskStarted(at: h.now)])
        h.processes = [RunningProcess(pid: 42, name: "codex", cwd: "/Users/dev/atlas")]
        let engine = h.engine()
        #expect(engine.refresh().activities.count == 1)

        h.advance(2)
        h.processes = []
        let snapshot = engine.refresh()
        #expect(snapshot.activities.isEmpty)
        #expect(snapshot.sessions.first?.state == .ended)
        #expect(snapshot.pill == .idle)
    }

    @Test("a finished session flashes Done, then leaves the panel")
    func doneFlashesThenGoes() throws {
        let h = Harness()
        let url = h.writeRollout(lines: [Rollout.taskStarted(at: h.now)])
        h.processes = [RunningProcess(pid: 42, name: "codex", cwd: "/Users/dev/atlas")]
        let engine = h.engine()
        _ = engine.refresh()

        h.advance(2)
        h.append([Rollout.taskComplete(at: h.now)], to: url)
        let flash = engine.refresh()
        #expect(flash.activities.first?.state == .done)
        #expect(flash.expand != nil)

        h.advance(5)
        let after = engine.refresh()
        #expect(after.activities.isEmpty)
        #expect(after.sessions.first?.state == .done)
    }

    @Test("a session already done when Pillbox starts is not shown")
    func doneAtLaunchIsHidden() {
        let h = Harness()
        h.writeRollout(lines: [Rollout.taskStarted(at: h.now), Rollout.taskComplete(at: h.now)])
        h.processes = [RunningProcess(pid: 42, name: "codex", cwd: "/Users/dev/atlas")]
        #expect(h.engine().refresh().activities.isEmpty)
    }

    @Test("quitting a desktop app removes its sessions at once")
    func desktopAppQuit() {
        let h = Harness()
        h.writeRollout(originator: "Codex Desktop", lines: [Rollout.taskStarted(at: h.now)])
        h.processes = [RunningProcess(pid: 7, name: "Codex", cwd: nil)]
        let engine = h.engine()
        #expect(engine.refresh().activities.first?.host == .app)

        h.advance(2)
        h.processes = [RunningProcess(pid: 9, name: "Finder", cwd: nil)]
        let snapshot = engine.refresh()
        #expect(snapshot.activities.isEmpty)
        #expect(snapshot.pill == .idle)
    }

    @Test("quitting T3 Code removes its threads at once")
    func t3Quit() {
        let t3 = T3Harness()
        t3.thread("t-1")
        t3.run("t-1", status: "running")
        t3.harness.processes = [RunningProcess(pid: 5, name: "T3 Code (Nightly)", cwd: nil)]
        let engine = t3.engine()
        #expect(engine.refresh().activities.map(\.id) == ["t3:t-1"])

        t3.harness.processes = [RunningProcess(pid: 9, name: "Finder", cwd: nil)]
        #expect(engine.refresh().activities.isEmpty)
    }
}
