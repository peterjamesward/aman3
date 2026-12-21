import XCTest
@testable import AmanMacApp

final class FoundationModelServiceTests: XCTestCase {
    func testPageSummaryParsesLabeledModelOutput() throws {
        let summary = try FoundationModelService.parsePageSummaryResponse("""
            Title: Supervisor Manual - Wiring Principles

            Summary: The document explains a wiring diagram and its labeled components.

            PossibleAuthor:
            """)

        XCTAssertEqual(summary.title, "Supervisor Manual - Wiring Principles")
        XCTAssertEqual(summary.summary, "The document explains a wiring diagram and its labeled components.")
        XCTAssertNil(summary.possibleAuthor)
    }

    func testPageSummaryParsesJSONModelOutput() throws {
        let summary = try FoundationModelService.parsePageSummaryResponse("""
            {"title":"Field Report","summary":"A report from the archive.","possibleAuthor":"Ada Lovelace"}
            """)

        XCTAssertEqual(summary.title, "Field Report")
        XCTAssertEqual(summary.summary, "A report from the archive.")
        XCTAssertEqual(summary.possibleAuthor, "Ada Lovelace")
    }

    func testPageSummaryAcceptsPlainTextModelOutput() throws {
        let response = "The menu offers tea, coffee, sandwiches and cakes. It also includes afternoon tea."

        let summary = try FoundationModelService.parsePageSummaryResponse(response)

        XCTAssertEqual(summary.title, "The menu offers tea, coffee, sandwiches and cakes.")
        XCTAssertEqual(summary.summary, response)
        XCTAssertNil(summary.possibleAuthor)
    }

    func testKnowledgeExtractionParsesJSONModelOutput() throws {
        let entities = try FoundationModelService.parseKnowledgeExtractionResponse(
            #"{"entities":[{"title":"Ada Lovelace","type":"person"}]}"#
        )

        XCTAssertEqual(entities, [KnowledgeEntity(title: "Ada Lovelace", type: .person)])
    }

    func testKnowledgeExtractionParsesExplicitlyTypedLines() throws {
        let entities = try FoundationModelService.parseKnowledgeExtractionResponse("""
            - person: Ada Lovelace
            London — place
            Analytical Engine (thing)
            """)

        XCTAssertEqual(
            entities,
            [
                KnowledgeEntity(title: "Ada Lovelace", type: .person),
                KnowledgeEntity(title: "London", type: .place),
                KnowledgeEntity(title: "Analytical Engine", type: .thing)
            ]
        )
    }

    func testKnowledgeExtractionRejectsUnstructuredProseInsteadOfSilentlyDroppingIt() {
        XCTAssertThrowsError(
            try FoundationModelService.parseKnowledgeExtractionResponse(
                "This page contains several names and historical details."
            )
        )
    }

    func testKnowledgeExtractionAcceptsExplicitNoEntitiesResponse() throws {
        XCTAssertTrue(
            try FoundationModelService.parseKnowledgeExtractionResponse("No useful entities were identified.")
                .isEmpty
        )
    }

    func testKnowledgeExtractionSkipsOCRWithoutLettersButKeepsNamesAndTerms() {
        XCTAssertFalse(FoundationModelService.containsKnowledgeBearingText("30"))
        XCTAssertTrue(FoundationModelService.containsKnowledgeBearingText("Goniometer 230°"))
        XCTAssertTrue(FoundationModelService.containsKnowledgeBearingText("R.F.7"))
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

    func testQuestionAnswerResolvesUniqueValidCitations() {
        let response = QuestionAnswer(
            title: "Meeting",
            answer: "The page describes a meeting.",
            citations: [
                .init(resultNumber: 2, pageTitle: "Reports"),
                .init(resultNumber: 1, pageTitle: "Generated title"),
                .init(resultNumber: 2, pageTitle: "Duplicate"),
                .init(resultNumber: 0, pageTitle: "Invalid"),
                .init(resultNumber: 9, pageTitle: "Out of range")
            ],
            sourceResultCount: 2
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

    func testQuestionAnswerDoesNotResolveResultsOutsideThePromptWindow() {
        let response = QuestionAnswer(
            title: "Answer",
            answer: "The page describes a meeting.",
            citations: [.init(resultNumber: 2, pageTitle: "Second page")],
            sourceResultCount: 1
        )

        XCTAssertTrue(response.citedPages(from: [
            makeDocument(id: "first", imageName: "first.jpg", album: "Minutes"),
            makeDocument(id: "second", imageName: "second.jpg", album: "Reports")
        ]).isEmpty)
    }

    func testQuestionAnswerAcceptsPlainProseAndCitesRetrievedSources() throws {
        let response = "The archive includes a reference to Christopher Alexander's book."
        let pages = [
            makeDocument(id: "first", imageName: "first.jpg", album: "Books", summaryTitle: "Book catalogue"),
            makeDocument(id: "second", imageName: "second.jpg", album: "Notes")
        ]

        let answer = try FoundationModelService.parseQuestionAnswerResponse(
            response,
            question: "christopher alexander book",
            using: pages
        )

        XCTAssertEqual(answer.title, "christopher alexander book")
        XCTAssertEqual(answer.answer, response)
        XCTAssertEqual(answer.citations.map(\.resultNumber), [1, 2])
        XCTAssertEqual(answer.citations.map(\.pageTitle), ["Book catalogue", "second.jpg"])
    }

    func testQuestionAnswerParsesLabeledTextAndSourceNumbers() throws {
        let answer = try FoundationModelService.parseQuestionAnswerResponse("""
            Title: Pattern Language
            Answer: The archive references a book by Christopher Alexander.
            Sources: 2
            """, question: "christopher alexander book", using: [
                makeDocument(id: "first", imageName: "first.jpg", album: "Books"),
                makeDocument(id: "second", imageName: "second.jpg", album: "Notes")
            ])

        XCTAssertEqual(answer.title, "Pattern Language")
        XCTAssertEqual(answer.citations.map(\.resultNumber), [2])
        XCTAssertEqual(answer.citations.map(\.pageTitle), ["second.jpg"])
    }

    func testQuestionAnswerSalvagesAnswerFromNonconformingJSON() throws {
        let answer = try FoundationModelService.parseQuestionAnswerResponse(
            #"{"title":"Pattern Language","answer":"The archive references the book.","citations":"1"}"#,
            question: "christopher alexander book",
            using: [
                makeDocument(id: "first", imageName: "first.jpg", album: "Books", summaryTitle: "Book catalogue")
            ]
        )

        XCTAssertEqual(answer.answer, "The archive references the book.")
        XCTAssertEqual(answer.citations.map(\.pageTitle), ["Book catalogue"])
    }

    func testCitationStylesFormatSourceDetailsOnSeparateLines() {
        let page = makeDocument(
            id: "first",
            imageName: "first.jpg",
            album: "Minutes",
            summaryTitle: "Meeting record"
        )
        var pageWithAuthor = page
        pageWithAuthor.possibleAuthor = "Ada Lovelace"
        let response = QuestionAnswer(
            title: "Meeting",
            answer: "The page describes a meeting.",
            citations: [.init(resultNumber: 1, pageTitle: "Generated title")],
            sourceResultCount: 1
        )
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

    func testQuestionAnswerTitleIsNormalizedAndBounded() {
        XCTAssertEqual(QuestionAnswer.normalizedTitle("  Wavelength   comparison  "), "Wavelength comparison")
        XCTAssertEqual(
            QuestionAnswer.normalizedTitle("one two three four five six seven eight nine"),
            "one two three four five six seven eight"
        )
        XCTAssertEqual(QuestionAnswer.normalizedTitle("  "), "Answer")
    }

    func testGeneratedKnowledgeEntityNamesAndTypesAreNormalized() {
        let entities = [
            KnowledgeEntity.normalized(title: "London", type: "location"),
            KnowledgeEntity.normalized(title: "Official Secrets Acts", type: "legislation"),
            KnowledgeEntity.normalized(title: "123,456", type: "thing")
        ].compactMap { $0 }

        XCTAssertEqual(entities.map(\.title), ["London", "Official Secrets Acts"])
        XCTAssertEqual(entities.map(\.type), [.place, .concept])
        XCTAssertEqual(entities.map(\.observedType), ["location", "legislation"])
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
