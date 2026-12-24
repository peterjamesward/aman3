import AppKit
import SwiftUI
import UniformTypeIdentifiers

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
