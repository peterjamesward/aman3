import AppKit
import SwiftUI
import UniformTypeIdentifiers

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
    @State private var didInitializeNavigationHistory = false
    @State private var isSidebarVisible = true
    @State private var parkedCards: [ParkedContentCard] = []
    @State private var openContentCard: ContentCard?
    @State private var didRestoreParkedCards = false
    @State private var cardParkStorageError: String?
    @State private var orphanStorageError: String?
    @State private var openContentCardStorageError: String?
    @State private var workspaceStorageError: String?
    @State private var isCardParkTargeted = false
    @State private var cardToOpen: ContentCardRoute?
    @SceneStorage("parkedContentCards") private var legacyParkedCardsData = Data()
    private let cardParkStore = ContentCardParkStore()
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
    @State private var searchTermMode: SearchTermMode
    @State private var didCheckOllamaAtLaunch = false
    @StateObject private var summaryQueue = SummaryQueueModel()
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
        _searchTermMode = State(initialValue: workspace.state.searchTermMode)
        _recentSemanticQuestions = StateObject(
            wrappedValue: RecentSemanticQuestions(windowID: windowID)
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            HSplitView {
                if isSidebarVisible {
                    VSplitView {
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
                        .frame(minHeight: 200, maxHeight: .infinity)
                        .background(Color(nsColor: .windowBackgroundColor))

                        VStack(spacing: 0) {
                            HStack {
                                Image(systemName: "parkingsign.circle.fill")
                                    .foregroundStyle(.secondary)
                                Text("Card Park")
                                    .font(.headline)
                                Spacer()
                                Text(parkedCards.count.formatted())
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)

                            Divider()

                            ScrollView {
                                if let cardParkStorageError {
                                    Label(cardParkStorageError, systemImage: "exclamationmark.triangle")
                                        .font(.caption)
                                        .foregroundStyle(.red)
                                        .padding(10)
                                }
                                if let openContentCardStorageError {
                                    Label(openContentCardStorageError, systemImage: "exclamationmark.triangle")
                                        .font(.caption)
                                        .foregroundStyle(.red)
                                        .padding(10)
                                }
                                if let orphanStorageError {
                                    Label(orphanStorageError, systemImage: "exclamationmark.triangle")
                                        .font(.caption)
                                        .foregroundStyle(.red)
                                        .padding(10)
                                }
                                if parkedCards.isEmpty {
                                    VStack(spacing: 8) {
                                        Image(systemName: "rectangle.stack.badge.plus")
                                            .font(.title2)
                                            .foregroundStyle(.secondary)
                                        Text("Drop content cards here")
                                            .font(.callout)
                                            .foregroundStyle(.secondary)
                                            .multilineTextAlignment(.center)
                                    }
                                    .frame(maxWidth: .infinity, minHeight: 120)
                                    .padding(12)
                                } else {
                                    LazyVStack(alignment: .leading, spacing: 8) {
                                        ForEach(parkedCards) { parkedCard in
                                            CardParkRow(card: parkedCard.card) {
                                                parkedCards.removeAll { $0.id == parkedCard.id }
                                                saveParkedCards()
                                            } onOpen: {
                                                openParkedCard(parkedCard.card)
                                            }
                                        }
                                    }
                                    .padding(10)
                                }
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .onDrop(of: [UTType.json], isTargeted: $isCardParkTargeted) { providers in
                                let cardProviders = providers.filter {
                                    $0.hasItemConformingToTypeIdentifier(UTType.json.identifier)
                                }
                                guard !cardProviders.isEmpty else { return false }
                                cardProviders.forEach(loadParkedCard(from:))
                                return true
                            }
                        }
                        .frame(minHeight: 180, maxHeight: .infinity)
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
                                sourceContentCards: parkedCards.map(\.card),
                                consumeContentCard: removeParkedCard,
                                returnContentCard: parkCard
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
                                ImageViewerRequest(pageID: imagePageID, researchID: workspace.id)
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
        .environment(\.parkContentCard, parkCard)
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
        .onChange(of: imagePageID) { _ in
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
        .onReceive(NotificationCenter.default.publisher(for: .photoLibraryIndexDidChange)) { _ in
            resumeSummaryQueue()
        }
        .onReceive(NotificationCenter.default.publisher(for: .photoSummaryConfigurationDidChange)) { _ in
            resumeSummaryQueue(forceRestart: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: .showLanguageModelSettings)) { _ in
            settingsSelectedSection = "languageModels"
            openSettingsWindow()
        }
        .onChange(of: ollamaSummarizationModel) { _ in
            resumeSummaryQueue(forceRestart: true)
        }
        .task {
            restoreParkedCards()
            restoreOrphanCards()
            restoreOpenContentCard()
            didInitializeNavigationHistory = true
            recordCurrentNavigation()
            await checkOllamaAtLaunch()
        }
        .task(id: workspace.id) {
            await researchNotesCatalog.load(workspaceID: workspace.id)
        }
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

    private func restoreParkedCards() {
        guard !didRestoreParkedCards else { return }
        didRestoreParkedCards = true

        do {
            parkedCards = try cardParkStore.load(
                windowID: windowID,
                legacyData: legacyParkedCardsData
            )
        } catch {
            cardParkStorageError = "Could not restore Card Park: \(error.localizedDescription)"
        }
    }

    private func saveParkedCards() {
        do {
            try cardParkStore.save(parkedCards, windowID: windowID)
            cardParkStorageError = nil
        } catch {
            cardParkStorageError = "Could not save Card Park: \(error.localizedDescription)"
        }
    }

    private func restoreOrphanCards() {
        guard shouldRestoreOrphans else { return }
        let orphanStore = OrphanContentCardStore()
        do {
            let orphanedCards = try orphanStore.load()
            guard !orphanedCards.isEmpty else { return }
            var restoredCards = parkedCards
            for card in orphanedCards where !restoredCards.contains(where: { $0.contentHash == card.contentHash }) {
                restoredCards.append(card)
            }
            try cardParkStore.save(restoredCards, windowID: windowID)
            parkedCards = restoredCards
            orphanStore.clear()
            AppWindowRegistry.shared.finishOrphanRecovery(windowID: windowID)
            orphanStorageError = nil
        } catch {
            orphanStorageError = "Could not restore orphaned cards: \(error.localizedDescription)"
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

    private func removeParkedCard(_ card: ContentCard) {
        let previousCount = parkedCards.count
        parkedCards.removeAll { $0.contentHash == card.deduplicationHash }
        guard parkedCards.count != previousCount else { return }
        saveParkedCards()
    }

    private func parkCard(_ card: ContentCard) {
        guard !parkedCards.contains(where: { $0.contentHash == card.deduplicationHash }) else { return }
        parkedCards.append(ParkedContentCard(card: card))
        saveParkedCards()
    }

    private func openParkedCard(_ card: ContentCard) {
        navigateToContentCard(card)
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
        imagePageID = page.id
    }

    private func loadParkedCard(from provider: NSItemProvider) {
        provider.loadDataRepresentation(forTypeIdentifier: UTType.json.identifier) { data, error in
            DispatchQueue.main.async {
                guard let data else {
                    cardParkStorageError = "Could not read dropped card: \(error?.localizedDescription ?? "No card data was provided.")"
                    return
                }

                do {
                    let card = try JSONDecoder().decode(ContentCard.self, from: data)
                    parkCard(card)
                } catch {
                    cardParkStorageError = "Could not read dropped card: \(error.localizedDescription)"
                }
            }
        }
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

    private func checkOllamaAtLaunch() async {
        guard !didCheckOllamaAtLaunch else { return }
        didCheckOllamaAtLaunch = true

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
                model: ollamaSummarizationModel.isEmpty ? nil : ollamaSummarizationModel
            )
            openSettingsWindow()
        }
    }

    private func resumeSummaryQueue(forceRestart: Bool = false) {
        summaryQueue.resume(
            baseURL: ollamaURL,
            model: ollamaSummarizationModel,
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

private struct CardParkRow: View {
    let card: ContentCard
    let onRemove: () -> Void
    let onOpen: () -> Void

    private var contextTitle: String {
        card.context.isEmpty ? card.title : card.context
    }

    private var contentFragment: String {
        let fragment = card.displayContent.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if !fragment.isEmpty {
            return String(fragment.prefix(110))
        }
        if card.pastedImagePNGData != nil {
            return "Pasted image"
        }
        return card.imageName.map { "Image: \($0)" } ?? "No text preview"
    }

    private var originSymbol: String {
        switch card.origin {
        case .browse: "photo"
        case .seek: "magnifyingglass"
        case .ask: "text.bubble"
        case .semanticSearch: "sparkles"
        case .knowledgeBase: "books.vertical"
        case .researchNote: "note.text"
        case .paste: "doc.on.clipboard"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Label(card.origin.title, systemImage: originSymbol)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.accentColor)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Button(action: onRemove) {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Remove from Card Park")
                .accessibilityLabel("Remove \(card.title) from Card Park")
            }

            if card.origin == .knowledgeBase || card.origin == .ask || card.origin == .browse {
                Text(card.title)
                    .font(.subheadline.weight(.bold))
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if !card.context.isEmpty, card.context != card.title {
                    Text(card.context)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(card.origin == .knowledgeBase ? 1 : 2)
                }
            } else {
                Text(contextTitle)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if !card.context.isEmpty, card.context != card.title {
                    Text(card.title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Text(contentFragment)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(9)
        .background(
            Color.accentColor.opacity(0.035),
            in: RoundedRectangle(cornerRadius: DesignTokens.cardCornerRadius)
        )
        .overlay {
            RoundedRectangle(cornerRadius: DesignTokens.cardCornerRadius)
                .strokeBorder(Color.accentColor.opacity(0.18), lineWidth: 1)
        }
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(Color.white)
                .frame(width: 2)
        }
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color.white)
                .frame(height: 2)
        }
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.white)
                .frame(height: 1)
        }
        .contentShape(RoundedRectangle(cornerRadius: DesignTokens.cardCornerRadius))
        .draggable(card)
        .onTapGesture(count: 2, perform: onOpen)
        .help("Double-click to open or drag this card from Card Park")
    }
}
