import XCTest
@testable import AmanMacApp

final class KrokiDiagramTests: XCTestCase {
    func testRecognizesKrokiLanguagesAndAliases() {
        XCTAssertEqual(KrokiDiagramType(language: "Mermaid"), .mermaid)
        XCTAssertEqual(KrokiDiagramType(language: "dot"), .graphviz)
        XCTAssertEqual(KrokiDiagramType(language: "vega-lite title=chart"), .vegalite)
        XCTAssertNil(KrokiDiagramType(language: "swift"))
        XCTAssertNil(KrokiDiagramType(language: nil))
    }

    func testEndpointAppendsDiagramTypeAndPNGFormatToBasePath() throws {
        let endpoint = try KrokiDiagramRenderer.endpointURL(
            baseURL: "https://diagrams.example/kroki/",
            type: .mermaid
        )

        XCTAssertEqual(endpoint.absoluteString, "https://diagrams.example/kroki/mermaid/png")
    }

    func testEndpointRejectsNonHTTPURLsAndQueryParameters() {
        XCTAssertThrowsError(
            try KrokiDiagramRenderer.endpointURL(baseURL: "file:///tmp/kroki", type: .mermaid)
        )
        XCTAssertThrowsError(
            try KrokiDiagramRenderer.endpointURL(baseURL: "https://kroki.io/?token=x", type: .mermaid)
        )
    }
}
