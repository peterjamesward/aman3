import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ProductView: View {
    enum ContentCardsLayout: String {
        case list
        case grid
    }

    enum ResearchNotesLayout: String {
        case list
        case grid
    }

    enum RightPane: String, CaseIterable, Identifiable {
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

    enum PendingAction {
        case newProduct
        case openProduct(UUID)
    }

    @StateObject var model = ProductEditorModel()
    @Environment(\.researchWorkspaceID) var researchWorkspaceID
    @Environment(\.navigateToContentCard) var navigateToContentCard
    @State var isOpenSheetPresented = false
    @State var isDiscardConfirmationPresented = false
    @State var pendingAction: PendingAction?
    @State var pendingContentCardDeletion: ContentCard?
    @AppStorage("productRightPane") var selectedRightPane = RightPane.preview
    @AppStorage("productContentCardsLayout") var contentCardsLayout = ContentCardsLayout.list
    @AppStorage("productResearchNotesLayout") var researchNotesLayout = ResearchNotesLayout.list
    @AppStorage("productCitationLocality") var citationLocality = ProductCitationLocality.block
    @AppStorage("productCitationDetailLevel")
    var citationDetailLevel = ProductCitationDetailLevel.albumTitle
    @State var collapsedChapterIDs = Set<UUID>()
    @State var collapsedSectionIDs = Set<UUID>()
    @AppStorage("mystExportBibTeX") var includeBibTeXInMySTExport = false
    @AppStorage("mystAuthorName") var mySTAuthorName = ""
    @AppStorage(LanguageModelProvider.foundationModelsPreferenceKey)
    var useFoundationModels = false
    @AppStorage("ollamaURL") var ollamaURL = ""
    @AppStorage("ollamaSummarizationModel")
    var selectedModel = OllamaModel.preferredSummarizationModelName
    @AppStorage("ollamaContextTokenLimit") var contextTokenLimit = OllamaTokenLimit.defaultContext
    @AppStorage("ollamaOutputTokenLimit") var outputTokenLimit = OllamaTokenLimit.defaultOutput
    let compactLayout: Bool
    let isVisible: Bool
    let toggleCompactLayout: () -> Void
    let sourceContentCards: [ContentCard]
    let sourceContentCardsErrors: [String]
    let consumeContentCard: (ContentCard) -> Void
    let returnContentCard: (ContentCard) -> Void
    let openResearchNote: (ResearchNote) -> Void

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

    func chapterTitleBinding(_ id: UUID) -> Binding<String> {
        Binding(
            get: { model.chapterTitle(id) },
            set: { model.updateChapterTitle(id, to: $0) }
        )
    }

    func exportMySTProject() {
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

    func chapterAbstractBinding(_ id: UUID) -> Binding<String> {
        Binding(
            get: { model.chapterAbstract(id) },
            set: { model.updateChapterAbstract(id, to: $0) }
        )
    }

    func sectionTitleBinding(_ id: UUID) -> Binding<String> {
        Binding(
            get: { model.sectionTitle(id) },
            set: { model.updateSectionTitle(id, to: $0) }
        )
    }

    func sectionAbstractBinding(_ id: UUID) -> Binding<String> {
        Binding(
            get: { model.sectionAbstract(id) },
            set: { model.updateSectionAbstract(id, to: $0) }
        )
    }

    func moveDestinations(from sectionID: UUID) -> [ProductSectionDestination] {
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

    func toggleChapter(_ id: UUID) {
        if collapsedChapterIDs.contains(id) {
            collapsedChapterIDs.remove(id)
        } else {
            collapsedChapterIDs.insert(id)
        }
    }

    func toggleSection(_ id: UUID) {
        if collapsedSectionIDs.contains(id) {
            collapsedSectionIDs.remove(id)
        } else {
            collapsedSectionIDs.insert(id)
        }
    }

    func request(_ action: PendingAction) {
        guard model.hasUnsavedChanges else {
            perform(action)
            return
        }
        pendingAction = action
        isDiscardConfirmationPresented = true
    }

    func performPendingAction() {
        guard let pendingAction else { return }
        model.sourceContentCardsToReturnWhenDiscarding().forEach(returnContentCard)
        model.sourceContentCardsToConsumeWhenDiscarding().forEach(consumeContentCard)
        perform(pendingAction)
        self.pendingAction = nil
    }

    func perform(_ action: PendingAction) {
        switch action {
        case .newProduct:
            model.startNewProduct()
        case .openProduct(let id):
            model.openProduct(id: id)
        }
    }
}
