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

    func testProductAbstractContextIncludesMetadataButExcludesEmbeddedContent() {
        let citation = ContentCard.Citation(
            id: "source-id",
            title: "Source title",
            location: "Archive > Folder",
            imageName: "source.jpg",
            sourceAssetIdentifier: "asset-id"
        )
        let askCard = ContentCard(
            id: "ask-card",
            origin: .ask,
            title: "Answer title",
            context: "Search term: radar\nQuestion: How was radar used?",
            content: "PRIVATE_ANSWER_BODY",
            citations: [citation],
            imageName: nil,
            imageAssetIdentifier: nil,
            searchTerm: "radar",
            question: "How was radar used?"
        )
        let knowledgeCard = ContentCard(
            id: "knowledge-card",
            origin: .knowledgeBase,
            title: "Radar",
            context: "Technology",
            content: "PRIVATE_KNOWLEDGE_FACTS",
            citations: [],
            imageName: nil,
            imageAssetIdentifier: nil
        )
        let cards = [
            ProductContentCard(card: askCard, notes: "Focus on the historical context."),
            ProductContentCard(card: knowledgeCard)
        ]

        let context = ProductAbstractPrompt.context(cards: cards)

        XCTAssertFalse(context.contains("Section or chapter title"))
        XCTAssertTrue(context.contains("Type: Ask"))
        XCTAssertTrue(context.contains("Title: Answer title"))
        XCTAssertTrue(context.contains("Search term: radar"))
        XCTAssertTrue(context.contains("Question: How was radar used?"))
        XCTAssertTrue(context.contains("User notes: Focus on the historical context."))
        XCTAssertTrue(context.contains("Source title - Archive > Folder"))
        XCTAssertTrue(context.contains("Type: Knowledge Base"))
        XCTAssertTrue(context.contains("Title: Radar"))
        XCTAssertTrue(context.contains("Context: Technology"))
        XCTAssertFalse(context.contains("PRIVATE_ANSWER_BODY"))
        XCTAssertFalse(context.contains("PRIVATE_KNOWLEDGE_FACTS"))
    }

    func testAlbumSummaryAcceptsJsonAndLabeledText() throws {
        let json = try OllamaAlbumSummary.parse(#"{"summary":"An album of council records."}"#)
        let labeled = try OllamaAlbumSummary.parse("""
        Summary: A provisional Air Ministry manual for supervisors.
        Covers chapters 1–23 and is dated April 1943.
        """)

        XCTAssertEqual(json.summary, "An album of council records.")
        XCTAssertEqual(
            labeled.summary,
            "A provisional Air Ministry manual for supervisors. Covers chapters 1–23 and is dated April 1943."
        )
    }

    func testPageSummaryAcceptsJsonAndLabeledTextWithoutPageNumbers() throws {
        let json = try OllamaPageSummary.parse(
            #"{"title":"Manual","summary":"A concise page summary.","possibleAuthor":"Ada Lovelace","page_number":"iv"}"#
        )
        let noAuthor = try OllamaPageSummary.parse(
            #"{"title":"Untitled","summary":"No author is identified.","possibleAuthor":null}"#
        )
        let summary = try OllamaPageSummary.parse("""
        Title: Scatter and Reflection; Simple Trigonometry
        Possible author: Unknown
        Summary: Discusses scatter, reflection, refraction, interference, and basic trigonometric ratios.
        """)

        XCTAssertEqual(json.title, "Manual")
        XCTAssertEqual(json.summary, "A concise page summary.")
        XCTAssertEqual(json.possibleAuthor, "Ada Lovelace")
        XCTAssertNil(noAuthor.possibleAuthor)
        XCTAssertEqual(summary.title, "Scatter and Reflection; Simple Trigonometry")
        XCTAssertNil(summary.possibleAuthor)
        XCTAssertEqual(
            summary.summary,
            "Discusses scatter, reflection, refraction, interference, and basic trigonometric ratios."
        )
    }

    func testKnowledgeExtractionAcceptsModelEntityAliasesAndTypeVariants() throws {
        let entities = try OllamaKnowledgeExtraction.parse("""
        {"entities":[
          {"name":"London","type":"location"},
          {"title":"Official Secrets Acts","type":"legislation"},
          {"name":"SD 0410","type":"identifier"},
          {"name":"123,456","type":"thing"},
          {"name":"1 2-3","type":"identifier"},
          {"name":"+. 1 2-3","type":"identifier"}
        ]}
        """)

        XCTAssertEqual(entities.map(\.title), ["London", "Official Secrets Acts", "SD 0410"])
        XCTAssertEqual(entities.map(\.type), [.place, .concept, .thing])
        XCTAssertEqual(entities.map(\.observedType), ["location", "legislation", "identifier"])
    }

    func testKnowledgeExtractionAcceptsFencedJSONAndUnrecognizedTypes() throws {
        let entities = try OllamaKnowledgeExtraction.parse("""
        Here are the extracted entities:
        ```json
        {"entities":[
          {"name":"Supervisors' Manual","type":"document"},
          {"name":"Wave Motion","type":"chapter"}
        ]}
        ```
        """)

        XCTAssertEqual(entities.map(\.title), ["Supervisors Manual", "Wave Motion"])
        XCTAssertEqual(entities.map(\.type), [.thing, .other])
        XCTAssertEqual(entities.map(\.observedType), ["document", "chapter"])
    }

    func testSuccessfulResponseDecodeErrorsAreNotRetried() {
        XCTAssertFalse(OllamaServiceError.invalidResponse("Malformed content").isRetryable)
        XCTAssertFalse(OllamaServiceError.httpFailure(statusCode: 400, message: "Bad request").isRetryable)
        XCTAssertTrue(OllamaServiceError.httpFailure(statusCode: 503, message: "Unavailable").isRetryable)
    }

    func testAskAnswerIsLimitedTo300Words() {
        let response = (1...305).map { "word\($0)" }.joined(separator: " ")
        let limited = OllamaAnswerLimit.apply(to: response)

        XCTAssertEqual(limited.split(whereSeparator: \.isWhitespace).count, 300)
        XCTAssertEqual(limited, (1...300).map { "word\($0)" }.joined(separator: " "))
    }

    func testAskAnswerLimitPreservesMarkdownListFormatting() {
        let answer = "Key points:\n\n- First point\n\n- Second point"

        XCTAssertEqual(OllamaAnswerLimit.apply(to: answer), answer)
    }

    func testQuestionAnswerResolvesUniqueValidCitations() throws {
        let response = try OllamaQuestionAnswer.parse(
            #"{"answer":"The page describes a meeting.","cited_pages":[{"result_number":2,"page_title":"Reports"},{"result_number":1,"page_title":"Generated title"},{"result_number":2,"page_title":"Duplicate"},{"result_number":0,"page_title":"Invalid"},{"result_number":9,"page_title":"Out of range"}]}"#
        )
        let pages = [
            makeDocument(id: "first", imageName: "first.jpg", album: "Minutes", summaryTitle: "Stored title"),
            makeDocument(id: "second", imageName: "second.jpg", album: "Reports")
        ]

        let citations = response.citedPages(from: pages)
        XCTAssertEqual(citations.map(\.id), ["second", "first"])
        XCTAssertEqual(citations.map(\.title), ["Reports", "Stored title"])
        XCTAssertEqual(citations.map(\.albumTitle), ["Reports", "Minutes"])
    }

    func testQuestionAnswerParsesConciseOneLineTitle() throws {
        let response = try OllamaQuestionAnswer.parse(
            #"{"title":"  Wavelength   comparison  ","answer":"Wavelength relates to frequency.","cited_pages":[]}"#
        )

        XCTAssertEqual(response.title, "Wavelength comparison")
        XCTAssertEqual(response.answer, "Wavelength relates to frequency.")
    }

    func testCitationStylesFormatSourceDetailsOnSeparateLines() throws {
        let response = try OllamaQuestionAnswer.parse(
            #"{"answer":"The page describes a meeting.","cited_pages":[{"result_number":1,"page_title":"Generated title"}]}"#
        )
        let page = makeDocument(
            id: "first",
            imageName: "first.jpg",
            album: "Minutes",
            summaryTitle: "Meeting record"
        )
        var pageWithAuthor = page
        pageWithAuthor.possibleAuthor = "Ada Lovelace"
        let citation = response.citedPages(from: [pageWithAuthor])[0]

        XCTAssertEqual(citation.formattedCitation(for: .albumTitle), "Minutes")
        XCTAssertEqual(citation.formattedCitation(for: .albumAndPageTitle), "Minutes\nMeeting record")
        XCTAssertEqual(
            citation.formattedCitation(for: .documentAlbumAndAuthor),
            "Meeting record\nMinutes\nAda Lovelace"
        )
        XCTAssertEqual(
            response.citedPages(from: [page])[0].formattedCitation(for: .documentAlbumAndAuthor),
            "Meeting record\nMinutes"
        )
    }

    func testQuestionAnswerRecoversCompleteFieldsFromLengthTruncatedJson() throws {
        let partial = #"{"answer":"The dates are in chronological order.","cited_pages":[{"result_number":1,"page_title":"UK Driving Licence Details"},{"result_number":15,"page_title":"Watch Battery"}"#

        XCTAssertThrowsError(try OllamaQuestionAnswer.parse(partial))

        let response = try OllamaQuestionAnswer.parse(
            partial,
            allowingTruncatedJSON: true
        )
        XCTAssertEqual(response.answer, "The dates are in chronological order.")
        XCTAssertEqual(response.citations.map(\.resultNumber), [1, 15])
        XCTAssertEqual(response.citations.map(\.pageTitle), ["UK Driving Licence Details", "Watch Battery"])
    }

    @MainActor
    func testTimedOutSummaryRequestsAreNotRetried() {
        XCTAssertFalse(SummaryQueueModel.shouldRetry(URLError(.timedOut)))
        XCTAssertTrue(SummaryQueueModel.shouldRetry(URLError(.networkConnectionLost)))
    }

    private func makeDocument(
        id: String,
        imageName: String,
        album: String,
        summaryTitle: String? = nil
    ) -> OCRSearchDocument {
        OCRSearchDocument(
            id: id,
            sourceAssetIdentifier: id,
            imageName: imageName,
            hierarchy: ["Archive", album],
            hierarchyIdentifiers: ["archive", album.lowercased()],
            albumPosition: 0,
            archiveFields: .parse(album),
            text: "",
            textBlocks: [],
            importedAt: Date(),
            summaryTitle: summaryTitle
        )
    }
}
