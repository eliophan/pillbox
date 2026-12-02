import Foundation
import Testing
@testable import PillboxEngine

@Test func releaseSelectionIncludesPreviewsAndComparesNumericVersions() throws {
    let installed = try #require(ReleaseVersion("0.1.9"))
    let data = Data("""
        [
            {"tag_name":"v0.1.10","draft":false,"prerelease":true},
            {"tag_name":"v0.1.9","draft":false},
            {"tag_name":"v0.1.8","draft":false},
            {"tag_name":"v0.2.0","draft":true},
            {"tag_name":"v0.3.0-beta.2","draft":false},
            {"tag_name":"v00.3.0","draft":false}
        ]
        """.utf8)
    #expect(try installed.newestUpdate(in: data)?.description == "0.1.10")
}

@Test func releaseSelectionReturnsNoUpdateForOlderOrEqualVersions() throws {
    let installed = try #require(ReleaseVersion("0.1.1"))
    let data = Data(#"[{"tag_name":"v0.1.0","draft":false},{"tag_name":"v0.1.1","draft":false}]"#.utf8)
    #expect(try installed.newestUpdate(in: data) == nil)
    #expect(throws: DecodingError.self) { try installed.newestUpdate(in: Data("{}".utf8)) }
}
