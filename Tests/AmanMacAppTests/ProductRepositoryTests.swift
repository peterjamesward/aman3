import XCTest
@testable import AmanMacApp

final class ProductRepositoryTests: XCTestCase {
    func testRepositoryPreservesProductCardOrderAndNotes() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ProductRepositoryTests.\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = ProductRepository(directoryURL: directory)
        let first = ProductContentCard(card: makeCard(id: "first", title: "First"), notes: "A note")
        let second = ProductContentCard(card: makeCard(id: "second", title: "Second"))
        let product = Product(
            name: "Travel",
            contentCards: [first, second]
        )

        try repository.save(product)

        XCTAssertEqual(try repository.load(id: product.id), product)
        XCTAssertEqual(try repository.products(), [product])
        XCTAssertEqual(try repository.productCount(), 1)
        XCTAssertEqual(
            product.consolidatedMarkdown,
            "# First\n\n*Folder*\n\nContent first\n\n# Second\n\n*Folder*\n\nContent second"
        )
    }

    func testRenderingHintsExportNormalCodeAndMultilineQuoteMarkdown() {
        let normal = ProductContentCard(card: makeCard(id: "normal", title: "Normal"))
        let code = ProductContentCard(
            card: makeCard(id: "code", title: "Code", content: "let value = ```"),
            renderingHint: .code
        )
        let quote = ProductContentCard(
            card: makeCard(id: "quote", title: "Quote", content: "First line\n\nThird line"),
            renderingHint: .quote
        )
        let product = Product(name: "Styles", contentCards: [normal, code, quote])

        XCTAssertTrue(product.consolidatedMarkdown.contains("Content normal"))
        XCTAssertTrue(product.consolidatedMarkdown.contains("````\nlet value = ```\n````"))
        XCTAssertTrue(product.consolidatedMarkdown.contains("> First line\n>\n> Third line"))
    }

    func testKnowledgeBaseCardsRenderTitleContextAndFactsInProductMarkdown() {
        let card = ContentCard(
            id: "knowledge-base:person-1",
            origin: .knowledgeBase,
            title: "Ada Lovelace",
            context: "Person",
            content: "# Ada Lovelace\n\nA mathematician and writer.",
            citations: [],
            imageName: nil,
            imageAssetIdentifier: nil
        )
        let product = Product(
            name: "People",
            contentCards: [ProductContentCard(card: card)]
        )

        XCTAssertEqual(
            product.consolidatedMarkdown,
            "# Ada Lovelace\n\n*Person*\n\nA mathematician and writer."
        )
    }

    func testMySTRenderingHintsExportCalloutsAdmonitionsSidebarsAndMarginNotes() throws {
        let callout = ProductContentCard(
            card: makeCard(id: "callout", title: "Callout title"),
            renderingHint: .callout
        )
        let admonition = ProductContentCard(
            card: makeCard(id: "admonition", title: "Admonition title"),
            renderingHint: .admonition
        )
        let sidebar = ProductContentCard(
            card: makeCard(id: "sidebar", title: "Sidebar title"),
            renderingHint: .sidebar
        )
        let marginNote = ProductContentCard(
            card: makeCard(id: "margin", title: "Margin title", content: "First line\n:::\nLast line"),
            renderingHint: .marginNote
        )
        let product = Product(
            name: "MyST styles",
            contentCards: [callout, admonition, sidebar, marginNote]
        )

        let markdown = product.consolidatedMarkdown
        let roundTripped = try JSONDecoder().decode(
            ProductContentCard.self,
            from: JSONEncoder().encode(marginNote)
        )
        let emptyCallout = Product(
            name: "Empty callout",
            contentCards: [
                ProductContentCard(
                    card: makeCard(id: "empty", title: "Empty callout", content: ""),
                    renderingHint: .callout
                )
            ]
        )

        XCTAssertTrue(markdown.contains(":::{note} Callout title\nContent callout\n:::"))
        XCTAssertTrue(markdown.contains(":::{admonition} Admonition title\nContent admonition\n:::"))
        XCTAssertTrue(markdown.contains(":::{sidebar} Sidebar title\nContent sidebar\n:::"))
        XCTAssertTrue(markdown.contains("::::{margin} Margin title\nFirst line\n:::\nLast line\n::::"))
        XCTAssertFalse(markdown.contains("# Callout title"))
        XCTAssertEqual(roundTripped, marginNote)
        XCTAssertTrue(emptyCallout.consolidatedMarkdown.contains("# Empty callout"))
    }

    func testCitationLocalitiesCoalesceAtTheSelectedDocumentScope() {
        let citation = makeCitation(id: "source", title: "Record", album: "Family album")
        let first = ProductContentCard(card: makeCard(id: "first", title: "First", citations: [citation]))
        let second = ProductContentCard(card: makeCard(id: "second", title: "Second", citations: [citation]))
        let product = Product(
            name: "Citations",
            chapters: [
                ProductChapter(
                    title: "Chapter one",
                    sections: [
                        ProductSection(title: "Section one", contentCards: [first]),
                        ProductSection(title: "Section two", contentCards: [second])
                    ]
                )
            ],
            usesSections: true,
            usesChapters: true
        )

        let blockMarkdown = product.consolidatedMarkdown(
            citationLocality: .block,
            citationDetailLevel: .albumTitle
        )
        let sectionMarkdown = product.consolidatedMarkdown(
            citationLocality: .section,
            citationDetailLevel: .albumTitle
        )
        let chapterMarkdown = product.consolidatedMarkdown(
            citationLocality: .chapter,
            citationDetailLevel: .albumTitle
        )
        let endMarkdown = product.consolidatedMarkdown(
            citationLocality: .end,
            citationDetailLevel: .albumTitle
        )

        XCTAssertEqual(occurrences(of: "- Family album", in: blockMarkdown), 2)
        XCTAssertEqual(occurrences(of: "[^citation-", in: sectionMarkdown), 4)
        XCTAssertEqual(occurrences(of: "]: Family album", in: sectionMarkdown), 2)
        XCTAssertEqual(occurrences(of: "[^citation-", in: chapterMarkdown), 3)
        XCTAssertEqual(occurrences(of: "]: Family album", in: chapterMarkdown), 1)
        XCTAssertEqual(occurrences(of: "[^citation-", in: endMarkdown), 3)
        XCTAssertEqual(occurrences(of: "]: Family album", in: endMarkdown), 1)
        XCTAssertTrue(endMarkdown.hasSuffix("]: Family album"))
    }

    func testCitationDetailLevelsCoalesceAndOmitUnknownAuthors() {
        let citations = [
            makeCitation(id: "one", title: "Letter", album: "Archive", author: "A. Writer"),
            makeCitation(id: "two", title: "Diary", album: "Archive")
        ]
        let product = Product(
            name: "Citation details",
            contentCards: [
                ProductContentCard(card: makeCard(id: "card", title: "Card", citations: citations))
            ]
        )

        let albumOnly = product.consolidatedMarkdown(
            citationLocality: .block,
            citationDetailLevel: .albumTitle
        )
        let documentAndAlbum = product.consolidatedMarkdown(
            citationLocality: .block,
            citationDetailLevel: .documentAndAlbum
        )
        let withAuthorWhenKnown = product.consolidatedMarkdown(
            citationLocality: .block,
            citationDetailLevel: .documentAuthorAndAlbum
        )

        XCTAssertEqual(occurrences(of: "- Archive", in: albumOnly), 1)
        XCTAssertTrue(documentAndAlbum.contains("- Letter — Archive"))
        XCTAssertTrue(documentAndAlbum.contains("- Diary — Archive"))
        XCTAssertTrue(withAuthorWhenKnown.contains("- Letter, A. Writer — Archive"))
        XCTAssertTrue(withAuthorWhenKnown.contains("- Diary — Archive"))
        XCTAssertFalse(withAuthorWhenKnown.contains("Unknown author"))
    }

    func testCitationMetadataDecodesWhenReadingLegacyCards() throws {
        let citation = makeCitation(id: "source", title: "Record", album: "Album", author: "Author")
        let card = makeCard(id: "card", title: "Card", citations: [citation])
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(card)) as? [String: Any]
        )
        var encodedCitations = try XCTUnwrap(object["citations"] as? [[String: Any]])
        encodedCitations[0].removeValue(forKey: "albumTitle")
        encodedCitations[0].removeValue(forKey: "author")
        object["citations"] = encodedCitations

        let decoded = try JSONDecoder().decode(
            ContentCard.self,
            from: JSONSerialization.data(withJSONObject: object)
        )

        XCTAssertNil(decoded.citations[0].albumTitle)
        XCTAssertNil(decoded.citations[0].author)
    }

    func testLegacyProductCardDefaultsMissingRenderingHintToNormal() throws {
        let card = ProductContentCard(card: makeCard(id: "legacy", title: "Legacy"))
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(card)) as? [String: Any]
        )
        object.removeValue(forKey: "renderingHint")
        object.removeValue(forKey: "source")
        let data = try JSONSerialization.data(withJSONObject: object)

        let decoded = try JSONDecoder().decode(ProductContentCard.self, from: data)

        XCTAssertEqual(decoded.renderingHint, .normal)
        XCTAssertNil(decoded.source)
        XCTAssertEqual(decoded, ProductContentCard(id: card.id, card: card.card))
    }

    func testProductCardSourcePersists() throws {
        let card = ProductContentCard(
            card: makeCard(id: "source-card", title: "Source card"),
            source: .contentCards
        )

        let decoded = try JSONDecoder().decode(
            ProductContentCard.self,
            from: JSONEncoder().encode(card)
        )

        XCTAssertEqual(decoded.source, .contentCards)
    }

    func testSourceBackedProductCardsCannotBeDuplicated() {
        let sourceCard = ProductContentCard(
            card: makeCard(id: "source-card", title: "Source card"),
            source: .contentCards
        )
        var product = Product(name: "Source-backed", contentCards: [sourceCard])

        XCTAssertFalse(product.duplicateCard(sourceCard.id))
        XCTAssertEqual(product.contentCards, [sourceCard])
    }

    func testResearchNoteCreatesStableProductSourceCard() {
        let workspaceID = UUID()
        let citation = ContentCard.Citation(
            id: "photo-1",
            title: "Image title",
            location: "Research › Folder",
            imageName: "image.jpg",
            sourceAssetIdentifier: "asset-1",
            albumTitle: "Folder"
        )
        let note = ResearchNote(
            workspaceID: workspaceID,
            photoID: "photo-1",
            markdown: "Research note content",
            createdAt: Date(timeIntervalSince1970: 10),
            updatedAt: Date(timeIntervalSince1970: 20),
            citation: citation
        )

        let card = ContentCard.researchNote(note)

        XCTAssertEqual(card.id, "research-note:\(note.id)")
        XCTAssertEqual(card.origin, .researchNote)
        XCTAssertEqual(card.title, "Folder — Image title")
        XCTAssertEqual(card.context, citation.location)
        XCTAssertEqual(card.content, note.markdown)
        XCTAssertEqual(card.citations, [citation])
        XCTAssertEqual(card.sourceIdentifier, note.id)

        let product = Product(name: "Research", contentCards: [ProductContentCard(card: card)])
        XCTAssertTrue(product.consolidatedMarkdown.contains("Folder — Image title"))
        XCTAssertTrue(product.consolidatedMarkdown.contains(note.markdown))
    }

    func testPastedImageIsPersistedAndIncludedInMarkdownOutput() throws {
        let imageData = Data([0, 1, 2, 3])
        let card = ProductContentCard(card: .pasted(imagePNGData: imageData))
        let product = Product(name: "Pasted image", contentCards: [card])
        let decoded = try JSONDecoder().decode(
            Product.self,
            from: JSONEncoder().encode(product)
        )

        XCTAssertEqual(decoded, product)
        XCTAssertTrue(decoded.consolidatedMarkdown.contains(
            "![Pasted image](data:image/png;base64,\(imageData.base64EncodedString()))"
        ))
    }

    func testOneCardCanAppearTwiceWithIndependentRenderingHints() throws {
        let occurrence = ProductContentCard(
            card: makeCard(id: "reused", title: "Shared"),
            notes: "Keep these notes",
            renderingHint: .quote
        )
        var product = Product(name: "Repeated card", contentCards: [occurrence])

        XCTAssertTrue(product.duplicateCard(occurrence.id))

        var occurrences = product.chapters[0].sections[0].contentCards
        XCTAssertEqual(occurrences.count, 2)
        XCTAssertEqual(occurrences[0].card.id, occurrences[1].card.id)
        XCTAssertNotEqual(occurrences[0].id, occurrences[1].id)
        XCTAssertEqual(occurrences[1].notes, "Keep these notes")
        XCTAssertEqual(occurrences[1].renderingHint, .quote)

        occurrences[0].renderingHint = .quote
        occurrences[1].renderingHint = .code
        product.chapters[0].sections[0].contentCards = occurrences

        XCTAssertTrue(product.consolidatedMarkdown.contains("> Content reused"))
        XCTAssertTrue(product.consolidatedMarkdown.contains("```\nContent reused\n```"))
    }

    func testLegacyFlatProductDecodesIntoDefaultHierarchy() throws {
        let first = ProductContentCard(card: makeCard(id: "legacy", title: "Legacy card"))
        let productID = UUID()
        let oldContentCards = try JSONEncoder().encode([first])
        let legacyObject: [String: Any] = [
            "id": productID.uuidString,
            "name": "Legacy",
            "contentCards": try JSONSerialization.jsonObject(with: oldContentCards)
        ]
        let data = try JSONSerialization.data(withJSONObject: legacyObject)

        let product = try JSONDecoder().decode(Product.self, from: data)

        XCTAssertEqual(product.id, productID)
        XCTAssertEqual(product.contentCards, [first])
        XCTAssertEqual(product.chapters.count, 1)
        XCTAssertEqual(product.chapters[0].title, "Chapter 1")
        XCTAssertEqual(product.chapters[0].sections.count, 1)
        XCTAssertEqual(product.chapters[0].sections[0].title, "Section 1")
        XCTAssertFalse(product.usesSections)
        XCTAssertFalse(product.usesChapters)
    }

    func testOlderHierarchicalProductInfersVisibleLevels() throws {
        let first = ProductContentCard(card: makeCard(id: "first", title: "First"))
        let product = Product(
            name: "Travel",
            chapters: [
                ProductChapter(
                    title: "Opening",
                    sections: [
                        ProductSection(title: "Arrival", contentCards: [first]),
                        ProductSection(title: "Departure", contentCards: [])
                    ]
                )
            ]
        )
        var oldObject = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(product)) as? [String: Any]
        )
        oldObject.removeValue(forKey: "usesSections")
        oldObject.removeValue(forKey: "usesChapters")
        let data = try JSONSerialization.data(withJSONObject: oldObject)

        let decoded = try JSONDecoder().decode(Product.self, from: data)

        XCTAssertTrue(decoded.usesSections)
        XCTAssertTrue(decoded.usesChapters)
        XCTAssertTrue(decoded.consolidatedMarkdown.contains("# Opening"))
        XCTAssertTrue(decoded.consolidatedMarkdown.contains("## Arrival"))
    }

    func testSplitSectionKeepsTheCardSequenceAndLeavesAbstractsBlank() throws {
        let first = ProductContentCard(card: makeCard(id: "first", title: "First"))
        let second = ProductContentCard(card: makeCard(id: "second", title: "Second"))
        let third = ProductContentCard(card: makeCard(id: "third", title: "Third"))
        var product = Product(name: "Travel", contentCards: [first, second, third])

        XCTAssertTrue(product.splitSection(after: first.id))

        XCTAssertEqual(product.contentCards, [first, second, third])
        XCTAssertEqual(product.chapters[0].sections.count, 2)
        XCTAssertEqual(product.chapters[0].sections[0].contentCards, [first])
        XCTAssertEqual(product.chapters[0].sections[1].contentCards, [second, third])
        XCTAssertEqual(product.chapters[0].title, "Chapter 1")
        XCTAssertEqual(product.chapters[0].abstract, "")
        XCTAssertEqual(product.chapters[0].sections[0].title, "Section 1")
        XCTAssertEqual(product.chapters[0].sections[0].abstract, "")
        XCTAssertEqual(product.chapters[0].sections[1].title, "Section 2")
        XCTAssertEqual(product.chapters[0].sections[1].abstract, "")
        XCTAssertTrue(product.usesSections)
        XCTAssertFalse(product.usesChapters)
    }

    func testAddingSectionCreatesAnEditableEmptyGroupAfterSelectedSection() throws {
        let first = ProductContentCard(card: makeCard(id: "first", title: "First"))
        var product = Product(name: "Travel", contentCards: [first])
        let originalSection = try XCTUnwrap(product.chapters[0].sections.first)

        product.addSection(after: originalSection.id)

        XCTAssertEqual(product.chapters[0].sections.count, 2)
        XCTAssertEqual(product.chapters[0].sections[0], originalSection)
        XCTAssertEqual(product.chapters[0].sections[1].title, "Section 2")
        XCTAssertTrue(product.chapters[0].sections[1].contentCards.isEmpty)
        XCTAssertEqual(product.chapters[0].sections[1].abstract, "")
        XCTAssertTrue(product.usesSections)
    }

    func testAddingChapterCreatesAnEditableEmptyGroupAfterSelectedChapter() throws {
        let first = ProductContentCard(card: makeCard(id: "first", title: "First"))
        var product = Product(name: "Travel", contentCards: [first])
        let originalChapter = try XCTUnwrap(product.chapters.first)

        product.addChapter(after: originalChapter.id)

        XCTAssertEqual(product.chapters.count, 2)
        XCTAssertEqual(product.chapters[0], originalChapter)
        XCTAssertEqual(product.chapters[1].title, "Chapter 2")
        XCTAssertEqual(product.chapters[1].sections.count, 1)
        XCTAssertTrue(product.chapters[1].sections[0].contentCards.isEmpty)
        XCTAssertEqual(product.chapters[1].abstract, "")
        XCTAssertEqual(product.chapters[1].sections[0].abstract, "")
        XCTAssertTrue(product.usesSections)
        XCTAssertTrue(product.usesChapters)
    }

    func testMovingCardAcrossSectionBoundaryChangesOnlyThatCardOwnership() throws {
        let first = ProductContentCard(card: makeCard(id: "first", title: "First"))
        let moving = ProductContentCard(card: makeCard(id: "moving", title: "Moving"))
        let next = ProductContentCard(card: makeCard(id: "next", title: "Next"))
        let last = ProductContentCard(card: makeCard(id: "last", title: "Last"))
        let firstSection = ProductSection(title: "First section", contentCards: [first, moving])
        let secondSection = ProductSection(title: "Second section", contentCards: [next, last])
        var product = Product(
            name: "Travel",
            chapters: [
                ProductChapter(title: "Chapter", sections: [firstSection, secondSection])
            ]
        )

        XCTAssertTrue(product.moveCard(moving.id, by: 1))

        XCTAssertEqual(product.chapters[0].sections[0].contentCards, [first])
        XCTAssertEqual(product.chapters[0].sections[1].contentCards, [next, moving, last])
        XCTAssertEqual(product.contentCards, [first, next, moving, last])
    }

    func testMovingCardRelativeToAnotherWorksAcrossChapterBoundaries() throws {
        let first = ProductContentCard(card: makeCard(id: "first", title: "First"))
        let moving = ProductContentCard(card: makeCard(id: "moving", title: "Moving"))
        let target = ProductContentCard(card: makeCard(id: "target", title: "Target"))
        let last = ProductContentCard(card: makeCard(id: "last", title: "Last"))
        let firstSection = ProductSection(title: "First section", contentCards: [first, moving])
        let secondSection = ProductSection(title: "Second section", contentCards: [target, last])
        var product = Product(
            name: "Travel",
            chapters: [
                ProductChapter(title: "Chapter one", sections: [firstSection]),
                ProductChapter(title: "Chapter two", sections: [secondSection])
            ]
        )

        XCTAssertTrue(product.moveCard(moving.id, relativeTo: target.id, after: true))

        XCTAssertEqual(product.contentCards, [first, target, moving, last])
        XCTAssertEqual(product.chapters[0].sections[0].contentCards, [first])
        XCTAssertEqual(product.chapters[1].sections[0].contentCards, [target, moving, last])
        XCTAssertFalse(product.moveCard(moving.id, relativeTo: moving.id, after: true))
    }

    func testMovingCardToAnotherSectionTransfersOwnership() throws {
        let card = ProductContentCard(card: makeCard(id: "moving", title: "Moving"))
        let destination = ProductSection(title: "Destination")
        var product = Product(
            name: "Travel",
            chapters: [
                ProductChapter(
                    title: "Chapter",
                    sections: [
                        ProductSection(title: "Source", contentCards: [card]),
                        destination
                    ]
                )
            ]
        )

        XCTAssertTrue(product.moveCard(card.id, toSectionID: destination.id))

        XCTAssertTrue(product.chapters[0].sections[0].contentCards.isEmpty)
        XCTAssertEqual(product.chapters[0].sections[1].contentCards, [card])
    }

    func testEmptySectionsAndChaptersCanBeRemovedButNonemptyGroupsRemain() throws {
        let card = ProductContentCard(card: makeCard(id: "kept", title: "Kept"))
        var product = Product(name: "Travel", contentCards: [card])
        let originalChapter = try XCTUnwrap(product.chapters.first)
        let originalSection = try XCTUnwrap(originalChapter.sections.first)
        product.addSection(after: originalSection.id)
        let emptySection = try XCTUnwrap(product.chapters[0].sections.last)
        product.addChapter(after: originalChapter.id)
        let emptyChapter = try XCTUnwrap(product.chapters.first(where: { $0.id != originalChapter.id }))

        XCTAssertTrue(product.removeEmptySection(emptySection.id))
        XCTAssertFalse(product.removeEmptySection(originalSection.id))
        XCTAssertTrue(product.removeEmptyChapter(emptyChapter.id))
        XCTAssertFalse(product.removeEmptyChapter(originalChapter.id))
        XCTAssertEqual(product.chapters, [originalChapter])
    }

    func testSplitDoesNotOverwriteManuallyEditedTitlesOrAbstracts() throws {
        let first = ProductContentCard(card: makeCard(id: "first", title: "First"))
        let second = ProductContentCard(card: makeCard(id: "second", title: "Second"))
        var product = Product(
            name: "Travel",
            chapters: [
                ProductChapter(
                    title: "My chapter",
                    abstract: "Chapter overview",
                    sections: [
                        ProductSection(
                            title: "My section",
                            abstract: "Section introduction",
                            contentCards: [first, second]
                        )
                    ]
                )
            ]
        )

        XCTAssertTrue(product.splitSection(after: first.id))

        XCTAssertEqual(product.chapters[0].title, "My chapter")
        XCTAssertEqual(product.chapters[0].abstract, "Chapter overview")
        XCTAssertEqual(product.chapters[0].sections[0].title, "My section")
        XCTAssertEqual(product.chapters[0].sections[0].abstract, "Section introduction")
    }

    func testSuggestedAbstractCanBeAppliedOnlyOnceWithoutOverwritingEdits() throws {
        let section = ProductSection(title: "Section")
        let chapter = ProductChapter(title: "Chapter", sections: [section])
        var product = Product(name: "Travel", chapters: [chapter])

        XCTAssertTrue(product.setSectionAbstractIfEmpty("Generated section", for: section.id))
        XCTAssertFalse(product.setSectionAbstractIfEmpty("Another suggestion", for: section.id))
        XCTAssertTrue(product.setChapterAbstractIfEmpty("Generated chapter", for: chapter.id))
        XCTAssertFalse(product.setChapterAbstractIfEmpty("Another suggestion", for: chapter.id))

        XCTAssertEqual(product.chapters[0].sections[0].abstract, "Generated section")
        XCTAssertEqual(product.chapters[0].abstract, "Generated chapter")

        product.chapters[0].sections[0].abstract = "User section edit"
        product.chapters[0].abstract = "User chapter edit"
        XCTAssertFalse(product.setSectionAbstractIfEmpty("Late result", for: section.id))
        XCTAssertFalse(product.setChapterAbstractIfEmpty("Late result", for: chapter.id))
        XCTAssertEqual(product.chapters[0].sections[0].abstract, "User section edit")
        XCTAssertEqual(product.chapters[0].abstract, "User chapter edit")
    }

    func testSplitChapterMovesTrailingContentWithoutChangingOrder() throws {
        let first = ProductContentCard(card: makeCard(id: "first", title: "First"))
        let second = ProductContentCard(card: makeCard(id: "second", title: "Second"))
        let third = ProductContentCard(card: makeCard(id: "third", title: "Third"))
        let laterSection = ProductSection(title: "Later", contentCards: [third])
        var product = Product(
            name: "Travel",
            chapters: [
                ProductChapter(
                    title: "Original",
                    sections: [
                        ProductSection(title: "Opening", contentCards: [first, second]),
                        laterSection
                    ]
                )
            ]
        )

        XCTAssertTrue(product.splitChapter(after: first.id))

        XCTAssertEqual(product.contentCards, [first, second, third])
        XCTAssertEqual(product.chapters.count, 2)
        XCTAssertEqual(product.chapters[0].sections.flatMap(\.contentCards), [first])
        XCTAssertEqual(product.chapters[1].sections.flatMap(\.contentCards), [second, third])
        XCTAssertEqual(product.chapters[1].sections[0].title, "Section 1")
        XCTAssertEqual(product.chapters[0].abstract, "")
        XCTAssertEqual(product.chapters[1].abstract, "")
        XCTAssertTrue(product.chapters.flatMap(\.sections).allSatisfy(\.abstract.isEmpty))
        XCTAssertEqual(product.chapters[1].sections[1].id, laterSection.id)
        XCTAssertTrue(product.usesSections)
        XCTAssertTrue(product.usesChapters)
    }

    func testSplitChapterAtSectionBoundaryMovesTheRemainingSections() throws {
        let first = ProductContentCard(card: makeCard(id: "first", title: "First"))
        let second = ProductContentCard(card: makeCard(id: "second", title: "Second"))
        let opening = ProductSection(title: "Opening", contentCards: [first])
        let later = ProductSection(title: "Later", contentCards: [second])
        var product = Product(
            name: "Travel",
            chapters: [ProductChapter(title: "Original", sections: [opening, later])]
        )

        XCTAssertTrue(product.splitChapter(beforeSectionID: later.id))

        XCTAssertEqual(product.chapters.count, 2)
        XCTAssertEqual(product.chapters[0].sections, [opening])
        XCTAssertEqual(product.chapters[1].sections, [later])
        XCTAssertTrue(product.chapters.allSatisfy(\.abstract.isEmpty))
        XCTAssertTrue(product.chapters.flatMap(\.sections).allSatisfy(\.abstract.isEmpty))
        XCTAssertEqual(product.contentCards, [first, second])
    }

    private func makeCard(
        id: String,
        title: String,
        content: String? = nil,
        citations: [ContentCard.Citation] = []
    ) -> ContentCard {
        ContentCard(
            id: id,
            origin: .browse,
            title: title,
            context: "Folder",
            content: content ?? "Content \(id)",
            citations: citations,
            imageName: nil,
            imageAssetIdentifier: nil
        )
    }

    private func makeCitation(
        id: String,
        title: String,
        album: String,
        author: String? = nil
    ) -> ContentCard.Citation {
        ContentCard.Citation(
            id: id,
            title: title,
            location: "Folder › \(album)",
            imageName: "\(id).jpg",
            sourceAssetIdentifier: id,
            albumTitle: album,
            author: author
        )
    }

    private func occurrences(of needle: String, in string: String) -> Int {
        string.components(separatedBy: needle).count - 1
    }
}
