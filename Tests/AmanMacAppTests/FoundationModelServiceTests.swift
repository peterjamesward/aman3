import XCTest
@testable import AmanMacApp

@available(macOS 26.0, *)
final class FoundationModelServiceTests: XCTestCase {
    func testPageSummaryAcceptsFencedJSONLabeledFieldsAndPlainText() throws {
        let jsonSummary = try FoundationModelService.parsePageSummaryResponse("""
            Model response:
            ```json
            {"title":"Field report","summary":"A report describing wartime transport.","author":"Ada Lovelace"}
            ```
            """)
        XCTAssertEqual(jsonSummary.title, "Field report")
        XCTAssertEqual(jsonSummary.summary, "A report describing wartime transport.")
        XCTAssertEqual(jsonSummary.possibleAuthor, "Ada Lovelace")

        let labeledSummary = try FoundationModelService.parsePageSummaryResponse("""
            Title: A field report
            Summary: The record describes a convoy.
            It notes a delay.
            Possible author:
            """)
        XCTAssertEqual(labeledSummary.summary, "The record describes a convoy.\nIt notes a delay.")
        XCTAssertNil(labeledSummary.possibleAuthor)

        let prose = "The letter describes a wartime convoy. It records a delay."
        let plainSummary = try FoundationModelService.parsePageSummaryResponse(prose)
        XCTAssertEqual(plainSummary.title, "The letter describes a wartime convoy.")
        XCTAssertEqual(plainSummary.summary, prose)
    }

    func testAlbumSummaryAcceptsJSONAndPlainText() throws {
        XCTAssertEqual(
            try FoundationModelService.parseAlbumSummaryResponse(
                #"{"answer":"A folder of field reports."}"#
            ).summary,
            "A folder of field reports."
        )
        XCTAssertEqual(
            try FoundationModelService.parseAlbumSummaryResponse("A folder of field reports.").summary,
            "A folder of field reports."
        )
    }

    func testKnowledgeExtractionAcceptsFlexibleFormatsAndExplicitEmptyResult() throws {
        let jsonEntities = try FoundationModelService.parseKnowledgeExtractionResponse("""
            Here are the entities:
            {"entities":[{"name":"Lancaster","category":"aircraft"},{"title":"London","type":"place"}]}
            """)
        XCTAssertEqual(jsonEntities.map(\.title), ["Lancaster", "London"])
        XCTAssertEqual(jsonEntities.map(\.type), [.other, .place])
        XCTAssertEqual(jsonEntities.first?.observedType, "aircraft")

        let labeledEntities = try FoundationModelService.parseKnowledgeExtractionResponse("""
            - person: Winston Churchill
            London (place)
            """)
        XCTAssertEqual(labeledEntities.map(\.title), ["Winston Churchill", "London"])

        let markdownEntities = try FoundationModelService.parseKnowledgeExtractionResponse("""
            | Type | Name |
            | --- | --- |
            | Person | Ada Lovelace |
            """)
        XCTAssertEqual(markdownEntities.map(\.title), ["Ada Lovelace"])
        XCTAssertEqual(markdownEntities.first?.type, .person)

        let untypedEntities = try FoundationModelService.parseKnowledgeExtractionResponse("""
            - Lancaster
            - London
            """)
        XCTAssertEqual(untypedEntities.map(\.title), ["Lancaster", "London"])
        XCTAssertEqual(untypedEntities.first?.type, .other)

        XCTAssertTrue(
            try FoundationModelService.parseKnowledgeExtractionResponse("No useful entities were identified.")
                .isEmpty
        )
        XCTAssertThrowsError(
            try FoundationModelService.parseKnowledgeExtractionResponse("This page has interesting content.")
        )
    }

    func testQuestionAnswerAcceptsJSONLabeledAndPlainProseResponses() throws {
        let pages = [
            makeDocument(id: "one", title: "Convoy report"),
            makeDocument(id: "two", title: "Operations log")
        ]

        let jsonAnswer = try FoundationModelService.parseQuestionAnswerResponse("""
            Answer:
            ```json
            {"title":"Convoy","answer":"The convoy was delayed by weather.","sources":[2,1,2,9]}
            ```
            """, question: "What happened?", using: pages)
        XCTAssertEqual(jsonAnswer.title, "Convoy")
        XCTAssertEqual(jsonAnswer.citations.map(\.resultNumber), [2, 1])

        let labeledAnswer = try FoundationModelService.parseQuestionAnswerResponse("""
            Title: Operations
            Answer: The report records the operation.
            Sources: 2
            """, question: "What happened?", using: pages)
        XCTAssertEqual(labeledAnswer.answer, "The report records the operation.")
        XCTAssertEqual(labeledAnswer.citations.map(\.resultNumber), [2])

        let plainText = "The archive does not establish the answer."
        let proseAnswer = try FoundationModelService.parseQuestionAnswerResponse(
            plainText,
            question: "What happened?",
            using: pages
        )
        XCTAssertEqual(proseAnswer.answer, plainText)
        XCTAssertEqual(proseAnswer.citations.map(\.resultNumber), [1, 2])
    }

    private func makeDocument(id: String, title: String) -> OCRSearchDocument {
        OCRSearchDocument(
            id: id,
            sourceAssetIdentifier: id,
            imageName: "\(id).jpg",
            hierarchy: ["Archive", "Folder"],
            hierarchyIdentifiers: ["archive", "folder"],
            albumPosition: 0,
            archiveFields: .parse("Folder"),
            text: "Archive source text.",
            textBlocks: [],
            importedAt: Date(),
            summaryTitle: title
        )
    }
}
