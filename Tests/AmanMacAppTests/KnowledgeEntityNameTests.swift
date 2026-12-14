import XCTest
@testable import AmanMacApp

final class KnowledgeEntityNameTests: XCTestCase {
    func testCanonicalPreservesNumericRangeInAddress() {
        let entity = KnowledgeEntityName.canonical("10-12 High Street")

        XCTAssertEqual(entity?.title, "10-12 High Street")
    }

    func testCanonicalStillRejectsNumericOnlyNamesWithPunctuation() {
        XCTAssertNil(KnowledgeEntityName.canonical("10-12"))
    }
}
