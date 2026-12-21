import AppKit
import SwiftUI

struct AppShellView: View {
    let windowID: String
    let sceneWindowID: String
    let workspace: ResearchWorkspace
    let shouldRestoreOrphans: Bool
    @ObservedObject var navigationHistory: AppNavigationHistory

    @EnvironmentObject private var workspaceStore: ResearchWorkspaceStore
    @EnvironmentObject private var researchNotesCatalog: ResearchNotesCatalog
    @State private var selection: AppSection?
    @State private var visitedSections: Set<AppSection>
    @State private var planningFolders: [ResearchPlanFolder]
    @State private var planningBrowseRoute: PlanningBrowseRoute?
    @State private var planningSearchRoute: PlanningSearchRoute?
    @State private var imagePageID: String?
    @State private var imagePageOpensResearchNote = false
    @State private var didInitializeNavigationHistory = false
    @AppStorage("viewsSidebarVisible") private var isSidebarVisible = true
    @State private var savedContentCards: [ParkedContentCard] = []
    @State private var openContentCard: ContentCard?
    @State private var didRestoreSavedContentCards = false
    @State private var savedContentCardsStorageError: String?
    @State private var orphanStorageError: String?
    @State private var openContentCardStorageError: String?
    @State private var workspaceStorageError: String?
    @State private var cardToOpen: ContentCardRoute?
    @SceneStorage("parkedContentCards") private var legacySavedContentCardsData = Data()
    private let savedContentCardStore = ContentCardParkStore()
    private let openContentCardStore = OpenContentCardStore()
    @State private var browseSearchQuery: String
    @State private var browseSearchRequestID = 0
    @State private var searchQuery: String
    @State private var searchRequestID = 0
    @State private var semanticSearchQuery: String
    @State private var semanticSearchRequestID = 0
    @StateObject private var recentSemanticQuestions: RecentSemanticQuestions
    @State private var knowledgeBaseSearchQuery: String
    @State private var knowledgeBaseSearchRequestID = 0
    @AppStorage("searchTermMode") private var searchTermMode = SearchTermMode.all
    @State private var didInitializeLanguageModelAtLaunch = false
    @StateObject private var summaryQueue = SummaryQueueModel()
    @AppStorage(LanguageModelProvider.foundationModelsPreferenceKey)
    private var useFoundationModels = false
    @AppStorage(LanguageModelProvider.coreAIQwen3PreferenceKey)
    private var useCoreAIQwen3 = false
    @AppStorage("sortViewsAlphabetically") private var isAlphabetical = false
    @AppStorage("compactLayout") private var isCompactLayout = false
    @AppStorage("showSampleActivity") private var showSampleActivity = true
    @AppStorage("ollamaURL") private var ollamaURL = ""
    @AppStorage("ollamaSummarizationModel")
    private var ollamaSummarizationModel = OllamaModel.preferredSummarizationModelName
    @AppStorage("ollamaContextTokenLimit") private var ollamaContextTokenLimit = OllamaTokenLimit.defaultContext
    @AppStorage("ollamaOutputTokenLimit") private var ollamaOutputTokenLimit = OllamaTokenLimit.defaultOutput
    @AppStorage("ollamaStartupProblem") private var ollamaStartupProblem = ""
    @AppStorage("settingsSelectedSection") private var settingsSelectedSection = "general"

    init(
        windowID: String,
        sceneWindowID: String,
        workspace: ResearchWorkspace,
        shouldRestoreOrphans: Bool,
        navigationHistory: AppNavigationHistory
    ) {
        self.windowID = windowID
        self.sceneWindowID = sceneWindowID
        self.workspace = workspace
        self.shouldRestoreOrphans = shouldRestoreOrphans
        self.navigationHistory = navigationHistory
        _selection = State(initialValue: workspace.state.selectedSection)
        _visitedSections = State(initialValue: [workspace.state.selectedSection])
        _planningFolders = State(initialValue: workspace.state.planningFolders)
        _browseSearchQuery = State(initialValue: workspace.state.browseSearchQuery)
        _searchQuery = State(initialValue: workspace.state.searchQuery)
        _semanticSearchQuery = State(initialValue: workspace.state.semanticSearchQuery)
        _knowledgeBaseSearchQuery = State(initialValue: workspace.state.knowledgeBaseSearchQuery)
        if UserDefaults.standard.object(forKey: "searchTermMode") == nil {
            _searchTermMode = AppStorage(
                wrappedValue: workspace.state.searchTermMode,
                "searchTermMode"
            )
        }
        _recentSemanticQuestions = StateObject(
            wrappedValue: RecentSemanticQuestions(windowID: windowID)
        )
    }

    var body: some View {
        installLanguageModelObservers(
            VStack(spacing: 0) {
            HSplitView {
                if isSidebarVisible {
                    VStack(spacing: 0) {
                        HStack {
                            Text("Views")
                                .font(.headline)
                            Spacer()
                            Button {
                                isAlphabetical.toggle()
                            } label: {
                                Image(systemName: "arrow.up.arrow.down")
                            }
                            .buttonStyle(.plain)
                            .help(isAlphabetical ? "Show default order" : "Sort views alphabetically")
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)

                        Divider()

                        List(selection: $selection) {
                            Section("Workspace") {
                                ForEach(orderedSections) { section in
                                    Label(section.title, systemImage: section.symbol)
                                        .tag(section as AppSection?)
                                        .appListRow(isSelected: selection == section)
                                        .contentShape(Rectangle())
                                        .onTapGesture {
                                            selection = section
                                        }
                                }
                            }
                        }
                        .appListSurface()
                    }
                    .frame(minWidth: 210, idealWidth: 210, maxWidth: 280, maxHeight: .infinity)
                    .background(Color(nsColor: .windowBackgroundColor))
                }
                VStack(spacing: 0) {
                    if selection != .product {
                        HStack(spacing: 12) {
                            Text((selection ?? .overview).title)
                                .font(.title2.weight(.semibold))
                            if selection != .semanticSearch {
                                Spacer()
                            }

                            if selection == .overview {
                                Toggle("Sample activity", isOn: $showSampleActivity)
                                    .toggleStyle(.switch)
                                    .labelsHidden()
                                    .help("Show or hide sample activity")
                            }

                            if selection == .browse {
                                SearchTermPicker(selection: $searchTermMode)
                                SearchBar(query: $browseSearchQuery, onSubmit: performBrowseSearch)
                            } else if selection == .search {
                                SearchTermPicker(selection: $searchTermMode)
                                SearchBar(query: $searchQuery, onSubmit: performSearch)
                            } else if selection == .semanticSearch {
                                SearchBar(
                                    query: $semanticSearchQuery,
                                    onSubmit: performSemanticSearch,
                                    placeholder: "Ask a question about your archive",
                                    searchHelp: "Search semantically",
                                    isProminent: true,
                                    recentQueries: recentSemanticQuestions.questions,
                                    onSelectRecent: selectRecentSemanticQuestion
                                )
                            } else if selection == .knowledgeBase {
                                SearchBar(
                                    query: $knowledgeBaseSearchQuery,
                                    onSubmit: performKnowledgeBaseSearch,
                                    placeholder: "Search knowledge base",
                                    searchHelp: "Search all knowledge types"
                                )
                            }

                            Button {
                                isCompactLayout.toggle()
                            } label: {
                                Image(systemName: isCompactLayout ? "rectangle.expand.vertical" : "rectangle.compress.vertical")
                            }
                            .buttonStyle(.plain)
                            .help(isCompactLayout ? "Use comfortable spacing" : "Use compact spacing")
                        }
                        .padding(.horizontal, 24)
                        .padding(.vertical, 14)

                        Divider()
                    }

                    ZStack {
                        if visitedSections.contains(.overview) {
                            OverviewView(compactLayout: isCompactLayout, isVisible: selection == .overview)
                                .environmentObject(summaryQueue)
                                .opacity(selection == .overview ? 1 : 0)
                                .allowsHitTesting(selection == .overview)
                                .accessibilityHidden(selection != .overview)
                        }

                        if visitedSections.contains(.planning) {
                            PlanningView(
                                folders: $planningFolders,
                                onBrowse: openPlannedFolderInBrowse,
                                onSeekAndAsk: openPlannedFolderInSeekAndAsk
                            )
                            .opacity(selection == .planning ? 1 : 0)
                            .allowsHitTesting(selection == .planning)
                            .accessibilityHidden(selection != .planning)
                        }

                        if visitedSections.contains(.browse) {
                            BrowseView(
                                searchQuery: $browseSearchQuery,
                                searchRequestID: $browseSearchRequestID,
                                searchTermMode: $searchTermMode,
                                cardToOpen: $cardToOpen,
                                planningFolders: $planningFolders,
                                folderToOpen: $planningBrowseRoute
                            )
                            .opacity(selection == .browse ? 1 : 0)
                            .allowsHitTesting(selection == .browse)
                            .accessibilityHidden(selection != .browse)
                        }

                        if visitedSections.contains(.search) {
                            SearchView(
                                searchQuery: $searchQuery,
                                searchRequestID: $searchRequestID,
                                searchTermMode: $searchTermMode,
                                cardToOpen: $cardToOpen,
                                folderToSearch: $planningSearchRoute,
                                planningFolders: $planningFolders
                            )
                            .opacity(selection == .search ? 1 : 0)
                            .allowsHitTesting(selection == .search)
                            .accessibilityHidden(selection != .search)
                        }

                        if visitedSections.contains(.semanticSearch) {
                            SemanticSearchView(
                                searchQuery: $semanticSearchQuery,
                                searchRequestID: $semanticSearchRequestID,
                                cardToOpen: $cardToOpen,
                                recentQuestions: recentSemanticQuestions
                            )
                            .opacity(selection == .semanticSearch ? 1 : 0)
                            .allowsHitTesting(selection == .semanticSearch)
                            .accessibilityHidden(selection != .semanticSearch)
                        }

                        if visitedSections.contains(.knowledgeBase) {
                            KnowledgeBaseView(
                                searchQuery: $knowledgeBaseSearchQuery,
                                searchRequestID: $knowledgeBaseSearchRequestID,
                                cardToOpen: $cardToOpen
                            )
                                .opacity(selection == .knowledgeBase ? 1 : 0)
                                .allowsHitTesting(selection == .knowledgeBase)
                                .accessibilityHidden(selection != .knowledgeBase)
                        }

                        if visitedSections.contains(.product) {
                            ProductView(
                                compactLayout: isCompactLayout,
                                isVisible: selection == .product,
                                toggleCompactLayout: { isCompactLayout.toggle() },
                                sourceContentCards: savedContentCards.map(\.card),
                                sourceContentCardsErrors: sourceContentCardsErrors,
                                consumeContentCard: removeSavedContentCard,
                                returnContentCard: saveContentCard,
                                openResearchNote: navigateToResearchNote
                            )
                                .opacity(selection == .product ? 1 : 0)
                                .allowsHitTesting(selection == .product)
                                .accessibilityHidden(selection != .product)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(minWidth: 500, maxWidth: .infinity, maxHeight: .infinity)
                .allowsHitTesting(imagePageID == nil)
                .accessibilityHidden(imagePageID != nil)
                .overlay {
                    if let imagePageID {
                        ImageViewerWindow(
                            request: .constant(
                                ImageViewerRequest(
                                    pageID: imagePageID,
                                    researchID: workspace.id,
                                    opensResearchNote: imagePageOpensResearchNote
                                )
                            ),
                            showsWindowTitle: false
                        )
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(Color(nsColor: .windowBackgroundColor))
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.bottom, imagePageID == nil ? 6 : 0)

            if imagePageID == nil {
                Divider()
                summaryStatusFooter
            }
        }
        .environment(\.saveContentCard, saveContentCard)
        .environment(\.updateOpenContentCard) { section, card in
            guard selection == section else { return }
            openContentCard = card
        }
        .environment(\.navigateToContentCard, navigateToContentCard)
        .environment(\.navigateToBrowsePage, navigateToBrowsePage)
        .environment(\.navigateToImagePage, navigateToImagePage)
        .onReceive(NotificationCenter.default.publisher(for: .toggleViewsSidebar)) { _ in
            isSidebarVisible.toggle()
        }
        .onChange(of: selection) { selectedSection in
            let wasShowingImageView = imagePageID != nil
            if wasShowingImageView {
                imagePageID = nil
            }
            if let selectedSection {
                visitedSections.insert(selectedSection)
                if let openContentCard, selectedSection != section(for: openContentCard) {
                    self.openContentCard = nil
                }
            }
            saveWorkspaceState()
            if !wasShowingImageView {
                recordCurrentNavigation()
            }
        }
        .onChange(of: imagePageID) { pageID in
            if pageID == nil {
                imagePageOpensResearchNote = false
            }
            recordCurrentNavigation()
        }
        .onChange(of: openContentCard) { card in
            saveOpenContentCard(card)
            recordCurrentNavigation()
        }
        .onChange(of: browseSearchRequestID) { _ in
            recordCurrentNavigation()
        }
        .onChange(of: searchRequestID) { _ in
            recordCurrentNavigation()
        }
        .onChange(of: semanticSearchRequestID) { _ in
            recordCurrentNavigation()
        }
        .onChange(of: knowledgeBaseSearchRequestID) { _ in
            recordCurrentNavigation()
        }
        .onChange(of: searchTermMode) { _ in
            saveWorkspaceState()
            recordCurrentNavigation()
        }
        .onChange(of: planningFolders) { _ in
            saveWorkspaceState()
        }
        .onChange(of: browseSearchQuery) { _ in
            saveWorkspaceState()
        }
        .onChange(of: searchQuery) { _ in
            saveWorkspaceState()
        }
        .onChange(of: semanticSearchQuery) { _ in
            saveWorkspaceState()
        }
        .onChange(of: knowledgeBaseSearchQuery) { _ in
            saveWorkspaceState()
        }
        .onChange(of: navigationHistory.request?.id) { _ in
            guard let request = navigationHistory.request else { return }
            applyNavigation(request.destination)
        }
        )
    }

    private func installLanguageModelObservers<Content: View>(_ content: Content) -> some View {
        content
        .onReceive(NotificationCenter.default.publisher(for: .photoLibraryIndexDidChange)) { _ in
            photoLibraryIndexDidChange()
        }
        .onReceive(NotificationCenter.default.publisher(for: .photoSummaryConfigurationDidChange)) { _ in
            languageModelConfigurationDidChange()
        }
        .onReceive(NotificationCenter.default.publisher(for: .languageModelProviderDidChange)) { _ in
            languageModelProviderDidChange()
        }
        .onReceive(NotificationCenter.default.publisher(for: .coreAIModelConfigurationDidChange)) { _ in
            coreAIModelConfigurationDidChange()
        }
        .onReceive(NotificationCenter.default.publisher(for: .showLanguageModelSettings)) { _ in
            showLanguageModelSettings()
        }
        .onChange(of: ollamaSummarizationModel) { _ in
            languageModelConfigurationDidChange()
        }
        .task { await initializeWorkspaceOnAppear() }
        .task(id: workspace.id) {
            await researchNotesCatalog.load(workspaceID: workspace.id)
        }
    }

    private func initializeWorkspaceOnAppear() async {
        restoreSavedContentCards()
        restoreOrphanCards()
        restoreOpenContentCard()
        didInitializeNavigationHistory = true
        recordCurrentNavigation()
        await checkLanguageModelAtLaunch()
    }

    private func recordCurrentNavigation() {
        guard didInitializeNavigationHistory else { return }
        let currentSection = selection ?? .overview
        let card = openContentCard.flatMap { section(for: $0) == currentSection ? $0 : nil }
        navigationHistory.record(
            AppNavigationHistory.Destination(
                section: currentSection,
                imagePageID: imagePageID,
                contentCard: card,
                browseSearchQuery: card?.origin == .browse ? "" : browseSearchQuery,
                searchQuery: card?.routeSearchTerm ?? searchQuery,
                semanticSearchQuery: card?.origin == .semanticSearch
                    ? (card?.routeQuestion ?? semanticSearchQuery)
                    : semanticSearchQuery,
                knowledgeBaseSearchQuery: knowledgeBaseSearchQuery,
                searchTermMode: searchTermMode
            )
        )
    }

    private func applyNavigation(_ destination: AppNavigationHistory.Destination) {
        selection = destination.section
        imagePageOpensResearchNote = false
        imagePageID = destination.imagePageID
        browseSearchQuery = destination.browseSearchQuery
        searchQuery = destination.searchQuery
        semanticSearchQuery = destination.semanticSearchQuery
        knowledgeBaseSearchQuery = destination.knowledgeBaseSearchQuery
        searchTermMode = destination.searchTermMode
        openContentCard = destination.contentCard
        cardToOpen = destination.contentCard.map(ContentCardRoute.init(card:))

        switch destination.section {
        case .browse:
            browseSearchRequestID += 1
        case .search:
            searchRequestID += 1
        case .knowledgeBase:
            knowledgeBaseSearchRequestID += 1
        case .semanticSearch:
            if destination.contentCard == nil {
                semanticSearchRequestID += 1
            }
        case .overview, .product:
            break
        case .planning:
            break
        }

        DispatchQueue.main.async {
            navigationHistory.finishApplyingNavigation()
        }
    }

    private func restoreSavedContentCards() {
        guard !didRestoreSavedContentCards else { return }
        didRestoreSavedContentCards = true

        do {
            savedContentCards = try savedContentCardStore.load(
                windowID: windowID,
                legacyData: legacySavedContentCardsData
            )
        } catch {
            savedContentCardsStorageError = "Could not load saved Content Cards: \(error.localizedDescription)"
        }
    }

    private func saveSavedContentCards() {
        do {
            try savedContentCardStore.save(savedContentCards, windowID: windowID)
            savedContentCardsStorageError = nil
        } catch {
            savedContentCardsStorageError = "Could not save Content Cards: \(error.localizedDescription)"
        }
    }

    private func restoreOrphanCards() {
        guard shouldRestoreOrphans else { return }
        let orphanStore = OrphanContentCardStore()
        do {
            let orphanedCards = try orphanStore.load()
            guard !orphanedCards.isEmpty else { return }
            var restoredCards = savedContentCards
            for card in orphanedCards where !restoredCards.contains(where: { $0.contentHash == card.contentHash }) {
                restoredCards.append(card)
            }
            try savedContentCardStore.save(restoredCards, windowID: windowID)
            savedContentCards = restoredCards
            orphanStore.clear()
            AppWindowRegistry.shared.finishOrphanRecovery(windowID: windowID)
            orphanStorageError = nil
        } catch {
            orphanStorageError = "Could not restore saved Content Cards: \(error.localizedDescription)"
        }
    }

    private func restoreOpenContentCard() {
        do {
            guard let card = try openContentCardStore.load(windowID: windowID) else { return }
            selection = section(for: card)
            openContentCard = card
            cardToOpen = ContentCardRoute(card: card)
            openContentCardStorageError = nil
        } catch {
            openContentCardStorageError = "Could not restore this window's content card: \(error.localizedDescription)"
        }
    }

    private func saveOpenContentCard(_ card: ContentCard?) {
        do {
            try openContentCardStore.save(card, windowID: windowID)
            openContentCardStorageError = nil
        } catch {
            openContentCardStorageError = "Could not save this window's content card: \(error.localizedDescription)"
        }
    }

    private func section(for card: ContentCard) -> AppSection {
        switch card.origin {
        case .browse: .browse
        case .seek, .ask: .search
        case .semanticSearch: .semanticSearch
        case .knowledgeBase: .knowledgeBase
        case .researchNote: .product
        case .paste: .product
        }
    }

    private func removeSavedContentCard(_ card: ContentCard) {
        let previousCount = savedContentCards.count
        savedContentCards.removeAll { $0.contentHash == card.deduplicationHash }
        guard savedContentCards.count != previousCount else { return }
        saveSavedContentCards()
    }

    private func saveContentCard(_ card: ContentCard) {
        guard !savedContentCards.contains(where: { $0.contentHash == card.deduplicationHash }) else { return }
        savedContentCards.append(ParkedContentCard(card: card))
        saveSavedContentCards()
    }

    private func navigateToContentCard(_ card: ContentCard) {
        openContentCard = card
        cardToOpen = ContentCardRoute(card: card)
        selection = section(for: card)
        if card.origin == .browse {
            browseSearchQuery = ""
        } else if section(for: card) == .search {
            searchQuery = card.routeSearchTerm ?? ""
        } else if section(for: card) == .semanticSearch {
            semanticSearchQuery = card.routeQuestion ?? card.routeSearchTerm ?? ""
        }
    }

    private func navigateToBrowsePage(_ page: OCRSearchDocument) {
        navigateToContentCard(.browse(page))
    }

    private func navigateToImagePage(_ page: OCRSearchDocument) {
        imagePageOpensResearchNote = false
        imagePageID = page.id
    }

    private func navigateToResearchNote(_ note: ResearchNote) {
        imagePageOpensResearchNote = true
        imagePageID = note.photoID
    }

    private var sourceContentCardsErrors: [String] {
        [
            savedContentCardsStorageError,
            orphanStorageError,
            openContentCardStorageError
        ].compactMap { $0 }
    }

    private var summaryStatusFooter: some View {
        HStack(spacing: 8) {
            if summaryQueue.isRunning {
                ProgressView()
                    .controlSize(.small)
            }
            Text(summaryQueue.isRunning ? "Analyzing archive" : "Archive analysis")
            Text("\(summaryQueue.remainingRequests) requests remaining")
                .monospacedDigit()
            Spacer()
            if let problem = summaryQueue.problem {
                Label("Paused", systemImage: "exclamationmark.triangle")
                    .help(problem)
            }
            if let workspaceStorageError {
                Label("Workspace not saved", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
                    .help(workspaceStorageError)
            }
            if let error = researchNotesCatalog.loadError(for: workspace.id) {
                Label("Research notes unavailable", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
                    .help(error)
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(.bar)
    }

    private func saveWorkspaceState() {
        let state = ResearchWorkspaceState(
            selectedSection: selection ?? .overview,
            browseSearchQuery: browseSearchQuery,
            searchQuery: searchQuery,
            semanticSearchQuery: semanticSearchQuery,
            knowledgeBaseSearchQuery: knowledgeBaseSearchQuery,
            searchTermMode: searchTermMode,
            planningFolders: planningFolders
        )
        do {
            try workspaceStore.saveState(state, for: workspace.id)
            workspaceStorageError = nil
        } catch {
            workspaceStorageError = error.localizedDescription
        }
    }

    private func openPlannedFolderInBrowse(_ folder: ResearchPlanFolder) {
        browseSearchQuery = ""
        planningBrowseRoute = PlanningBrowseRoute(requestID: UUID(), folderID: folder.id)
        selection = .browse
    }

    private func openPlannedFolderInSeekAndAsk(_ folder: ResearchPlanFolder) {
        searchQuery = ""
        planningSearchRoute = PlanningSearchRoute(
            requestID: UUID(),
            folderID: folder.id,
            folderName: folder.name
        )
        selection = .search
    }

    private func checkLanguageModelAtLaunch() async {
        guard !didInitializeLanguageModelAtLaunch else { return }
        didInitializeLanguageModelAtLaunch = true

        guard activeLanguageModelProvider == .ollama else {
            refreshSummaryQueueCount()
            if activeLanguageModelProvider == .coreAIQwen3,
               !LanguageModelProvider.coreAIQwen3Available {
                settingsSelectedSection = "languageModels"
                openSettingsWindow()
            }
            return
        }

        do {
            let connection = try await OllamaService.shared.connectOrStart(preferredURL: ollamaURL)
            ollamaURL = connection.baseURL.absoluteString
            guard !connection.models.isEmpty else {
                throw OllamaServiceError.noSummarizationModels
            }
            if !connection.models.contains(where: { $0.name == ollamaSummarizationModel }) {
                ollamaSummarizationModel = OllamaModel.preferredSummarizationModel(in: connection.models)
            }
            ollamaStartupProblem = ""
            if ollamaSummarizationModel.isEmpty {
                resumeSummaryQueue()
                settingsSelectedSection = "languageModels"
                openSettingsWindow()
                return
            }
            resumeSummaryQueue()
        } catch {
            ollamaStartupProblem = error.localizedDescription
            settingsSelectedSection = "languageModels"
            await summaryQueue.refreshRemaining(
                model: activeLanguageModelIdentifier.isEmpty ? nil : activeLanguageModelIdentifier
            )
            openSettingsWindow()
        }
    }

    private var activeLanguageModelIdentifier: String {
        LanguageModelProvider.modelIdentifier(
            useFoundationModels: useFoundationModels,
            useCoreAIQwen3: useCoreAIQwen3,
            ollamaModel: ollamaSummarizationModel
        )
    }

    private var activeLanguageModelProvider: LanguageModelProvider.Selection {
        LanguageModelProvider.selection(
            useFoundationModels: useFoundationModels,
            useCoreAIQwen3: useCoreAIQwen3
        )
    }

    private func refreshSummaryQueueCount() {
        Task {
            await summaryQueue.refreshRemaining(
                model: activeLanguageModelIdentifier.isEmpty ? nil : activeLanguageModelIdentifier
            )
        }
    }

    private func photoLibraryIndexDidChange() {
        if useFoundationModels || useCoreAIQwen3 {
            refreshSummaryQueueCount()
        } else {
            resumeSummaryQueue()
        }
    }

    private func showLanguageModelSettings() {
        settingsSelectedSection = "languageModels"
        openSettingsWindow()
    }

    private func languageModelConfigurationDidChange() {
        if useCoreAIQwen3 {
            let model = activeLanguageModelIdentifier
            Task {
                await summaryQueue.stopAndWait(clearProblem: true)
                await summaryQueue.refreshRemaining(model: model.isEmpty ? nil : model)
            }
        } else if useFoundationModels {
            refreshSummaryQueueCount()
        } else {
            resumeSummaryQueue(forceRestart: true)
        }
    }

    private func languageModelProviderDidChange() {
        Task {
            await summaryQueue.stopAndWait(clearProblem: true)
            await summaryQueue.refreshRemaining(
                model: activeLanguageModelIdentifier.isEmpty ? nil : activeLanguageModelIdentifier
            )
        }
    }

    private func coreAIModelConfigurationDidChange() {
        guard useCoreAIQwen3 else { return }
        let model = activeLanguageModelIdentifier
        Task {
            await summaryQueue.stopAndWait(clearProblem: true)
            await summaryQueue.refreshRemaining(model: model.isEmpty ? nil : model)
        }
    }

    private func resumeSummaryQueue(forceRestart: Bool = false) {
        summaryQueue.resume(
            baseURL: ollamaURL,
            model: ollamaSummarizationModel,
            useFoundationModels: useFoundationModels,
            useCoreAIQwen3: useCoreAIQwen3,
            contextTokenLimit: ollamaContextTokenLimit,
            outputTokenLimit: ollamaOutputTokenLimit,
            forceRestart: forceRestart
        )
    }

    private func performBrowseSearch() {
        browseSearchRequestID += 1
    }

    private func performSearch() {
        searchRequestID += 1
    }

    private func performKnowledgeBaseSearch() {
        knowledgeBaseSearchRequestID += 1
    }

    private func performSemanticSearch() {
        semanticSearchRequestID += 1
    }

    private func selectRecentSemanticQuestion(_ question: String) {
        semanticSearchQuery = question
        performSemanticSearch()
    }

    private func openSettingsWindow() {
        if !NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil) {
            NSApp.sendAction(Selector(("showPreferencesWindow:")), to: nil, from: nil)
        }
    }

    private var orderedSections: [AppSection] {
        isAlphabetical
            ? AppSection.allCases.sorted { $0.title < $1.title }
            : AppSection.allCases
    }
}

private struct SearchBar: View {
    @Binding var query: String
    let onSubmit: () -> Void
    var placeholder = "Search items"
    var searchHelp = "Search matching items"
    var isProminent = false
    var recentQueries: [String] = []
    var onSelectRecent: ((String) -> Void)?

    var body: some View {
        HStack(spacing: 6) {
            queryField
                .accessibilityLabel(placeholder)
                .onSubmit(onSubmit)
            if let onSelectRecent {
                Menu {
                    if recentQueries.isEmpty {
                        Text("No recent questions")
                    } else {
                        ForEach(recentQueries, id: \.self) { question in
                            Button {
                                onSelectRecent(question)
                            } label: {
                                Text(question)
                                    .lineLimit(2)
                            }
                        }
                    }
                } label: {
                    Image(systemName: "clock.arrow.circlepath")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Recent questions")
                .accessibilityLabel("Recent questions")
            }
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.plain)
                .help("Clear search")
                .accessibilityLabel("Clear search")
            }
            Button(action: onSubmit) {
                Image(systemName: "magnifyingglass")
            }
            .buttonStyle(.plain)
            .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .help(searchHelp)
            .accessibilityLabel(searchHelp)
        }
        .padding(isProminent ? 8 : 0)
        .frame(maxWidth: isProminent ? .infinity : nil)
        .background {
            if isProminent {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.accentColor.opacity(0.08))
            }
        }
        .overlay {
            if isProminent {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Color.accentColor.opacity(0.3))
            }
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var queryField: some View {
        if isProminent {
            TextField(placeholder, text: $query)
                .textFieldStyle(.plain)
                .font(.title3)
                .frame(maxWidth: .infinity, minHeight: 34)
        } else {
            TextField(placeholder, text: $query)
                .textFieldStyle(.roundedBorder)
                .frame(width: 250)
        }
    }
}

private struct SearchTermPicker: View {
    @Binding var selection: SearchTermMode

    var body: some View {
        ZStack {
            Text(widestTitle)
                .hidden()
                .allowsHitTesting(false)
            Picker("Search terms", selection: $selection) {
                ForEach(SearchTermMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.menu)
        }
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityLabel("Search terms")
    }

    private var widestTitle: String {
        SearchTermMode.allCases.map(\.title).max { $0.count < $1.count } ?? ""
    }
}
