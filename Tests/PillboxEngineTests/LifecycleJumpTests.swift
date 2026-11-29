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
