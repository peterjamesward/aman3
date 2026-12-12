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

    func testPreferredSummaryModelFallsBackToLocalModelWhenUnavailable() {
        let preferredModel = OllamaModel(
            name: OllamaModel.preferredSummarizationModelName,
            capabilities: ["completion"],
            remoteHost: "https://ollama.com"
        )
        let localModel = OllamaModel(name: "qwen2.5", capabilities: ["completion"], remoteHost: nil)

        XCTAssertEqual(
            OllamaModel.preferredSummarizationModel(in: [localModel, preferredModel]),
            OllamaModel.preferredSummarizationModelName
        )
        XCTAssertEqual(OllamaModel.preferredSummarizationModel(in: [localModel]), localModel.name)
        XCTAssertEqual(OllamaModel.preferredSummarizationModel(in: [preferredModel]), preferredModel.name)
        XCTAssertEqual(OllamaModel.preferredSummarizationModel(in: []), "")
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

    func testDocumentSummaryAcceptsJsonAndLabeledText() throws {
        let json = try OllamaDocumentSummary.parse(#"{"title":"Manual","summary":"A concise summary."}"#)
        let labeled = try OllamaDocumentSummary.parse("""
        Title: R.D.F. Supervisor's Manual
        Summary: A provisional Air Ministry manual for supervisors.
        Covers chapters 1–23 and is dated April 1943.
        """)

        XCTAssertEqual(json.title, "Manual")
        XCTAssertEqual(json.summary, "A concise summary.")
        XCTAssertEqual(labeled.title, "R.D.F. Supervisor's Manual")
        XCTAssertEqual(
            labeled.summary,
            "A provisional Air Ministry manual for supervisors. Covers chapters 1–23 and is dated April 1943."
        )
    }

    func testPageSummaryAcceptsLabeledTextAndPageNumber() throws {
        let summary = try OllamaPageSummary.parse("""
        Title: Scatter and Reflection; Simple Trigonometry
        Page: null
        Summary: Discusses scatter, reflection, refraction, interference, and basic trigonometric ratios.
        """)

        XCTAssertEqual(summary.title, "Scatter and Reflection; Simple Trigonometry")
        XCTAssertNil(summary.pageNumber)
        XCTAssertEqual(
            summary.summary,
            "Discusses scatter, reflection, refraction, interference, and basic trigonometric ratios."
        )

        let numbered = try OllamaPageSummary.parse("""
        Title: Manual
        Page: iv
        Summary: A page from a manual.
        """)
        XCTAssertEqual(numbered.pageNumber, "iv")
    }

    func testSuccessfulResponseDecodeErrorsAreNotRetried() {
        XCTAssertFalse(OllamaServiceError.invalidResponse("Malformed content").isRetryable)
        XCTAssertFalse(OllamaServiceError.httpFailure(statusCode: 400, message: "Bad request").isRetryable)
        XCTAssertTrue(OllamaServiceError.httpFailure(statusCode: 503, message: "Unavailable").isRetryable)
    }

    @MainActor
    func testTimedOutSummaryRequestsAreNotRetried() {
        XCTAssertFalse(SummaryQueueModel.shouldRetry(URLError(.timedOut)))
        XCTAssertTrue(SummaryQueueModel.shouldRetry(URLError(.networkConnectionLost)))
    }
}
