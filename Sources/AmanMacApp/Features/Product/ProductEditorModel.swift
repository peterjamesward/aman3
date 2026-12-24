import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class ProductEditorModel: ObservableObject {
    @Published var productName = ""
    @Published var chapters = ProductEditorModel.initialChapters()
    @Published var usesSections = false
    @Published var usesChapters = false
    @Published private(set) var products: [Product] = []
    @Published private(set) var errorMessage: String?
    @Published private(set) var researchNotes: [ResearchNote] = []
    @Published private(set) var researchNoteTitles: [String: String] = [:]
    @Published private(set) var researchNoteAssetIdentifiers: [String: String] = [:]
    @Published private(set) var isLoadingResearchNotes = false
    @Published private(set) var researchNotesError: String?
    @Published private(set) var suggestingAbstractIDs = Set<UUID>()
    @Published private(set) var abstractSuggestionErrors: [UUID: String] = [:]

    private let repository = ProductRepository()
    private var productID: UUID?
    private var savedProduct: Product?
    private var researchNotesLoadGeneration = 0

    var contentCards: [ProductContentCard] {
        chapters.flatMap { $0.sections.flatMap(\.contentCards) }
    }

    func consolidatedMarkdown(
        citationLocality: ProductCitationLocality,
        citationDetailLevel: ProductCitationDetailLevel
    ) -> String {
        currentProduct.consolidatedMarkdown(
            citationLocality: citationLocality,
            citationDetailLevel: citationDetailLevel
        )
    }

    var hasUnsavedChanges: Bool {
        guard savedProduct != nil else {
            return !productName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !contentCards.isEmpty
                || usesSections
                || usesChapters
                || hasEditedEmptyStructure
        }
        return currentProduct != savedProduct
    }

    func sourceContentCardsToReturnWhenDiscarding() -> [ContentCard] {
        let savedIDs = Set(
            (savedProduct?.contentCards ?? [])
                .filter { $0.source == .contentCards }
                .map { $0.card.id }
        )
        return contentCards
            .filter { $0.source == .contentCards && !savedIDs.contains($0.card.id) }
            .map(\.card)
    }

    func sourceContentCardsToConsumeWhenDiscarding() -> [ContentCard] {
        let currentIDs = Set(
            contentCards
                .filter { $0.source == .contentCards }
                .map { $0.card.id }
        )
        return (savedProduct?.contentCards ?? [])
            .filter { $0.source == .contentCards && !currentIDs.contains($0.card.id) }
            .map(\.card)
    }

    private var currentProduct: Product {
        Product(
            id: productID ?? UUID(),
            name: productName,
            chapters: chapters,
            usesSections: usesSections,
            usesChapters: usesChapters
        )
    }

    private var hasEditedEmptyStructure: Bool {
        guard chapters.count == 1, let chapter = chapters.first,
              chapter.title == "Chapter 1", chapter.abstract.isEmpty,
              chapter.sections.count == 1, let section = chapter.sections.first else {
            return true
        }
        return section.title != "Section 1" || !section.abstract.isEmpty
    }

    func refreshProducts() {
        do {
            products = try repository.products()
            errorMessage = nil
        } catch {
            errorMessage = "Could not read the product repository: \(error.localizedDescription)"
        }
    }

    func researchNoteTitle(_ note: ResearchNote) -> String {
        researchNoteTitles[note.id]
            ?? note.citation.map { "\($0.albumTitle ?? "Unfiled") — \($0.title)" }
            ?? "Image unavailable — \(note.photoID)"
    }

    func researchNoteAssetIdentifier(_ note: ResearchNote) -> String? {
        researchNoteAssetIdentifiers[note.id] ?? note.citation?.sourceAssetIdentifier
    }

    func refreshResearchNotes(workspaceID: UUID?) async {
        researchNotesLoadGeneration += 1
        let generation = researchNotesLoadGeneration
        guard let workspaceID else {
            researchNotes = []
            researchNoteTitles = [:]
            researchNoteAssetIdentifiers = [:]
            researchNotesError = "Research notes are unavailable outside a research window."
            isLoadingResearchNotes = false
            return
        }

        isLoadingResearchNotes = true
        do {
            let result = try await Task.detached(priority: .userInitiated) {
                let store = try OCRIndexStore()
                let notes = try store.researchNotes(workspaceID: workspaceID)
                var titles: [String: String] = [:]
                var assetIdentifiers: [String: String] = [:]
                for note in notes {
                    if let citation = note.citation, !citation.sourceAssetIdentifier.isEmpty {
                        assetIdentifiers[note.id] = citation.sourceAssetIdentifier
                    }
                    guard let photo = try store.photo(withIdentifier: note.photoID) else {
                        if let citation = note.citation {
                            titles[note.id] = "\(citation.albumTitle ?? "Unfiled") — \(citation.title)"
                        }
                        continue
                    }
                    let folderTitle = photo.hierarchy.last ?? "Unfiled"
                    let imageTitle = photo.summaryTitle ?? photo.imageName
                    titles[note.id] = "\(folderTitle) — \(imageTitle)"
                    assetIdentifiers[note.id] = photo.sourceAssetIdentifier
                }
                return (notes, titles, assetIdentifiers)
            }.value
            guard generation == researchNotesLoadGeneration, !Task.isCancelled else { return }
            researchNotes = result.0.sorted { $0.updatedAt > $1.updatedAt }
            researchNoteTitles = result.1
            researchNoteAssetIdentifiers = result.2
            researchNotesError = nil
        } catch {
            guard generation == researchNotesLoadGeneration, !Task.isCancelled else { return }
            researchNotesError = "Could not read research notes: \(error.localizedDescription)"
        }
        if generation == researchNotesLoadGeneration {
            isLoadingResearchNotes = false
        }
    }

    func openProduct(id: UUID) {
        do {
            guard let product = try repository.load(id: id) else {
                throw ProductRepositoryError.notFound
            }
            productID = product.id
            savedProduct = product
            productName = product.name
            chapters = product.chapters
            usesSections = product.usesSections
            usesChapters = product.usesChapters
            errorMessage = nil
        } catch {
            errorMessage = "Could not open the product: \(error.localizedDescription)"
        }
    }

    func saveProduct() {
        let name = productName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            errorMessage = ProductRepositoryError.emptyName.localizedDescription
            return
        }

        let product = Product(
            id: productID ?? UUID(),
            name: name,
            chapters: chapters,
            usesSections: usesSections,
            usesChapters: usesChapters
        )
        do {
            try repository.save(product)
            productID = product.id
            savedProduct = product
            productName = name
            if let index = products.firstIndex(where: { $0.id == product.id }) {
                products[index] = product
            } else {
                products.append(product)
            }
            products.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            errorMessage = nil
            NotificationCenter.default.post(name: .productsDidChange, object: nil)
        } catch {
            errorMessage = "Could not save the product: \(error.localizedDescription)"
        }
    }

    func exportMySTProject(
        to parentDirectoryURL: URL,
        includeBibTeX: Bool,
        authorName: String,
        citationLocality: ProductCitationLocality,
        citationDetailLevel: ProductCitationDetailLevel
    ) -> URL? {
        do {
            let markdown = currentProduct.consolidatedMarkdown(
                citationLocality: citationLocality,
                citationDetailLevel: citationDetailLevel,
                useBibTeXCitations: includeBibTeX
            )
            let projectURL = try ProductMySTExporter.export(
                product: currentProduct,
                markdown: markdown,
                includeBibTeX: includeBibTeX,
                authorName: authorName,
                to: parentDirectoryURL
            )
            errorMessage = nil
            return projectURL
        } catch {
            errorMessage = "Could not export the MyST project: \(error.localizedDescription)"
            return nil
        }
    }

    func startNewProduct() {
        productID = nil
        savedProduct = nil
        productName = ""
        chapters = Self.initialChapters()
        usesSections = false
        usesChapters = false
        errorMessage = nil
    }

    func addCards(
        _ cards: [ContentCard],
        source: ProductContentCard.Source? = nil,
        to sectionID: UUID? = nil
    ) {
        guard !cards.isEmpty else { return }
        if chapters.isEmpty {
            chapters = Self.initialChapters()
        }
        if chapters[chapters.count - 1].sections.isEmpty {
            chapters[chapters.count - 1].sections.append(
                ProductSection(title: "Section \(chapters[chapters.count - 1].sections.count + 1)")
            )
        }
        let destinationID: UUID
        if let sectionID {
            guard locateSection(sectionID) != nil else { return }
            destinationID = sectionID
        } else {
            guard let lastSectionID = chapters.last?.sections.last?.id else { return }
            destinationID = lastSectionID
        }

        var product = currentProduct
        for card in cards {
            if let existing = product.contentCards.first(where: { $0.card.id == card.id }) {
                product.moveCard(existing.id, toSectionID: destinationID)
                if let source {
                    setSource(source, for: card.id, in: &product)
                }
            } else if let chapterIndex = product.chapters.firstIndex(where: {
                $0.sections.contains(where: { $0.id == destinationID })
            }),
            let sectionIndex = product.chapters[chapterIndex].sections.firstIndex(where: {
                $0.id == destinationID
            }) {
                product.chapters[chapterIndex].sections[sectionIndex].contentCards
                    .append(ProductContentCard(card: card, source: source))
            }
        }
        chapters = product.chapters
    }

    func moveCard(id: UUID, by offset: Int) {
        var product = currentProduct
        guard product.moveCard(id, by: offset) else { return }
        chapters = product.chapters
    }

    func moveCard(id: UUID, toSectionID sectionID: UUID) {
        var product = currentProduct
        guard product.moveCard(id, toSectionID: sectionID) else { return }
        chapters = product.chapters
    }

    func moveCard(id: UUID, relativeTo targetID: UUID, after: Bool) -> Bool {
        var product = currentProduct
        guard product.moveCard(id, relativeTo: targetID, after: after) else { return false }
        chapters = product.chapters
        return true
    }

    func moveCardToLastSection(id: UUID) {
        guard let sectionID = chapters.last?.sections.last?.id else { return }
        moveCard(id: id, toSectionID: sectionID)
    }

    func duplicateCard(id: UUID) {
        var product = currentProduct
        guard product.duplicateCard(id) else { return }
        chapters = product.chapters
    }

    func productCard(id: UUID) -> ProductContentCard? {
        contentCards.first { $0.id == id }
    }

    @discardableResult
    func removeCard(id: UUID) -> ProductContentCard? {
        for chapterIndex in chapters.indices {
            for sectionIndex in chapters[chapterIndex].sections.indices {
                guard let cardIndex = chapters[chapterIndex].sections[sectionIndex].contentCards
                    .firstIndex(where: { $0.id == id }) else {
                    continue
                }
                return chapters[chapterIndex].sections[sectionIndex].contentCards.remove(at: cardIndex)
            }
        }
        return nil
    }

    func updateRenderingHint(_ hint: ProductContentCard.RenderingHint, for id: UUID) {
        for chapterIndex in chapters.indices {
            for sectionIndex in chapters[chapterIndex].sections.indices {
                guard let cardIndex = chapters[chapterIndex].sections[sectionIndex].contentCards
                    .firstIndex(where: { $0.id == id }) else {
                    continue
                }
                chapters[chapterIndex].sections[sectionIndex].contentCards[cardIndex].renderingHint = hint
                return
            }
        }
    }

    func reportError(_ message: String) {
        errorMessage = message
    }

    func splitSection(after cardID: UUID) {
        var product = currentProduct
        guard product.splitSection(after: cardID) else { return }
        chapters = product.chapters
        usesSections = product.usesSections
    }

    func splitChapter(after cardID: UUID) {
        var product = currentProduct
        guard product.splitChapter(after: cardID) else { return }
        chapters = product.chapters
        usesSections = product.usesSections
        usesChapters = product.usesChapters
    }

    func splitChapter(beforeSectionID sectionID: UUID) {
        var product = currentProduct
        guard product.splitChapter(beforeSectionID: sectionID) else { return }
        chapters = product.chapters
        usesSections = product.usesSections
        usesChapters = product.usesChapters
    }

    func useSections() {
        usesSections = true
    }

    func useChapters() {
        usesSections = true
        usesChapters = true
    }

    func addSection(after sectionID: UUID) {
        var product = currentProduct
        product.addSection(after: sectionID)
        chapters = product.chapters
        usesSections = product.usesSections
    }

    func addChapter(after chapterID: UUID) {
        var product = currentProduct
        product.addChapter(after: chapterID)
        chapters = product.chapters
        usesSections = product.usesSections
        usesChapters = product.usesChapters
    }

    func removeEmptySection(_ sectionID: UUID) {
        var product = currentProduct
        guard product.removeEmptySection(sectionID) else { return }
        chapters = product.chapters
    }

    func removeEmptyChapter(_ chapterID: UUID) {
        var product = currentProduct
        guard product.removeEmptyChapter(chapterID) else { return }
        chapters = product.chapters
    }

    func chapterTitle(_ id: UUID) -> String {
        chapters.first(where: { $0.id == id })?.title ?? ""
    }

    func chapterAbstract(_ id: UUID) -> String {
        chapters.first(where: { $0.id == id })?.abstract ?? ""
    }

    func updateChapterTitle(_ id: UUID, to value: String) {
        guard let index = chapters.firstIndex(where: { $0.id == id }) else { return }
        chapters[index].title = value
    }

    func updateChapterAbstract(_ id: UUID, to value: String) {
        guard let index = chapters.firstIndex(where: { $0.id == id }) else { return }
        chapters[index].abstract = value
        if !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            abstractSuggestionErrors[id] = nil
        }
    }

    func sectionTitle(_ id: UUID) -> String {
        for chapter in chapters {
            if let section = chapter.sections.first(where: { $0.id == id }) {
                return section.title
            }
        }
        return ""
    }

    func sectionAbstract(_ id: UUID) -> String {
        for chapter in chapters {
            if let section = chapter.sections.first(where: { $0.id == id }) {
                return section.abstract
            }
        }
        return ""
    }

    func updateSectionTitle(_ id: UUID, to value: String) {
        guard let location = locateSection(id) else { return }
        chapters[location.chapter].sections[location.section].title = value
    }

    func updateSectionAbstract(_ id: UUID, to value: String) {
        guard let location = locateSection(id) else { return }
        chapters[location.chapter].sections[location.section].abstract = value
        if !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            abstractSuggestionErrors[id] = nil
        }
    }

    func suggestChapterAbstract(
        _ id: UUID,
        useFoundationModels: Bool,
        baseURL: String,
        model: String,
        contextTokenLimit: Int,
        outputTokenLimit: Int
    ) async {
        guard let chapter = chapters.first(where: { $0.id == id }),
              chapter.abstract.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        await suggestAbstract(
            id: id,
            cards: chapter.contentCards,
            useFoundationModels: useFoundationModels,
            baseURL: baseURL,
            model: model,
            contextTokenLimit: contextTokenLimit,
            outputTokenLimit: outputTokenLimit
        ) { product, generated in
            product.setChapterAbstractIfEmpty(generated, for: id)
        }
    }

    func suggestSectionAbstract(
        _ id: UUID,
        useFoundationModels: Bool,
        baseURL: String,
        model: String,
        contextTokenLimit: Int,
        outputTokenLimit: Int
    ) async {
        guard let location = locateSection(id) else { return }
        let section = chapters[location.chapter].sections[location.section]
        guard section.abstract.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        await suggestAbstract(
            id: id,
            cards: section.contentCards,
            useFoundationModels: useFoundationModels,
            baseURL: baseURL,
            model: model,
            contextTokenLimit: contextTokenLimit,
            outputTokenLimit: outputTokenLimit
        ) { product, generated in
            product.setSectionAbstractIfEmpty(generated, for: id)
        }
    }

    func isSuggestingAbstract(_ id: UUID) -> Bool {
        suggestingAbstractIDs.contains(id)
    }

    func abstractSuggestionError(_ id: UUID) -> String? {
        abstractSuggestionErrors[id]
    }

    func flatIndex(of cardID: UUID) -> Int {
        contentCards.firstIndex(where: { $0.id == cardID }) ?? 0
    }

    func clearError() {
        errorMessage = nil
    }

    private func suggestAbstract(
        id: UUID,
        cards: [ProductContentCard],
        useFoundationModels: Bool,
        baseURL: String,
        model: String,
        contextTokenLimit: Int,
        outputTokenLimit: Int,
        apply: (inout Product, String) -> Bool
    ) async {
        guard !suggestingAbstractIDs.contains(id) else { return }
        abstractSuggestionErrors[id] = nil
        suggestingAbstractIDs.insert(id)
        defer { suggestingAbstractIDs.remove(id) }

        guard useFoundationModels || !model.isEmpty else {
            abstractSuggestionErrors[id] = "Choose a model in Settings > Language models to suggest an abstract."
            return
        }
        guard !cards.isEmpty else {
            abstractSuggestionErrors[id] = "Add content cards before suggesting an abstract."
            return
        }

        do {
            let connection: OllamaConnection?
            if useFoundationModels {
                connection = nil
            } else {
                let ollamaConnection = try await OllamaService.shared.connectOrStart(preferredURL: baseURL)
                guard ollamaConnection.models.contains(where: { $0.name == model }) else {
                    throw OllamaServiceError.invalidResponse("The selected model “\(model)” is not available.")
                }
                connection = ollamaConnection
            }
            let generated = try await TextGenerationService.generateProductAbstract(
                cards: cards,
                useFoundationModels: useFoundationModels,
                model: model,
                baseURL: connection?.baseURL,
                contextTokenLimit: contextTokenLimit,
                outputTokenLimit: outputTokenLimit
            )
            guard !Task.isCancelled else { return }
            var updatedProduct = currentProduct
            guard apply(&updatedProduct, generated) else { return }
            chapters = updatedProduct.chapters
        } catch {
            if !Task.isCancelled {
                abstractSuggestionErrors[id] = error.localizedDescription
            }
        }
    }

    private func locateSection(_ id: UUID) -> (chapter: Int, section: Int)? {
        for chapterIndex in chapters.indices {
            if let sectionIndex = chapters[chapterIndex].sections.firstIndex(where: { $0.id == id }) {
                return (chapterIndex, sectionIndex)
            }
        }
        return nil
    }

    private func setSource(
        _ source: ProductContentCard.Source,
        for cardID: String,
        in product: inout Product
    ) {
        for chapterIndex in product.chapters.indices {
            for sectionIndex in product.chapters[chapterIndex].sections.indices {
                for cardIndex in product.chapters[chapterIndex].sections[sectionIndex].contentCards.indices {
                    if product.chapters[chapterIndex].sections[sectionIndex].contentCards[cardIndex].card.id == cardID {
                        product.chapters[chapterIndex].sections[sectionIndex].contentCards[cardIndex].source = source
                    }
                }
            }
        }
    }

    private static func initialChapters() -> [ProductChapter] {
        [
            ProductChapter(
                title: "Chapter 1",
                sections: [ProductSection(title: "Section 1")]
            )
        ]
    }
}

struct ProductSourceDragItem: Codable, Sendable, Transferable {
    let card: ContentCard
    let source: ProductContentCard.Source

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(contentType: .json) { item in
            try JSONEncoder().encode(item)
        } importing: { data in
            try JSONDecoder().decode(ProductSourceDragItem.self, from: data)
        }
    }
}
