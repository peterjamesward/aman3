import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
private final class ProductEditorModel: ObservableObject {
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
        useCoreAIQwen3: Bool,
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
            useCoreAIQwen3: useCoreAIQwen3,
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
        useCoreAIQwen3: Bool,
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
            useCoreAIQwen3: useCoreAIQwen3,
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
        useCoreAIQwen3: Bool,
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

        guard useFoundationModels || useCoreAIQwen3 || !model.isEmpty else {
            abstractSuggestionErrors[id] = "Choose a model in Settings > Language models to suggest an abstract."
            return
        }
        guard !cards.isEmpty else {
            abstractSuggestionErrors[id] = "Add content cards before suggesting an abstract."
            return
        }

        do {
            let connection: OllamaConnection?
            if useFoundationModels || useCoreAIQwen3 {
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
                useCoreAIQwen3: useCoreAIQwen3,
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

private struct ProductSourceDragItem: Codable, Sendable, Transferable {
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

struct ProductView: View {
    private enum ContentCardsLayout: String {
        case list
        case grid
    }

    private enum ResearchNotesLayout: String {
        case list
        case grid
    }

    private enum RightPane: String, CaseIterable, Identifiable {
        case preview
        case researchNotes
        case contentCards

        var id: String { rawValue }

        var title: String {
            switch self {
            case .preview: "Preview"
            case .researchNotes: "Research Notes"
            case .contentCards: "Content Cards"
            }
        }

        var symbolName: String {
            switch self {
            case .preview: "doc.text.magnifyingglass"
            case .researchNotes: "note.text"
            case .contentCards: "rectangle.stack"
            }
        }
    }

    private enum PendingAction {
        case newProduct
        case openProduct(UUID)
    }

    @StateObject private var model = ProductEditorModel()
    @Environment(\.researchWorkspaceID) private var researchWorkspaceID
    @Environment(\.navigateToContentCard) private var navigateToContentCard
    @State private var isOpenSheetPresented = false
    @State private var isDiscardConfirmationPresented = false
    @State private var pendingAction: PendingAction?
    @State private var pendingContentCardDeletion: ContentCard?
    @AppStorage("productRightPane") private var selectedRightPane = RightPane.preview
    @AppStorage("productContentCardsLayout") private var contentCardsLayout = ContentCardsLayout.list
    @AppStorage("productResearchNotesLayout") private var researchNotesLayout = ResearchNotesLayout.list
    @AppStorage("productCitationLocality") private var citationLocality = ProductCitationLocality.block
    @AppStorage("productCitationDetailLevel")
    private var citationDetailLevel = ProductCitationDetailLevel.albumTitle
    @State private var collapsedChapterIDs = Set<UUID>()
    @State private var collapsedSectionIDs = Set<UUID>()
    @AppStorage("mystExportBibTeX") private var includeBibTeXInMySTExport = false
    @AppStorage("mystAuthorName") private var mySTAuthorName = ""
    @AppStorage(LanguageModelProvider.foundationModelsPreferenceKey)
    private var useFoundationModels = false
    @AppStorage(LanguageModelProvider.coreAIQwen3PreferenceKey)
    private var useCoreAIQwen3 = false
    @AppStorage("ollamaURL") private var ollamaURL = ""
    @AppStorage("ollamaSummarizationModel")
    private var selectedModel = OllamaModel.preferredSummarizationModelName
    @AppStorage("ollamaContextTokenLimit") private var contextTokenLimit = OllamaTokenLimit.defaultContext
    @AppStorage("ollamaOutputTokenLimit") private var outputTokenLimit = OllamaTokenLimit.defaultOutput
    private let compactLayout: Bool
    private let isVisible: Bool
    private let toggleCompactLayout: () -> Void
    private let sourceContentCards: [ContentCard]
    private let sourceContentCardsErrors: [String]
    private let consumeContentCard: (ContentCard) -> Void
    private let returnContentCard: (ContentCard) -> Void
    private let openResearchNote: (ResearchNote) -> Void

    init(
        compactLayout: Bool = false,
        isVisible: Bool,
        toggleCompactLayout: @escaping () -> Void,
        sourceContentCards: [ContentCard],
        sourceContentCardsErrors: [String] = [],
        consumeContentCard: @escaping (ContentCard) -> Void,
        returnContentCard: @escaping (ContentCard) -> Void,
        openResearchNote: @escaping (ResearchNote) -> Void
    ) {
        self.compactLayout = compactLayout
        self.isVisible = isVisible
        self.toggleCompactLayout = toggleCompactLayout
        self.sourceContentCards = sourceContentCards
        self.sourceContentCardsErrors = sourceContentCardsErrors
        self.consumeContentCard = consumeContentCard
        self.returnContentCard = returnContentCard
        self.openResearchNote = openResearchNote
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                TextField("Product name", text: $model.productName)
                    .textFieldStyle(.roundedBorder)
                    .font(.title2.weight(.semibold))
                    .frame(minWidth: 100, idealWidth: 240, maxWidth: 300)
                    .accessibilityLabel("Product name")
                    .help("Edit product name")

                Spacer(minLength: 12)

                Button("New") {
                    request(.newProduct)
                }
                .help("Create a new product")

                Button("Open…") {
                    model.refreshProducts()
                    isOpenSheetPresented = true
                }
                .help("Open a saved product")

                Button("Save") {
                    model.saveProduct()
                }
                .disabled(model.productName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .keyboardShortcut("s", modifiers: .command)
                .help("Save product")

                Button("Export MyST…", action: exportMySTProject)
                    .disabled(model.productName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .help("Export this Product as a MyST book project")

                Button {
                    toggleCompactLayout()
                } label: {
                    Image(systemName: compactLayout ? "rectangle.expand.vertical" : "rectangle.compress.vertical")
                }
                .buttonStyle(.plain)
                .help(compactLayout ? "Use comfortable spacing" : "Use compact spacing")
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)

            Divider()

            HSplitView {
                VStack(spacing: 0) {
                    HStack {
                        Text("Product Structure")
                            .font(.headline)
                        Spacer()
                        Button(action: pasteFromClipboard) {
                            Label("Paste", systemImage: "doc.on.clipboard")
                        }
                        .help("Paste clipboard text or an image into the product")
                        Text(model.contentCards.count.formatted())
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, compactLayout ? 6 : 10)

                    Divider()

                    if !model.usesSections {
                        ProductHierarchyPrompt(
                            title: "Use sections",
                            compactLayout: compactLayout,
                            action: model.useSections
                        )
                        .padding(.horizontal, compactLayout ? 8 : 14)
                    } else if !model.usesChapters {
                        ProductHierarchyPrompt(
                            title: "Use chapters",
                            compactLayout: compactLayout,
                            action: model.useChapters
                        )
                        .padding(.horizontal, compactLayout ? 8 : 14)
                    }

                    ScrollView {
                        VStack(alignment: .leading, spacing: compactLayout ? 5 : 12) {
                            ForEach(model.chapters) { chapter in
                                if model.usesChapters {
                                    HStack(alignment: .top, spacing: 6) {
                                        ProductHierarchyHeader(
                                            level: .chapter,
                                            title: chapterTitleBinding(chapter.id),
                                            abstract: chapterAbstractBinding(chapter.id),
                                            compactLayout: compactLayout,
                                            isCollapsed: collapsedChapterIDs.contains(chapter.id),
                                            isSuggestingAbstract: model.isSuggestingAbstract(chapter.id),
                                            abstractSuggestionError: model.abstractSuggestionError(chapter.id),
                                            suggestAbstract: {
                                                await model.suggestChapterAbstract(
                                                    chapter.id,
                                                    useFoundationModels: useFoundationModels,
                                                    useCoreAIQwen3: useCoreAIQwen3,
                                                    baseURL: ollamaURL,
                                                    model: selectedModel,
                                                    contextTokenLimit: contextTokenLimit,
                                                    outputTokenLimit: outputTokenLimit
                                                )
                                            },
                                            toggleCollapse: {
                                                toggleChapter(chapter.id)
                                            }
                                        )
                                        Button {
                                            model.addChapter(after: chapter.id)
                                        } label: {
                                            Image(systemName: "plus")
                                        }
                                        .buttonStyle(.borderless)
                                        .help("Add a chapter after this one")
                                        .accessibilityLabel("Add chapter")
                                        if chapter.contentCards.isEmpty, model.chapters.count > 1 {
                                            Button {
                                                model.removeEmptyChapter(chapter.id)
                                            } label: {
                                                Image(systemName: "xmark")
                                            }
                                            .buttonStyle(.borderless)
                                            .help("Remove empty chapter")
                                            .accessibilityLabel("Remove empty chapter")
                                        }
                                    }
                                }

                                if !collapsedChapterIDs.contains(chapter.id) {
                                    ForEach(chapter.sections) { section in
                                        VStack(alignment: .leading, spacing: compactLayout ? 3 : 7) {
                                            if model.usesSections {
                                                HStack(alignment: .top, spacing: 6) {
                                                    ProductHierarchyHeader(
                                                        level: .section,
                                                        title: sectionTitleBinding(section.id),
                                                        abstract: sectionAbstractBinding(section.id),
                                                        compactLayout: compactLayout,
                                                        isCollapsed: collapsedSectionIDs.contains(section.id),
                                                        isSuggestingAbstract: model.isSuggestingAbstract(section.id),
                                                        abstractSuggestionError: model.abstractSuggestionError(section.id),
                                                        suggestAbstract: {
                                                            await model.suggestSectionAbstract(
                                                                section.id,
                                                                useFoundationModels: useFoundationModels,
                                                                useCoreAIQwen3: useCoreAIQwen3,
                                                                baseURL: ollamaURL,
                                                                model: selectedModel,
                                                                contextTokenLimit: contextTokenLimit,
                                                                outputTokenLimit: outputTokenLimit
                                                            )
                                                        },
                                                        toggleCollapse: {
                                                            toggleSection(section.id)
                                                        }
                                                    )
                                                    Button {
                                                        model.addSection(after: section.id)
                                                    } label: {
                                                        Image(systemName: "plus")
                                                    }
                                                    .buttonStyle(.borderless)
                                                    .help("Add a section after this one")
                                                    .accessibilityLabel("Add section")
                                                    if section.contentCards.isEmpty, chapter.sections.count > 1 {
                                                        Button {
                                                            model.removeEmptySection(section.id)
                                                        } label: {
                                                            Image(systemName: "xmark")
                                                        }
                                                        .buttonStyle(.borderless)
                                                        .help("Remove empty section")
                                                        .accessibilityLabel("Remove empty section")
                                                    }
                                                }
                                            }

                                            if !collapsedSectionIDs.contains(section.id) {
                                                ForEach(section.contentCards) { productCard in
                                                    let index = model.flatIndex(of: productCard.id)
                                                    ProductCardRow(
                                                        productCard: productCard,
                                                        index: index,
                                                        count: model.contentCards.count,
                                                        compactLayout: compactLayout,
                                                        moveDestinations: moveDestinations(from: section.id),
                                                        renderingHint: productCard.renderingHint,
                                                        updateRenderingHint: {
                                                            model.updateRenderingHint($0, for: productCard.id)
                                                        },
                                                        duplicate: {
                                                            model.duplicateCard(id: productCard.id)
                                                        },
                                                        move: { model.moveCard(id: productCard.id, by: $0) },
                                                        moveToSection: {
                                                            model.moveCard(id: productCard.id, toSectionID: $0)
                                                        },
                                                        dropCard: {
                                                            model.moveCard(
                                                                id: $0,
                                                                relativeTo: productCard.id,
                                                                after: $1
                                                            )
                                                        },
                                                        remove: { removeProductCard(id: productCard.id) }
                                                    )

                                                    if model.usesSections,
                                                       section.contentCards.last?.id != productCard.id {
                                                        ProductCardSplitMenu(
                                                            compactLayout: compactLayout,
                                                            offersChapter: model.usesChapters,
                                                            splitSection: { model.splitSection(after: productCard.id) },
                                                            splitChapter: { model.splitChapter(after: productCard.id) }
                                                        )
                                                    }
                                                }
                                            }

                                            if model.usesChapters,
                                               let sectionIndex = chapter.sections.firstIndex(where: { $0.id == section.id }),
                                               sectionIndex + 1 < chapter.sections.count {
                                                ProductChapterBoundary(
                                                    compactLayout: compactLayout,
                                                    action: {
                                                        model.splitChapter(
                                                            beforeSectionID: chapter.sections[sectionIndex + 1].id
                                                        )
                                                    }
                                                )
                                            }
                                        }
                                        .onDrop(
                                            of: Self.productDropTypes,
                                            isTargeted: nil
                                        ) { providers in
                                            handleDrop(providers, to: section.id)
                                        }
                                    }
                                }
                            }

                            if model.contentCards.isEmpty {
                                VStack(spacing: 8) {
                                    Image(systemName: "rectangle.stack.badge.plus")
                                        .font(.title2)
                                        .foregroundStyle(.secondary)
                                    Text("Drop content cards here")
                                        .font(.callout)
                                        .foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, minHeight: 140)
                                .contentShape(Rectangle())
                            }
                        }
                        .padding(compactLayout ? 8 : 14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .onDrop(
                        of: Self.productDropTypes,
                        isTargeted: nil
                    ) { providers in
                        handleDrop(providers)
                    }
                }
                .frame(minWidth: 250, idealWidth: 400, maxWidth: .infinity, maxHeight: .infinity)

                VStack(spacing: 0) {
                    Picker("Product pane", selection: $selectedRightPane) {
                        ForEach(RightPane.allCases) { pane in
                            Label(pane.title, systemImage: pane.symbolName)
                                .labelStyle(.iconOnly)
                                .help(pane.title)
                                .tag(pane)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .accessibilityLabel("Product pane")
                    .padding(.horizontal, 14)
                    .padding(.vertical, compactLayout ? 6 : 10)
                    Divider()

                    switch selectedRightPane {
                    case .preview:
                        previewPane
                    case .researchNotes:
                        researchNotesPane
                    case .contentCards:
                        contentCardsPane
                    }
                }
                .frame(minWidth: 250, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .sheet(isPresented: $isOpenSheetPresented) {
            NavigationStack {
                Group {
                    if model.products.isEmpty {
                        Text("No saved products yet.")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        List(model.products) { product in
                            Button {
                                isOpenSheetPresented = false
                                request(.openProduct(product.id))
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(product.name)
                                        .font(.headline)
                                    Text("\(product.contentCards.count.formatted()) content cards")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .appListRow()
                            }
                            .buttonStyle(.plain)
                        }
                        .appListSurface()
                    }
                }
                .navigationTitle("Open Product")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") {
                            isOpenSheetPresented = false
                        }
                    }
                }
            }
            .frame(minWidth: 420, minHeight: 320)
        }
        .confirmationDialog(
            "Discard unsaved changes?",
            isPresented: $isDiscardConfirmationPresented,
            titleVisibility: .visible
        ) {
            Button("Discard Changes", role: .destructive) {
                performPendingAction()
            }
            Button("Cancel", role: .cancel) {
                pendingAction = nil
            }
        } message: {
            Text("Your unsaved product changes will be lost.")
        }
        .alert(
            "Product Error",
            isPresented: Binding(
                get: { model.errorMessage != nil },
                set: { if !$0 { model.clearError() } }
            )
        ) {
            Button("OK", role: .cancel) {
                model.clearError()
            }
        } message: {
            Text(model.errorMessage ?? "")
        }
        .task(id: "\(isVisible)-\(selectedRightPane.rawValue)") {
            if isVisible, selectedRightPane == .researchNotes {
                await model.refreshResearchNotes(workspaceID: researchWorkspaceID)
            }
        }
        .task {
            model.refreshProducts()
        }
    }

    private var availableContentCards: [ContentCard] {
        let assignedIDs = Set(model.contentCards.map(\.card.id))
        return sourceContentCards.filter { !assignedIDs.contains($0.id) }
    }

    private var consolidatedMarkdown: String {
        model.consolidatedMarkdown(
            citationLocality: citationLocality,
            citationDetailLevel: citationDetailLevel
        )
    }

    private var availableResearchNotes: [ResearchNote] {
        let assignedIDs = Set(
            model.contentCards
                .filter { $0.card.origin == .researchNote }
                .compactMap { $0.card.sourceIdentifier }
        )
        return model.researchNotes.filter {
            !assignedIDs.contains($0.id)
                && !$0.markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    private var previewPane: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Preview")
                    .font(.headline)
                Spacer()
                Picker("Citation locality", selection: $citationLocality) {
                    ForEach(ProductCitationLocality.allCases) { locality in
                        Text(locality.title).tag(locality)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .accessibilityLabel("Citation locality")
                Picker("Citation details", selection: $citationDetailLevel) {
                    ForEach(ProductCitationDetailLevel.allCases) { detail in
                        Text(detail.title).tag(detail)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .accessibilityLabel("Citation detail level")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, compactLayout ? 6 : 10)

            Divider()

            if consolidatedMarkdown.isEmpty {
                Text("The preview will appear here.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    MarkdownAnswerView(markdown: consolidatedMarkdown)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(14)
                }
                .markdownOutputSurface()
            }
        }
    }

    private var researchNotesPane: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Research Notes")
                    .font(.headline)
                Spacer()
                Text(availableResearchNotes.count.formatted())
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Picker("Research Notes display", selection: $researchNotesLayout) {
                    Image(systemName: "list.bullet")
                        .help("List view")
                        .tag(ResearchNotesLayout.list)
                    Image(systemName: "square.grid.2x2")
                        .help("Grid view")
                        .tag(ResearchNotesLayout.grid)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
                .accessibilityLabel("Research Notes display")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, compactLayout ? 6 : 10)
            Divider()

            if model.isLoadingResearchNotes {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error = model.researchNotesError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
                    .padding(14)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else if availableResearchNotes.isEmpty {
                Text("No available research notes. Drag notes here to return them.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(20)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    switch researchNotesLayout {
                    case .list:
                        LazyVStack(alignment: .leading, spacing: compactLayout ? 6 : 10) {
                            ForEach(availableResearchNotes) { note in
                                researchNoteRow(note)
                            }
                        }
                        .padding(compactLayout ? 8 : 14)
                    case .grid:
                        LazyVGrid(
                            columns: [
                                GridItem(
                                    .adaptive(minimum: compactLayout ? 160 : 210),
                                    spacing: compactLayout ? 8 : 12
                                )
                            ],
                            alignment: .leading,
                            spacing: compactLayout ? 8 : 12
                        ) {
                            ForEach(availableResearchNotes) { note in
                                researchNoteRow(note)
                            }
                        }
                        .padding(compactLayout ? 8 : 14)
                    }
                }
            }
        }
        .dropDestination(for: String.self) { values, _ in
            returnToSourceList(values, source: .researchNotes)
        }
    }

    private var contentCardsPane: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Content Cards")
                    .font(.headline)
                Spacer()
                Text(availableContentCards.count.formatted())
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Picker("Content Cards display", selection: $contentCardsLayout) {
                    Image(systemName: "list.bullet")
                        .help("List view")
                        .tag(ContentCardsLayout.list)
                    Image(systemName: "square.grid.2x2")
                        .help("Grid view")
                        .tag(ContentCardsLayout.grid)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
                .accessibilityLabel("Content Cards display")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, compactLayout ? 6 : 10)
            Divider()

            if !sourceContentCardsErrors.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(sourceContentCardsErrors, id: \.self) { error in
                        Label(error, systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(compactLayout ? 8 : 12)
            }

            if availableContentCards.isEmpty {
                Text("No saved Content Cards. Save cards from other views or drag them here to return them.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(20)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    switch contentCardsLayout {
                    case .list:
                        LazyVStack(alignment: .leading, spacing: compactLayout ? 6 : 10) {
                            ForEach(availableContentCards) { card in
                                contentCardRow(card)
                            }
                        }
                        .padding(compactLayout ? 8 : 14)
                    case .grid:
                        LazyVGrid(
                            columns: [
                                GridItem(
                                    .adaptive(minimum: compactLayout ? 150 : 190),
                                    spacing: compactLayout ? 8 : 12
                                )
                            ],
                            alignment: .leading,
                            spacing: compactLayout ? 8 : 12
                        ) {
                            ForEach(availableContentCards) { card in
                                contentCardRow(card)
                            }
                        }
                        .padding(compactLayout ? 8 : 14)
                    }
                }
            }
        }
        .dropDestination(for: String.self) { values, _ in
            returnToSourceList(values, source: .contentCards)
        }
        .confirmationDialog(
            "Delete saved Content Card?",
            isPresented: Binding(
                get: { pendingContentCardDeletion != nil },
                set: { if !$0 { pendingContentCardDeletion = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let pendingContentCardDeletion {
                    consumeContentCard(pendingContentCardDeletion)
                }
                pendingContentCardDeletion = nil
            }
            Button("Cancel", role: .cancel) {
                pendingContentCardDeletion = nil
            }
        } message: {
            Text(
                pendingContentCardDeletion.map {
                    "'\($0.title)' will be removed from Saved Content Cards."
                } ?? "This removes the card from Saved Content Cards."
            )
        }
    }

    private func researchNoteRow(_ note: ResearchNote) -> some View {
        let card = ContentCard.researchNote(note)
        let assetIdentifier = model.researchNoteAssetIdentifier(note)
        return Group {
            if researchNotesLayout == .list {
                HStack(alignment: .top, spacing: compactLayout ? 8 : 12) {
                    researchNoteThumbnail(assetIdentifier: assetIdentifier, size: compactLayout ? 48 : 64)
                    researchNoteSummary(note)
                }
            } else {
                VStack(alignment: .leading, spacing: compactLayout ? 6 : 9) {
                    HStack {
                        researchNoteThumbnail(assetIdentifier: assetIdentifier, size: compactLayout ? 54 : 68)
                        Spacer(minLength: 0)
                    }
                    researchNoteSummary(note)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(compactLayout ? 8 : 10)
        .background(.background, in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(.quaternary, lineWidth: 1)
        }
        .draggable(ProductSourceDragItem(card: card, source: .researchNotes))
        .onTapGesture(count: 2) {
            openResearchNote(note)
        }
        .help("Double-click to open the image and note, or drag into Product Structure")
    }

    private func researchNoteSummary(_ note: ResearchNote) -> some View {
        VStack(alignment: .leading, spacing: compactLayout ? 3 : 5) {
            Text(model.researchNoteTitle(note))
                .font(.headline)
                .lineLimit(2)
            Text(note.markdown)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(compactLayout ? 2 : 5)
            Text("Updated \(note.updatedAt.formatted(date: .abbreviated, time: .shortened))")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func researchNoteThumbnail(assetIdentifier: String?, size: CGFloat) -> some View {
        if let assetIdentifier, !assetIdentifier.isEmpty {
            PhotoAssetThumbnail(assetIdentifier: assetIdentifier, targetSize: max(160, size * 2))
                .frame(width: size, height: size)
        } else {
            Image(systemName: "photo")
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(width: size, height: size)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
        }
    }

    private func contentCardRow(_ card: ContentCard) -> some View {
        let preview = card.displayContent.isEmpty
            ? (card.pastedImagePNGData == nil ? "No text preview" : "Pasted image")
            : card.displayContent
        return VStack(alignment: .leading, spacing: compactLayout ? 3 : 6) {
            HStack(alignment: .top, spacing: 6) {
                Text(card.title)
                    .font(.headline)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Button {
                    pendingContentCardDeletion = card
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Delete saved Content Card")
                .accessibilityLabel("Delete \(card.title)")
            }
            if !card.context.isEmpty {
                Text(card.context)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(compactLayout ? 1 : 2)
            }
            Text(preview)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(compactLayout ? 3 : 5)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(compactLayout ? 8 : 11)
        .background(.background, in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(.quaternary, lineWidth: 1)
        }
        .draggable(ProductSourceDragItem(card: card, source: .contentCards))
        .onTapGesture(count: 2) {
            navigateToContentCard(card)
        }
        .help("Double-click to open the source, or drag into Product Structure")
    }

    private func chapterTitleBinding(_ id: UUID) -> Binding<String> {
        Binding(
            get: { model.chapterTitle(id) },
            set: { model.updateChapterTitle(id, to: $0) }
        )
    }

    private func exportMySTProject() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Export Here"
        panel.message = "A new MyST project folder will be created inside the selected folder."
        guard panel.runModal() == .OK, let parentDirectoryURL = panel.url else { return }
        if let projectURL = model.exportMySTProject(
            to: parentDirectoryURL,
            includeBibTeX: includeBibTeXInMySTExport,
            authorName: mySTAuthorName,
            citationLocality: citationLocality,
            citationDetailLevel: citationDetailLevel
        ) {
            NSWorkspace.shared.activateFileViewerSelecting([projectURL])
        }
    }

    private func pasteFromClipboard() {
        let pasteboard = NSPasteboard.general
        if let image = pasteboard.readObjects(
            forClasses: [NSImage.self],
            options: nil
        )?.first as? NSImage {
            guard let card = pastedImageCard(from: image) else {
                model.reportError("The clipboard image could not be read.")
                return
            }
            model.addCards([card])
            model.clearError()
            return
        }

        if let text = pasteboard.string(forType: .string),
           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            model.addCards([.pasted(text: text)])
            model.clearError()
            return
        }
        model.reportError("The clipboard does not contain plain text or an image.")
    }

    private static let productDropTypes = [
        UTType.json.identifier,
        UTType.plainText.identifier,
        UTType.image.identifier
    ]

    private func handleDrop(_ providers: [NSItemProvider], to sectionID: UUID? = nil) -> Bool {
        guard !providers.isEmpty else { return false }
        Task { @MainActor in
            do {
                var cards: [(card: ContentCard, source: ProductContentCard.Source?)] = []
                var existingCardIDs: [UUID] = []
                for provider in providers {
                    if let id = try await productCardID(from: provider) {
                        existingCardIDs.append(id)
                    } else if let sourceCard = try await productSourceCard(from: provider) {
                        cards.append((sourceCard.card, sourceCard.source))
                    } else if let card = try await contentCard(from: provider) {
                        let source: ProductContentCard.Source?
                        if card.origin == .researchNote {
                            source = .researchNotes
                        } else if sourceContentCards.contains(where: {
                            $0.deduplicationHash == card.deduplicationHash
                        }) {
                            source = .contentCards
                        } else {
                            source = nil
                        }
                        cards.append((card, source))
                    }
                }
                guard !cards.isEmpty || !existingCardIDs.isEmpty else {
                    model.reportError("Drop plain text, an image, or a content card.")
                    return
                }
                for id in existingCardIDs {
                    if let sectionID {
                        model.moveCard(id: id, toSectionID: sectionID)
                    } else {
                        model.moveCardToLastSection(id: id)
                    }
                }
                for sourceCard in cards {
                    model.addCards([sourceCard.card], source: sourceCard.source, to: sectionID)
                    if sourceCard.source == .contentCards,
                       model.contentCards.contains(where: { $0.card.id == sourceCard.card.id }) {
                        consumeContentCard(sourceCard.card)
                    }
                }
                model.clearError()
            } catch {
                model.reportError("Could not read dropped content: \(error.localizedDescription)")
            }
        }
        return true
    }

    private func productCardID(from provider: NSItemProvider) async throws -> UUID? {
        guard provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
              let data = try await droppedData(from: provider, type: .plainText),
              let value = String(data: data, encoding: .utf8),
              let id = ProductCardDragPayload.cardID(from: value),
              model.contentCards.contains(where: { $0.id == id }) else {
            return nil
        }
        return id
    }

    private func productSourceCard(from provider: NSItemProvider) async throws -> ProductSourceDragItem? {
        guard provider.hasItemConformingToTypeIdentifier(UTType.json.identifier),
              let data = try await droppedData(from: provider, type: .json) else {
            return nil
        }
        return try? JSONDecoder().decode(ProductSourceDragItem.self, from: data)
    }

    private func contentCard(from provider: NSItemProvider) async throws -> ContentCard? {
        if provider.hasItemConformingToTypeIdentifier(UTType.json.identifier),
           let data = try await droppedData(from: provider, type: .json),
           let card = try? JSONDecoder().decode(ContentCard.self, from: data) {
            return card
        }

        if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
            guard let data = try await droppedData(from: provider, type: .image),
                  let image = NSImage(data: data),
                  let card = pastedImageCard(from: image) else {
                throw ProductDropError.unreadableImage
            }
            return card
        }

        if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
            guard let data = try await droppedData(from: provider, type: .plainText),
                  let text = String(data: data, encoding: .utf8),
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ProductDropError.unreadableText
            }
            return .pasted(text: text)
        }

        return nil
    }

    private func returnToSourceList(_ values: [String], source: ProductContentCard.Source) -> Bool {
        var didReturnCard = false
        for value in values {
            guard let id = ProductCardDragPayload.cardID(from: value),
                  model.productCard(id: id)?.source == source,
                  let returnedCard = model.removeCard(id: id) else {
                continue
            }
            if source == .contentCards,
               !model.contentCards.contains(where: { $0.card.id == returnedCard.card.id }) {
                returnContentCard(returnedCard.card)
            }
            didReturnCard = true
        }
        return didReturnCard
    }

    private func removeProductCard(id: UUID) {
        guard let removedCard = model.removeCard(id: id) else { return }
        if removedCard.source == .contentCards,
           !model.contentCards.contains(where: { $0.card.id == removedCard.card.id }) {
            returnContentCard(removedCard.card)
        }
    }

    private func droppedData(from provider: NSItemProvider, type: UTType) async throws -> Data? {
        try await withCheckedThrowingContinuation { continuation in
            provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: data)
                }
            }
        }
    }

    private func pastedImageCard(from image: NSImage) -> ContentCard? {
        guard let tiffData = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffData),
              let pngData = bitmap.representation(using: .png, properties: [:]) else {
            return nil
        }
        return .pasted(imagePNGData: pngData)
    }

    private func chapterAbstractBinding(_ id: UUID) -> Binding<String> {
        Binding(
            get: { model.chapterAbstract(id) },
            set: { model.updateChapterAbstract(id, to: $0) }
        )
    }

    private func sectionTitleBinding(_ id: UUID) -> Binding<String> {
        Binding(
            get: { model.sectionTitle(id) },
            set: { model.updateSectionTitle(id, to: $0) }
        )
    }

    private func sectionAbstractBinding(_ id: UUID) -> Binding<String> {
        Binding(
            get: { model.sectionAbstract(id) },
            set: { model.updateSectionAbstract(id, to: $0) }
        )
    }

    private func moveDestinations(from sectionID: UUID) -> [ProductSectionDestination] {
        model.chapters.flatMap { chapter in
            chapter.sections
                .filter { $0.id != sectionID }
                .map { section in
                    ProductSectionDestination(
                        id: section.id,
                        title: model.usesChapters
                            ? "\(chapter.title) — \(section.title)"
                            : section.title
                    )
                }
        }
    }

    private func toggleChapter(_ id: UUID) {
        if collapsedChapterIDs.contains(id) {
            collapsedChapterIDs.remove(id)
        } else {
            collapsedChapterIDs.insert(id)
        }
    }

    private func toggleSection(_ id: UUID) {
        if collapsedSectionIDs.contains(id) {
            collapsedSectionIDs.remove(id)
        } else {
            collapsedSectionIDs.insert(id)
        }
    }

    private func request(_ action: PendingAction) {
        guard model.hasUnsavedChanges else {
            perform(action)
            return
        }
        pendingAction = action
        isDiscardConfirmationPresented = true
    }

    private func performPendingAction() {
        guard let pendingAction else { return }
        model.sourceContentCardsToReturnWhenDiscarding().forEach(returnContentCard)
        model.sourceContentCardsToConsumeWhenDiscarding().forEach(consumeContentCard)
        perform(pendingAction)
        self.pendingAction = nil
    }

    private func perform(_ action: PendingAction) {
        switch action {
        case .newProduct:
            model.startNewProduct()
        case .openProduct(let id):
            model.openProduct(id: id)
        }
    }
}

private enum ProductHierarchyLevel {
    case chapter
    case section

    var title: String {
        switch self {
        case .chapter: "chapter"
        case .section: "section"
        }
    }

    var titlePlaceholder: String {
        switch self {
        case .chapter: "Chapter title"
        case .section: "Section title"
        }
    }

    var abstractPlaceholder: String {
        switch self {
        case .chapter: "Add a chapter abstract…"
        case .section: "Add a section abstract…"
        }
    }

    var abstractSuggestionTitle: String {
        switch self {
        case .chapter: "Suggest chapter abstract"
        case .section: "Suggest section abstract"
        }
    }

    var titleFont: Font {
        switch self {
        case .chapter: .title3.weight(.semibold)
        case .section: .headline
        }
    }

    var indentation: CGFloat {
        switch self {
        case .chapter: 0
        case .section: 14
        }
    }
}

private struct ProductHierarchyHeader: View {
    let level: ProductHierarchyLevel
    @Binding var title: String
    @Binding var abstract: String
    let compactLayout: Bool
    let isCollapsed: Bool
    let isSuggestingAbstract: Bool
    let abstractSuggestionError: String?
    let suggestAbstract: () async -> Void
    let toggleCollapse: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: compactLayout ? 4 : 7) {
            Button(action: toggleCollapse) {
                Image(systemName: "triangle.fill")
                    .font(.system(size: 7))
                    .rotationEffect(.degrees(isCollapsed ? 90 : 180))
                    .frame(width: 12, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help(isCollapsed ? "Expand \(level.title)" : "Collapse \(level.title)")
            .accessibilityLabel(isCollapsed ? "Expand \(level.title)" : "Collapse \(level.title)")

            VStack(alignment: .leading, spacing: compactLayout ? 2 : 5) {
                TextField(level.titlePlaceholder, text: $title)
                    .font(level.titleFont)
                    .textFieldStyle(.plain)

                TextField(level.abstractPlaceholder, text: $abstract, axis: .vertical)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(compactLayout ? 1...2 : 1...4)
                    .textFieldStyle(.plain)

                if abstract.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button {
                        Task { await suggestAbstract() }
                    } label: {
                        if isSuggestingAbstract {
                            ProgressView()
                                .controlSize(.small)
                            Text("Suggesting…")
                        } else {
                            Label("Suggest…", systemImage: "sparkles")
                        }
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .disabled(isSuggestingAbstract)
                    .accessibilityLabel(level.abstractSuggestionTitle)
                }

                if let abstractSuggestionError {
                    Text(abstractSuggestionError)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, level.indentation)
        .padding(.vertical, compactLayout ? 3 : 7)
    }
}

private struct ProductCardSplitMenu: View {
    let compactLayout: Bool
    let offersChapter: Bool
    let splitSection: () -> Void
    let splitChapter: () -> Void

    var body: some View {
        Menu {
            Button(action: splitSection) {
                Label("Start a section after this card", systemImage: "rectangle.split.1x2")
            }
            if offersChapter {
                Button(action: splitChapter) {
                    Label("Start a chapter after this card", systemImage: "book.closed")
                }
            }
        } label: {
            splitSeparatorLabel("Split here", compactLayout: compactLayout)
        }
        .menuStyle(.borderlessButton)
        .foregroundStyle(.secondary.opacity(0.55))
        .accessibilityLabel("Split content here")
    }
}

private struct ProductHierarchyPrompt: View {
    let title: String
    let compactLayout: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Rectangle()
                    .fill(.quaternary)
                    .frame(height: 1)
                Label(title, systemImage: "plus")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize()
                Rectangle()
                    .fill(.quaternary)
                    .frame(height: 1)
            }
            .padding(.vertical, compactLayout ? 2 : 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title == "Use sections"
            ? "Show section titles and abstracts"
            : "Show chapter titles and abstracts")
    }
}

private struct ProductChapterBoundary: View {
    let compactLayout: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            splitSeparatorLabel("Split here", compactLayout: compactLayout)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary.opacity(0.55))
        .accessibilityLabel("Start a new chapter here")
    }
}

private func splitSeparatorLabel(_ title: String, compactLayout: Bool) -> some View {
    HStack(spacing: 8) {
        Rectangle()
            .fill(.quaternary)
            .frame(height: 1)
        Text(title)
            .font(.caption2)
            .foregroundStyle(.tertiary)
            .fixedSize()
        Rectangle()
            .fill(.quaternary)
            .frame(height: 1)
    }
    .padding(.vertical, compactLayout ? 1 : 4)
    .contentShape(Rectangle())
}

private enum ProductDropError: LocalizedError {
    case unreadableImage
    case unreadableText

    var errorDescription: String? {
        switch self {
        case .unreadableImage:
            "The dropped image could not be read."
        case .unreadableText:
            "The dropped text could not be read."
        }
    }
}

private struct ProductSectionDestination: Identifiable {
    let id: UUID
    let title: String
}

private enum ProductCardDragPayload {
    private static let prefix = "aman-product-card:"

    static func identifier(for cardID: UUID) -> String {
        "\(prefix)\(cardID.uuidString)"
    }

    static func cardID(from value: String) -> UUID? {
        guard value.hasPrefix(prefix) else { return nil }
        return UUID(uuidString: String(value.dropFirst(prefix.count)))
    }
}

private struct ProductCardRow: View {
    let productCard: ProductContentCard
    let index: Int
    let count: Int
    let compactLayout: Bool
    let moveDestinations: [ProductSectionDestination]
    let renderingHint: ProductContentCard.RenderingHint
    let updateRenderingHint: (ProductContentCard.RenderingHint) -> Void
    let duplicate: () -> Void
    let move: (Int) -> Void
    let moveToSection: (UUID) -> Void
    let dropCard: (UUID, Bool) -> Bool
    let remove: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: compactLayout ? 6 : 10) {
            VStack(alignment: .leading, spacing: compactLayout ? 3 : 5) {
                HStack {
                    Text(productCard.card.title)
                        .font(.headline)
                        .lineLimit(2)
                }
                if !productCard.card.context.isEmpty {
                    Text(productCard.card.context)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(compactLayout ? 1 : 2)
                }
                if let imageData = productCard.card.pastedImagePNGData,
                   let image = NSImage(data: imageData) {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 180)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Text(productCard.card.content)
                    .font(.callout)
                    .lineLimit(compactLayout ? 2 : 4)
                    .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack {
                VStack(spacing: compactLayout ? 2 : 5) {
                    Button {
                        move(-1)
                    } label: {
                        Image(systemName: "arrow.up")
                    }
                    .disabled(index == 0)
                    .help("Move card up")
                    .accessibilityLabel("Move card up")

                    Button {
                        move(1)
                    } label: {
                        Image(systemName: "arrow.down")
                    }
                    .disabled(index == count - 1)
                    .help("Move card down")
                    .accessibilityLabel("Move card down")

                    if !moveDestinations.isEmpty {
                        Menu {
                            ForEach(moveDestinations) { destination in
                                Button(destination.title) {
                                    moveToSection(destination.id)
                                }
                            }
                        } label: {
                            Image(systemName: "arrowshape.turn.up.right")
                        }
                        .help("Move card to another section")
                        .accessibilityLabel("Move card to another section")
                    }

                    Button(action: duplicate) {
                        Image(systemName: "plus.square.on.square")
                    }
                    .disabled(productCard.source != nil)
                    .help(
                        productCard.source == nil
                            ? "Duplicate this card in the product"
                            : "Return this card to its source instead of duplicating it"
                    )
                    .accessibilityLabel("Duplicate this card in the product")

                    Button(action: remove) {
                        Image(systemName: "xmark")
                    }
                    .help(
                        productCard.source == nil
                            ? "Remove card from product"
                            : "Return card to its source list"
                    )
                    .accessibilityLabel(
                        productCard.source == nil
                            ? "Remove card from product"
                            : "Return card to its source list"
                    )
                }
                Spacer(minLength: 4)
                Menu {
                    ForEach(ProductContentCard.RenderingHint.allCases) { hint in
                        Button {
                            updateRenderingHint(hint)
                        } label: {
                            Label(hint.title, systemImage: hint.symbolName)
                        }
                    }
                } label: {
                    Image(systemName: renderingHint.symbolName)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                .menuStyle(.borderlessButton)
                .help("Rendering style: \(renderingHint.title)")
                .accessibilityLabel("Rendering style: \(renderingHint.title)")
            }
            .frame(maxHeight: .infinity)
            .buttonStyle(.borderless)
        }
        .padding(compactLayout ? 7 : 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background, in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(.quaternary, lineWidth: 1)
        }
        .background {
            GeometryReader { geometry in
                Color.clear
                    .dropDestination(for: String.self) { values, location in
                        guard let value = values.first,
                              let cardID = ProductCardDragPayload.cardID(from: value) else {
                            return false
                        }
                        return dropCard(cardID, location.y >= geometry.size.height / 2)
                    }
            }
        }
        .draggable(ProductCardDragPayload.identifier(for: productCard.id))
    }
}
