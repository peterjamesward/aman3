import XCTest
@testable import AmanMacApp

final class BrowseColumnLayoutTests: XCTestCase {
    func testFirstBrowseLayoutUsesEqualColumnWidths() {
        let ratios = BrowseColumnLayout.ratios(from: "")
        let widths = BrowseColumnLayout.widths(for: ratios, availableWidth: 1_200)
        let expectedWidths: [CGFloat] = [400, 400, 400]

        for (width, expectedWidth) in zip(widths, expectedWidths) {
            XCTAssertEqual(width, expectedWidth, accuracy: 0.001)
        }
    }

    func testSavedRatiosScaleToAvailableWidth() {
        let ratios = BrowseColumnLayout.ratios(from: "0.2,0.3,0.5")

        let widths = BrowseColumnLayout.widths(for: ratios, availableWidth: 1_000)
        let expectedWidths: [CGFloat] = [200, 300, 500]
        for (width, expectedWidth) in zip(widths, expectedWidths) {
            XCTAssertEqual(width, expectedWidth, accuracy: 0.001)
        }
    }

    func testResizingDividerPreservesTotalWidthAndMinimumWidths() {
        let ratios = BrowseColumnLayout.ratios(
            afterResizingDivider: 0,
            by: 90,
            startingRatios: BrowseColumnLayout.defaultRatios,
            availableWidth: 900
        )

        guard let ratios else {
            XCTFail("Expected divider resizing to produce new ratios")
            return
        }
        let widths = BrowseColumnLayout.widths(for: ratios, availableWidth: 900)
        let expectedWidths: [CGFloat] = [390, 210, 300]
        for (width, expectedWidth) in zip(widths, expectedWidths) {
            XCTAssertEqual(width, expectedWidth, accuracy: 0.001)
        }
    }
}
