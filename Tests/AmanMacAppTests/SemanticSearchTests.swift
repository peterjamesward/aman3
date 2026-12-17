import XCTest
@testable import AmanMacApp

final class SemanticSearchTests: XCTestCase {
    @MainActor
    func testRecentQuestionsPersistDeduplicateAndKeepNewestTen() {
        let suiteName = "aman-recent-semantic-questions-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let recentQuestions = RecentSemanticQuestions(defaults: defaults)

        for index in 0..<RecentSemanticQuestions.maximumCount {
            recentQuestions.record("Question \(index)")
        }
        recentQuestions.record(" question 5 ")

        XCTAssertEqual(recentQuestions.questions.count, RecentSemanticQuestions.maximumCount)
        XCTAssertEqual(recentQuestions.questions.first, "question 5")
        XCTAssertFalse(recentQuestions.questions.contains("Question 5"))
        XCTAssertEqual(
            RecentSemanticQuestions(defaults: defaults).questions,
            recentQuestions.questions
        )
    }

    @MainActor
    func testRecentQuestionsAreIsolatedByWindow() {
        let suiteName = "aman-recent-semantic-questions-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let firstWindow = RecentSemanticQuestions(defaults: defaults, windowID: "window-1")
        let secondWindow = RecentSemanticQuestions(defaults: defaults, windowID: "window-2")

        firstWindow.record("First window question")
        secondWindow.record("Second window question")

        XCTAssertEqual(firstWindow.questions, ["First window question"])
        XCTAssertEqual(secondWindow.questions, ["Second window question"])
        XCTAssertEqual(
            RecentSemanticQuestions(
                defaults: defaults,
                windowID: "window-1"
            ).questions,
            ["First window question"]
        )
    }

    func testSemanticSearchFindsParaphrasedOCRText() throws {
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("aman-semantic-index-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: databaseURL) }
        let store = try OCRIndexStore(databaseURL: databaseURL)
        let relevant = makeDocument(
            asset: "asset-relevant",
            position: 0,
            text: "The man purchased a car after selling his old vehicle."
        )
        try store.upsert(relevant)
        try store.upsert(makeDocument(
            asset: "asset-unrelated",
            position: 1,
            text: "A coastal weather report described sunny skies and strong winds."
        ))

        let result = try SemanticSearchService.search(
            question: "Who bought an automobile?",
            store: store
        )

        XCTAssertTrue(result.usedSemanticEmbeddings)
        XCTAssertEqual(result.sources.first?.id, relevant.id)
    }

    func testOCRTextChunkerPreservesWordsWithinChunkLimit() {
        let words = (0..<180).map { "word\($0)" }
        let chunks = OCRTextChunker.chunks(in: words.joined(separator: " "))

        XCTAssertGreaterThan(chunks.count, 1)
        XCTAssertTrue(chunks.allSatisfy { $0.count <= OCRTextChunker.maximumCharacters })
        XCTAssertEqual(
            chunks.flatMap { $0.split(whereSeparator: \.isWhitespace).map { String($0) } },
            words
        )
    }

    func testHybridRankingRewardsSourcesFoundByBothMethods() {
        let ranking = SemanticSearchRanking.combine(
            semanticIDs: ["shared", "semantic-only"],
            lexicalIDs: ["shared", "keyword-only"],
            limit: 3
        )

        XCTAssertEqual(ranking.first, "shared")
        XCTAssertEqual(Set(ranking), Set(["shared", "semantic-only", "keyword-only"]))
    }

    func testSemanticSearchCardRestoresItsQuestionAndCitations() throws {
        let page = makeDocument(
            asset: "asset-cited",
            position: 0,
            text: "The document records an important decision."
        )
        let card = ContentCard.semanticSearch(
            answer: "The decision was approved.",
            title: "Decision",
            question: "What was approved?",
            citedPages: [page]
        )

        let restored = try JSONDecoder().decode(
            ContentCard.self,
            from: JSONEncoder().encode(card)
        )

        XCTAssertEqual(restored.origin, .semanticSearch)
        XCTAssertEqual(restored.routeQuestion, "What was approved?")
        XCTAssertEqual(restored.citations.map(\.id), [page.id])
    }

    func testRestoredSemanticCardResolvesCitationsToIndexedPages() throws {
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("aman-semantic-index-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: databaseURL) }
        let store = try OCRIndexStore(databaseURL: databaseURL)
        var page = makeDocument(
            asset: "asset-cited",
            position: 0,
            text: "The omphalos was kept at Delphi."
        )
        page.summaryTitle = "The Omphalos of Delphi"
        try store.upsert(page)
        let card = ContentCard.semanticSearch(
            answer: "The stone was kept at Delphi.",
            question: "Where was the stone kept?",
            citedPages: [page]
        )

        let citations = try SemanticSearchService.citedPages(for: card, store: store)

        XCTAssertEqual(citations.map(\.id), [page.id])
        XCTAssertEqual(citations.first?.title, "The Omphalos of Delphi")
        XCTAssertEqual(citations.first?.page.text, page.text)
    }

    private func makeDocument(asset: String, position: Int, text: String) -> OCRSearchDocument {
        OCRSearchDocument(
            id: "\(asset)|album-1",
            sourceAssetIdentifier: asset,
            imageName: "\(asset).jpg",
            hierarchy: ["Archive", "Album"],
            hierarchyIdentifiers: ["folder-1", "album-1"],
            albumPosition: position,
            archiveFields: .parse("Album"),
            text: text,
            textBlocks: [],
            importedAt: Date()
        )
    }
}
