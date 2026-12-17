import XCTest
@testable import AmanMacApp

final class AppNavigationHistoryTests: XCTestCase {
    @MainActor
    func testBackForwardAndNewNavigationTruncatesForwardHistory() throws {
        let history = AppNavigationHistory()
        let overview = destination(.overview)
        let browse = destination(.browse)
        let search = destination(.search)

        history.record(overview)
        history.record(browse)
        XCTAssertTrue(history.canGoBack)
        XCTAssertFalse(history.canGoForward)

        history.goBack()
        XCTAssertEqual(history.request?.destination, overview)
        XCTAssertFalse(history.canGoBack)
        XCTAssertTrue(history.canGoForward)
        history.finishApplyingNavigation()

        history.goForward()
        XCTAssertEqual(history.request?.destination, browse)
        history.finishApplyingNavigation()

        history.goBack()
        history.finishApplyingNavigation()
        history.record(search)

        XCTAssertTrue(history.canGoBack)
        XCTAssertFalse(history.canGoForward)
        history.goBack()
        XCTAssertEqual(history.request?.destination, overview)
    }

    private func destination(_ section: AppSection) -> AppNavigationHistory.Destination {
        AppNavigationHistory.Destination(
            section: section,
            contentCard: nil,
            browseSearchQuery: "",
            searchQuery: "",
            semanticSearchQuery: "",
            knowledgeBaseSearchQuery: "",
            searchTermMode: .all
        )
    }
}
