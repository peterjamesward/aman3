import Foundation
import CryptoKit

enum ProductArchiveBibliography {
    struct Reference: Hashable, Identifiable {
        let key: String
        let albumTitle: String
        let location: String

        var id: String { key }
    }

    static func references(for product: Product) -> [Reference] {
        references(for: product.contentCards.flatMap(\.card.citations))
    }

    static func references(for citations: [ContentCard.Citation]) -> [Reference] {
        var referencesByKey: [String: Reference] = [:]
        for citation in citations {
            let location = citation.location.trimmingCharacters(in: .whitespacesAndNewlines)
            let albumTitle = citation.albumTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
                .nonEmptyCitationValue
                ?? location.split(separator: "›").last.map(String.init)?.nonEmptyCitationValue
                ?? "Unknown archive folder"
            let archiveLocation = location.isEmpty ? albumTitle : location
            let identity = "\(albumTitle.lowercased())\u{0}\(archiveLocation.lowercased())"
            let digest = SHA256.hash(data: Data(identity.utf8))
                .prefix(6)
                .map { String(format: "%02x", $0) }
                .joined()
            let key = "archive-\(slug(albumTitle))-\(digest)"
            referencesByKey[key] = Reference(
                key: key,
                albumTitle: albumTitle,
                location: archiveLocation
            )
        }
        return referencesByKey.values.sorted {
            $0.location.localizedStandardCompare($1.location) == .orderedAscending
        }
    }

    private static func slug(_ value: String) -> String {
        let folded = value
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
        var result = ""
        var previousWasSeparator = true
        for scalar in folded.unicodeScalars {
            if scalar.isASCII && CharacterSet.alphanumerics.contains(scalar) {
                result.unicodeScalars.append(scalar)
                previousWasSeparator = false
            } else if !previousWasSeparator {
                result.append("-")
                previousWasSeparator = true
            }
        }
        while result.last == "-" {
            result.removeLast()
        }
        return result.isEmpty ? "album" : result
    }
}

struct ProductContentCard: Codable, Equatable, Identifiable {
    enum Source: String, Codable, Equatable, Sendable {
        case researchNotes
        case contentCards
    }

    enum RenderingHint: String, Codable, CaseIterable, Identifiable {
        case normal
        case code
        case quote
        case callout
        case admonition
        case sidebar
        case marginNote

        var id: String { rawValue }

        var title: String {
            switch self {
            case .normal: "Normal"
            case .code: "Code"
            case .quote: "Quote"
            case .callout: "Callout"
            case .admonition: "Admonition"
            case .sidebar: "Sidebar"
            case .marginNote: "Margin note"
            }
        }

        var symbolName: String {
            switch self {
            case .normal: "text.alignleft"
            case .code: "chevron.left.forwardslash.chevron.right"
            case .quote: "text.quote"
            case .callout: "lightbulb"
            case .admonition: "exclamationmark.bubble"
            case .sidebar: "rectangle.rightthird.inset.filled"
            case .marginNote: "text.alignright"
            }
        }

        var usesDirectiveTitle: Bool {
            switch self {
            case .callout, .admonition, .sidebar, .marginNote:
                true
            case .normal, .code, .quote:
                false
            }
        }

        func render(_ content: String, title: String = "") -> String {
            guard !content.isEmpty else { return "" }
            switch self {
            case .normal:
                return content
            case .code:
                let longestBacktickRun = content
                    .split(separator: "\n", omittingEmptySubsequences: false)
                    .map { line in
                        line.reduce(into: (current: 0, longest: 0)) { run, character in
                            if character == "`" {
                                run.current += 1
                                run.longest = max(run.longest, run.current)
                            } else {
                                run.current = 0
                            }
                        }.longest
                    }
                    .max() ?? 0
                let fence = String(repeating: "`", count: max(3, longestBacktickRun + 1))
                return "\(fence)\n\(content)\n\(fence)"
            case .quote:
                return content
                    .components(separatedBy: .newlines)
                    .map { $0.isEmpty ? ">" : "> \($0)" }
                    .joined(separator: "\n")
            case .callout:
                return renderDirective("note", title: title, content: content)
            case .admonition:
                return renderDirective("admonition", title: title, content: content)
            case .sidebar:
                return renderDirective("sidebar", title: title, content: content)
            case .marginNote:
                return renderDirective("margin", title: title, content: content)
            }
        }

        private func renderDirective(_ name: String, title: String, content: String) -> String {
            let longestColonRun = content
                .split(separator: "\n", omittingEmptySubsequences: false)
                .map { line in
                    line.reduce(into: (current: 0, longest: 0)) { run, character in
                        if character == ":" {
                            run.current += 1
                            run.longest = max(run.longest, run.current)
                        } else {
                            run.current = 0
                        }
                    }.longest
                }
                .max() ?? 0
            let fence = String(repeating: ":", count: max(3, longestColonRun + 1))
            let argument = title
                .components(separatedBy: .newlines)
                .joined(separator: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let titleSuffix = argument.isEmpty ? "" : " \(argument)"
            return "\(fence){\(name)}\(titleSuffix)\n\(content)\n\(fence)"
        }
    }

    let id: UUID
    var card: ContentCard
    var notes: String?
    var renderingHint: RenderingHint
    var source: Source?

    init(
        id: UUID = UUID(),
        card: ContentCard,
        notes: String? = nil,
        renderingHint: RenderingHint = .normal,
        source: Source? = nil
    ) {
        self.id = id
        self.card = card
        self.notes = notes
        self.renderingHint = renderingHint
        self.source = source
    }

    var renderedMarkdown: String {
        var blocks: [String] = []
        if let imageData = card.pastedImagePNGData {
            blocks.append("![Pasted image](data:image/png;base64,\(imageData.base64EncodedString()))")
        }
        let title = card.origin == .knowledgeBase ? "" : card.title
        let renderedContent = renderingHint.render(card.displayContent, title: title)
        if !renderedContent.isEmpty {
            blocks.append(renderedContent)
        }
        return blocks.joined(separator: "\n\n")
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case card
        case notes
        case renderingHint
        case source
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        card = try container.decode(ContentCard.self, forKey: .card)
        notes = try container.decodeIfPresent(String.self, forKey: .notes)
        renderingHint = try container.decodeIfPresent(RenderingHint.self, forKey: .renderingHint) ?? .normal
        source = try container.decodeIfPresent(Source.self, forKey: .source)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(card, forKey: .card)
        try container.encodeIfPresent(notes, forKey: .notes)
        try container.encode(renderingHint, forKey: .renderingHint)
        try container.encodeIfPresent(source, forKey: .source)
    }
}

struct ProductSection: Codable, Equatable, Identifiable {
    let id: UUID
    var title: String
    var abstract: String
    var contentCards: [ProductContentCard]

    init(
        id: UUID = UUID(),
        title: String,
        abstract: String = "",
        contentCards: [ProductContentCard] = []
    ) {
        self.id = id
        self.title = title
        self.abstract = abstract
        self.contentCards = contentCards
    }
}

struct ProductChapter: Codable, Equatable, Identifiable {
    let id: UUID
    var title: String
    var abstract: String
    var sections: [ProductSection]

    init(
        id: UUID = UUID(),
        title: String,
        abstract: String = "",
        sections: [ProductSection] = []
    ) {
        self.id = id
        self.title = title
        self.abstract = abstract
        self.sections = sections
    }

    var contentCards: [ProductContentCard] {
        sections.flatMap(\.contentCards)
    }
}

enum ProductCitationLocality: String, CaseIterable, Identifiable, Hashable {
    case block
    case section
    case chapter
    case end

    var id: String { rawValue }

    var title: String {
        switch self {
        case .block: "Block (Card)"
        case .section: "Section"
        case .chapter: "Chapter"
        case .end: "End"
        }
    }
}

enum ProductCitationDetailLevel: String, CaseIterable, Identifiable, Hashable {
    case albumTitle
    case documentAndAlbum
    case documentAuthorAndAlbum

    var id: String { rawValue }

    var title: String {
        switch self {
        case .albumTitle: "Folder title only"
        case .documentAndAlbum: "Document title and folder"
        case .documentAuthorAndAlbum: "Document title, author if known, folder"
        }
    }

    fileprivate func citationText(for citation: ContentCard.Citation) -> String {
        let album = citation.albumTitle?.nonEmptyCitationValue
            ?? citation.location.split(separator: "›").last.flatMap {
                String($0).nonEmptyCitationValue
            }
            ?? "Unknown album"
        let title = citation.title.citationValue
        let author = citation.author?.nonEmptyCitationValue
        switch self {
        case .albumTitle:
            return album
        case .documentAndAlbum:
            return "\(title) — \(album)"
        case .documentAuthorAndAlbum:
            if let author {
                return "\(title), \(author) — \(album)"
            }
            return "\(title) — \(album)"
        }
    }
}

private extension String {
    var nonEmptyCitationValue: String? {
        let value = trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    var citationValue: String {
        nonEmptyCitationValue ?? "Untitled"
    }
}

private struct ProductCitationFootnotes {
    private(set) var definitions: [String: [String]] = [:]
    private var ids: [String: [String: String]] = [:]
    private var nextNumber = 1

    mutating func references(
        for citations: [ContentCard.Citation],
        detailLevel: ProductCitationDetailLevel,
        scope: String
    ) -> [String] {
        var seen = Set<String>()
        var references: [String] = []
        for citation in citations {
            let text = detailLevel.citationText(for: citation)
            let key = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard seen.insert(key).inserted else { continue }
            if let id = ids[scope]?[key] {
                references.append("[^\(id)]")
            } else {
                let id = "citation-\(nextNumber)"
                nextNumber += 1
                ids[scope, default: [:]][key] = id
                definitions[scope, default: []].append("[^\(id)]: \(text)")
                references.append("[^\(id)]")
            }
        }
        return references
    }
}

struct Product: Codable, Equatable, Identifiable {
    let id: UUID
    var name: String
    var chapters: [ProductChapter]
    var usesSections: Bool
    var usesChapters: Bool

    init(id: UUID = UUID(), name: String, contentCards: [ProductContentCard] = []) {
        self.id = id
        self.name = name
        self.chapters = [
            ProductChapter(
                title: "Chapter 1",
                sections: [ProductSection(title: "Section 1", contentCards: contentCards)]
            )
        ]
        self.usesSections = false
        self.usesChapters = false
    }

    init(
        id: UUID = UUID(),
        name: String,
        chapters: [ProductChapter],
        usesSections: Bool? = nil,
        usesChapters: Bool? = nil
    ) {
        self.id = id
        self.name = name
        self.chapters = chapters
        let inferredChapters = Self.inferredUsesChapters(chapters)
        self.usesChapters = usesChapters ?? inferredChapters
        self.usesSections = self.usesChapters
            || (usesSections ?? Self.inferredUsesSections(chapters))
    }

    var contentCards: [ProductContentCard] {
        chapters.flatMap { $0.sections.flatMap(\.contentCards) }
    }

    var consolidatedMarkdown: String {
        consolidatedMarkdown(citationLocality: .block, citationDetailLevel: .albumTitle)
    }

    func consolidatedMarkdown(
        citationLocality: ProductCitationLocality,
        citationDetailLevel: ProductCitationDetailLevel,
        useBibTeXCitations: Bool = false
    ) -> String {
        var blocks: [String] = []
        var footnotes = ProductCitationFootnotes()
        var endScope: String?
        for chapter in chapters {
            guard chapter.sections.contains(where: { !$0.contentCards.isEmpty }) else { continue }
            let chapterScope = "chapter:\(chapter.id.uuidString)"
            var chapterBlocks: [String] = []
            if usesChapters {
                appendHeading(chapter.title, level: 1, to: &chapterBlocks)
                appendAbstract(chapter.abstract, to: &chapterBlocks)
            }
            for section in chapter.sections {
                guard !section.contentCards.isEmpty else { continue }
                let sectionScope = "section:\(section.id.uuidString)"
                var sectionBlocks: [String] = []
                if usesSections {
                    appendHeading(section.title, level: usesChapters ? 2 : 1, to: &sectionBlocks)
                    appendAbstract(section.abstract, to: &sectionBlocks)
                }
                for productCard in section.contentCards {
                    let cardHeadingLevel = usesChapters ? 3 : (usesSections ? 2 : 1)
                    var cardBlocks: [String] = []
                    let isKnowledgeBaseCard = productCard.card.origin == .knowledgeBase
                    if !isKnowledgeBaseCard {
                        if !productCard.renderingHint.usesDirectiveTitle
                            || productCard.card.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            appendHeading(productCard.card.title, level: cardHeadingLevel, to: &cardBlocks)
                        }
                        appendContext(productCard.card.context, to: &cardBlocks)
                    }
                    appendAbstract(productCard.renderedMarkdown, to: &cardBlocks)
                    if useBibTeXCitations {
                        let references = ProductArchiveBibliography.references(for: productCard.card.citations)
                        if !references.isEmpty {
                            cardBlocks.append(references.map { "[@\($0.key)]" }.joined(separator: " "))
                        }
                    } else if citationLocality == .block {
                        let citations = uniqueCitationTexts(
                            productCard.card.citations,
                            detailLevel: citationDetailLevel
                        )
                        if !citations.isEmpty {
                            cardBlocks.append("**Citations**\n\n" + citations.map { "- \($0)" }.joined(separator: "\n"))
                        }
                    } else {
                        let scope: String
                        switch citationLocality {
                        case .block:
                            scope = ""
                        case .section:
                            scope = sectionScope
                        case .chapter:
                            scope = chapterScope
                        case .end:
                            scope = "end"
                        }
                        let references = footnotes.references(
                            for: productCard.card.citations,
                            detailLevel: citationDetailLevel,
                            scope: scope
                        )
                        if !references.isEmpty {
                            cardBlocks.append(references.joined(separator: " "))
                        }
                        if citationLocality == .end {
                            endScope = scope
                        }
                    }
                    sectionBlocks.append(contentsOf: cardBlocks)
                }
                if citationLocality == .section {
                    sectionBlocks.append(contentsOf: footnotes.definitions[sectionScope] ?? [])
                }
                chapterBlocks.append(contentsOf: sectionBlocks)
            }
            if citationLocality == .chapter {
                chapterBlocks.append(contentsOf: footnotes.definitions[chapterScope] ?? [])
            }
            blocks.append(contentsOf: chapterBlocks)
        }
        if citationLocality == .end, let endScope {
            blocks.append(contentsOf: footnotes.definitions[endScope] ?? [])
        }
        return blocks.joined(separator: "\n\n")
    }

    private func uniqueCitationTexts(
        _ citations: [ContentCard.Citation],
        detailLevel: ProductCitationDetailLevel
    ) -> [String] {
        var seen = Set<String>()
        return citations.compactMap { citation in
            let text = detailLevel.citationText(for: citation)
            return seen.insert(text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()).inserted
                ? text
                : nil
        }
    }

    private static func inferredUsesChapters(_ chapters: [ProductChapter]) -> Bool {
        chapters.count > 1 || chapters.contains { chapter in
            chapter.title != "Chapter 1" || !chapter.abstract.isEmpty
        }
    }

    private static func inferredUsesSections(_ chapters: [ProductChapter]) -> Bool {
        chapters.count > 1 || chapters.enumerated().contains { chapterIndex, chapter in
            chapter.sections.count > 1
                || chapter.title != "Chapter \(chapterIndex + 1)"
                || !chapter.abstract.isEmpty
                || chapter.sections.enumerated().contains { sectionIndex, section in
                    section.title != "Section \(sectionIndex + 1)" || !section.abstract.isEmpty
                }
        }
    }

    mutating func addSection(after sectionID: UUID) {
        guard let location = locateSection(sectionID) else { return }
        let existingTitles = Set(chapters[location.chapter].sections.map(\.title))
        var number = 1
        while existingTitles.contains("Section \(number)") {
            number += 1
        }
        chapters[location.chapter].sections.insert(
            ProductSection(title: "Section \(number)"),
            at: location.section + 1
        )
        usesSections = true
    }

    mutating func addChapter(after chapterID: UUID) {
        guard let index = chapters.firstIndex(where: { $0.id == chapterID }) else { return }
        let existingTitles = Set(chapters.map(\.title))
        var number = 1
        while existingTitles.contains("Chapter \(number)") {
            number += 1
        }
        chapters.insert(
            ProductChapter(
                title: "Chapter \(number)",
                sections: [ProductSection(title: "Section 1")]
            ),
            at: index + 1
        )
        usesSections = true
        usesChapters = true
    }

    @discardableResult
    mutating func setSectionAbstractIfEmpty(_ abstract: String, for sectionID: UUID) -> Bool {
        guard let location = locateSection(sectionID),
              chapters[location.chapter].sections[location.section].abstract
                .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }
        chapters[location.chapter].sections[location.section].abstract = abstract
        return true
    }

    @discardableResult
    mutating func setChapterAbstractIfEmpty(_ abstract: String, for chapterID: UUID) -> Bool {
        guard let index = chapters.firstIndex(where: { $0.id == chapterID }),
              chapters[index].abstract.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }
        chapters[index].abstract = abstract
        return true
    }

    @discardableResult
    mutating func removeEmptySection(_ sectionID: UUID) -> Bool {
        guard let location = locateSection(sectionID),
              chapters[location.chapter].sections.count > 1,
              chapters[location.chapter].sections[location.section].contentCards.isEmpty else {
            return false
        }
        chapters[location.chapter].sections.remove(at: location.section)
        return true
    }

    @discardableResult
    mutating func removeEmptyChapter(_ chapterID: UUID) -> Bool {
        guard let index = chapters.firstIndex(where: { $0.id == chapterID }),
              chapters.count > 1,
              chapters[index].sections.allSatisfy(\.contentCards.isEmpty) else {
            return false
        }
        chapters.remove(at: index)
        return true
    }

    @discardableResult
    mutating func moveCard(_ cardID: UUID, by offset: Int) -> Bool {
        guard offset != 0 else { return false }
        let cards = contentCards
        guard let sourceIndex = cards.firstIndex(where: { $0.id == cardID }),
              cards.indices.contains(sourceIndex + offset),
              let source = locateCard(cardID),
              let target = locateCard(cards[sourceIndex + offset].id) else {
            return false
        }

        if source.chapter == target.chapter, source.section == target.section {
            chapters[source.chapter].sections[source.section].contentCards
                .swapAt(source.card, target.card)
            return true
        }

        let movedCard = chapters[source.chapter].sections[source.section]
            .contentCards.remove(at: source.card)
        guard let updatedTarget = locateCard(cards[sourceIndex + offset].id) else { return false }
        let insertionIndex = offset < 0 ? updatedTarget.card : updatedTarget.card + 1
        chapters[updatedTarget.chapter].sections[updatedTarget.section].contentCards
            .insert(movedCard, at: insertionIndex)
        return true
    }

    @discardableResult
    mutating func moveCard(_ cardID: UUID, relativeTo targetCardID: UUID, after: Bool) -> Bool {
        guard cardID != targetCardID,
              let source = locateCard(cardID),
              locateCard(targetCardID) != nil else {
            return false
        }

        let movedCard = chapters[source.chapter].sections[source.section].contentCards.remove(at: source.card)
        guard let target = locateCard(targetCardID) else { return false }
        let insertionIndex = target.card + (after ? 1 : 0)
        chapters[target.chapter].sections[target.section].contentCards.insert(movedCard, at: insertionIndex)
        return true
    }

    @discardableResult
    mutating func moveCard(_ cardID: UUID, toSectionID sectionID: UUID) -> Bool {
        guard let source = locateCard(cardID),
              let destination = locateSection(sectionID),
              source.chapter != destination.chapter || source.section != destination.section else {
            return false
        }
        let movedCard = chapters[source.chapter].sections[source.section].contentCards.remove(at: source.card)
        guard let updatedDestination = locateSection(sectionID) else { return false }
        chapters[updatedDestination.chapter].sections[updatedDestination.section].contentCards
            .append(movedCard)
        return true
    }

    @discardableResult
    mutating func duplicateCard(_ cardID: UUID) -> Bool {
        guard let location = locateCard(cardID) else { return false }
        let original = chapters[location.chapter].sections[location.section].contentCards[location.card]
        guard original.source == nil else { return false }
        let duplicate = ProductContentCard(
            card: original.card,
            notes: original.notes,
            renderingHint: original.renderingHint,
            source: original.source
        )
        chapters[location.chapter].sections[location.section].contentCards
            .insert(duplicate, at: location.card + 1)
        return true
    }

    @discardableResult
    mutating func splitSection(after cardID: UUID) -> Bool {
        guard let location = locateCard(cardID) else { return false }
        let section = chapters[location.chapter].sections[location.section]
        let splitIndex = location.card + 1
        guard splitIndex < section.contentCards.count else { return false }

        let trailingCards = Array(section.contentCards[splitIndex...])
        var leadingSection = section
        leadingSection.contentCards = Array(section.contentCards[..<splitIndex])
        chapters[location.chapter].sections[location.section] = leadingSection
        let newSection = makeSection(
            with: trailingCards,
            number: location.section + 2
        )
        chapters[location.chapter].sections.insert(newSection, at: location.section + 1)
        usesSections = true
        return true
    }

    @discardableResult
    mutating func splitChapter(after cardID: UUID) -> Bool {
        guard let location = locateCard(cardID) else { return false }
        let chapter = chapters[location.chapter]
        let section = chapter.sections[location.section]
        let splitIndex = location.card + 1
        let trailingCards = Array(section.contentCards.dropFirst(splitIndex))
        let followingSections = Array(chapter.sections.dropFirst(location.section + 1))
        guard !trailingCards.isEmpty || !followingSections.isEmpty else { return false }

        var leftSection = section
        leftSection.contentCards = Array(section.contentCards.prefix(splitIndex))
        var leftChapter = chapter
        leftChapter.sections = Array(chapter.sections.prefix(location.section)) + [leftSection]
        chapters[location.chapter] = leftChapter

        var newSections = followingSections
        if !trailingCards.isEmpty {
            newSections.insert(
                makeSection(with: trailingCards, number: 1),
                at: 0
            )
        }
        chapters.insert(
            makeChapter(with: newSections, number: location.chapter + 2),
            at: location.chapter + 1
        )
        usesSections = true
        usesChapters = true
        return true
    }

    @discardableResult
    mutating func splitChapter(beforeSectionID sectionID: UUID) -> Bool {
        guard let chapterIndex = chapters.firstIndex(where: {
            $0.sections.contains(where: { $0.id == sectionID })
        }),
        let sectionIndex = chapters[chapterIndex].sections.firstIndex(where: { $0.id == sectionID }),
        sectionIndex > 0 else {
            return false
        }

        let chapter = chapters[chapterIndex]
        let trailingSections = Array(chapter.sections.dropFirst(sectionIndex))
        var leadingChapter = chapter
        leadingChapter.sections = Array(chapter.sections.prefix(sectionIndex))
        chapters[chapterIndex] = leadingChapter
        chapters.insert(
            makeChapter(with: trailingSections, number: chapterIndex + 2),
            at: chapterIndex + 1
        )
        usesSections = true
        usesChapters = true
        return true
    }

    private func locateCard(_ id: UUID) -> (chapter: Int, section: Int, card: Int)? {
        for chapterIndex in chapters.indices {
            for sectionIndex in chapters[chapterIndex].sections.indices {
                if let cardIndex = chapters[chapterIndex].sections[sectionIndex].contentCards
                    .firstIndex(where: { $0.id == id }) {
                    return (chapterIndex, sectionIndex, cardIndex)
                }
            }
        }
        return nil
    }

    private func locateSection(_ id: UUID) -> (chapter: Int, section: Int)? {
        for chapterIndex in chapters.indices {
            if let sectionIndex = chapters[chapterIndex].sections.firstIndex(where: { $0.id == id }) {
                return (chapterIndex, sectionIndex)
            }
        }
        return nil
    }

    private func makeSection(with cards: [ProductContentCard], number: Int) -> ProductSection {
        ProductSection(
            title: "Section \(number)",
            contentCards: cards
        )
    }

    private func makeChapter(with sections: [ProductSection], number: Int) -> ProductChapter {
        return ProductChapter(
            title: "Chapter \(number)",
            sections: sections
        )
    }

    private func appendHeading(_ title: String, level: Int, to blocks: inout [String]) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        blocks.append("\(String(repeating: "#", count: level)) \(title)")
    }

    private func appendAbstract(_ abstract: String, to blocks: inout [String]) {
        let abstract = abstract.trimmingCharacters(in: .whitespacesAndNewlines)
        if !abstract.isEmpty {
            blocks.append(abstract)
        }
    }

    private func appendContext(_ context: String, to blocks: inout [String]) {
        let context = context.trimmingCharacters(in: .whitespacesAndNewlines)
        if !context.isEmpty {
            blocks.append("*\(context)*")
        }
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case chapters
        case contentCards
        case usesSections
        case usesChapters
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        if let chapters = try container.decodeIfPresent([ProductChapter].self, forKey: .chapters) {
            self.chapters = chapters
        } else {
            let contentCards = try container.decodeIfPresent([ProductContentCard].self, forKey: .contentCards) ?? []
            chapters = [
                ProductChapter(
                    title: "Chapter 1",
                    sections: [ProductSection(title: "Section 1", contentCards: contentCards)]
                )
            ]
        }
        let inferredChapters = Self.inferredUsesChapters(chapters)
        usesChapters = try container.decodeIfPresent(Bool.self, forKey: .usesChapters) ?? inferredChapters
        let inferredSections = try container.decodeIfPresent(Bool.self, forKey: .usesSections)
            ?? Self.inferredUsesSections(chapters)
        usesSections = usesChapters || inferredSections
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(chapters, forKey: .chapters)
        try container.encode(usesSections, forKey: .usesSections)
        try container.encode(usesChapters, forKey: .usesChapters)
    }
}

struct ProductRepository {
    private let directoryURL: URL?
    private let fileManager: FileManager

    init(directoryURL: URL? = nil, fileManager: FileManager = .default) {
        self.directoryURL = directoryURL
        self.fileManager = fileManager
    }

    func products() throws -> [Product] {
        let directory = try prepareDirectory()
        let urls = try fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        )
        return try urls
            .filter { $0.lastPathComponent.hasPrefix("product-") && $0.pathExtension == "json" }
            .map { url in
                try JSONDecoder().decode(Product.self, from: Data(contentsOf: url))
            }
            .sorted {
                $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
    }

    func productCount() throws -> Int {
        let directory = try prepareDirectory()
        let urls = try fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        )
        return urls.filter {
            $0.lastPathComponent.hasPrefix("product-") && $0.pathExtension == "json"
        }.count
    }

    func load(id: UUID) throws -> Product? {
        let url = try productURL(for: id)
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder().decode(Product.self, from: Data(contentsOf: url))
    }

    func save(_ product: Product) throws {
        guard !product.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ProductRepositoryError.emptyName
        }
        let data = try JSONEncoder().encode(product)
        try data.write(to: productURL(for: product.id), options: .atomic)
    }

    private func productURL(for id: UUID) throws -> URL {
        try prepareDirectory()
            .appendingPathComponent("product-\(id.uuidString.lowercased()).json")
    }

    private func prepareDirectory() throws -> URL {
        let directory: URL
        if let directoryURL {
            directory = directoryURL
        } else {
            let applicationSupport = try fileManager.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
            directory = applicationSupport
                .appendingPathComponent("Aman", isDirectory: true)
                .appendingPathComponent("Products", isDirectory: true)
        }
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}

enum ProductRepositoryError: LocalizedError {
    case emptyName
    case notFound

    var errorDescription: String? {
        switch self {
        case .emptyName:
            "Enter a name before saving this product."
        case .notFound:
            "The selected product is no longer in the repository."
        }
    }
}

extension Notification.Name {
    static let productsDidChange = Notification.Name("productsDidChange")
}
