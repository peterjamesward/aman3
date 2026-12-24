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
            productToolbar

            Divider()

            HSplitView {
                structurePane
                    .frame(minWidth: 250, idealWidth: 400, maxWidth: .infinity, maxHeight: .infinity)

                rightPane
                    .frame(minWidth: 250, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .sheet(isPresented: $isOpenSheetPresented) {
            openProductSheet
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
