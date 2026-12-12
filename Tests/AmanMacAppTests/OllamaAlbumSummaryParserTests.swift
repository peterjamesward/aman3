import XCTest
@testable import AmanMacApp

final class OllamaAlbumSummaryParserTests: XCTestCase {
    func testParsesAnswerFieldReturnedByModel() throws {
        let parsed = try OllamaAlbumSummary.parse(#"{"answer":"A collection of maps and correspondence."}"#)

        XCTAssertEqual(parsed.summary, "A collection of maps and correspondence.")
    }
}
