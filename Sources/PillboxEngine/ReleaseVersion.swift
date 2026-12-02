import Foundation

package struct ReleaseVersion: Comparable, CustomStringConvertible, Sendable {
    private let components: [Int]

    package init?(_ value: String) {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, parts.allSatisfy({
            !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) }
        }) else { return nil }
        let numbers = parts.compactMap { Int($0) }
        guard numbers.count == 3 else { return nil }
        components = numbers
    }

    package var description: String { components.map(String.init).joined(separator: ".") }

    package static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.components.lexicographicallyPrecedes(rhs.components)
    }

    package func newestUpdate(in data: Data) throws -> ReleaseVersion? {
        struct Release: Decodable {
            let tag_name: String
            let draft: Bool
        }

        return try JSONDecoder().decode([Release].self, from: data)
            .compactMap { release -> ReleaseVersion? in
                guard !release.draft, release.tag_name.hasPrefix("v"),
                      let version = ReleaseVersion(String(release.tag_name.dropFirst())),
                      release.tag_name == "v\(version)", version > self else { return nil }
                return version
            }
            .max()
    }
}
