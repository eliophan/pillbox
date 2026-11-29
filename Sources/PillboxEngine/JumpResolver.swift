import Foundation

public enum JumpTarget: Sendable, Hashable {
    case url(URL)
    case terminal(pid: Int32)
    case app(bundleID: String)
}

public enum JumpAction: Sendable, Hashable {
    case url(URL)
    case process(Int32)
    case application(String)
}

public struct JumpResolver {
    public var parent: (Int32) -> Int32?
    public var application: (Int32) -> Bool

    public init(parent: @escaping (Int32) -> Int32?, application: @escaping (Int32) -> Bool) {
        self.parent = parent
        self.application = application
    }

    public func resolve(_ target: JumpTarget) -> JumpAction? {
        switch target {
        case .url(let url): return .url(url)
        case .app(let id): return .application(id)
        case .terminal(let pid):
            var seen: Set<Int32> = []
            var next: Int32? = pid
            while let current = next, current > 1, seen.insert(current).inserted {
                if application(current) { return .process(current) }
                next = parent(current)
            }
            return nil
        }
    }
}

public struct JumpPerformer {
    private let activate: (JumpAction) -> Void

    public init(activate: @escaping (JumpAction) -> Void) { self.activate = activate }
    public func perform(_ action: JumpAction) { activate(action) }
}
