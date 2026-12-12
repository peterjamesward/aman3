import XCTest
@testable import AmanMacApp

final class OllamaModelTests: XCTestCase {
    func testOnlyTextGenerationModelsAreEligibleForSummarisation() throws {
        let textModel = OllamaModel(name: "qwen2.5", capabilities: ["completion", "tools"], remoteHost: nil)
        let embeddingModel = OllamaModel(
            name: "qwen3-embedding",
            capabilities: ["embedding", "tools"],
            remoteHost: nil
        )
        let legacyModel = OllamaModel(name: "legacy", capabilities: nil, remoteHost: nil)

        XCTAssertTrue(textModel.supportsSummarization)
        XCTAssertFalse(embeddingModel.supportsSummarization)
        XCTAssertTrue(legacyModel.supportsSummarization)

        let cloudModel = try JSONDecoder().decode(
            OllamaModel.self,
            from: Data(#"{"name":"beam:cloud","capabilities":["completion"],"remote_host":"https://ollama.com"}"#.utf8)
        )
        XCTAssertTrue(cloudModel.isCloud)
    }

    func testSummaryPageNumbersAcceptNumericAndTextValues() throws {
        let numeric = try JSONDecoder().decode(
            OllamaPageSummary.self,
            from: Data(#"{"title":"Manual","page_number":330,"summary":"A short summary."}"#.utf8)
        )
        let roman = try JSONDecoder().decode(
            OllamaPageSummary.self,
            from: Data(#"{"title":"Manual","page_number":"iv","summary":"A short summary."}"#.utf8)
        )
        let missing = try JSONDecoder().decode(
            OllamaPageSummary.self,
            from: Data(#"{"title":"Manual","page_number":null,"summary":"A short summary."}"#.utf8)
        )

        XCTAssertEqual(numeric.pageNumber, "330")
        XCTAssertEqual(roman.pageNumber, "iv")
        XCTAssertNil(missing.pageNumber)
    }
}
