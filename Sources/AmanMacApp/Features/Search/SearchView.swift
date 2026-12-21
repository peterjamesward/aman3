import SwiftUI
import AppKit

private struct SearchResultAlbum: Identifiable {
    let id: String
    let name: String
    let matchingPageCount: Int
    let hierarchy: [String]
}

struct SearchView: View {
    @Binding var searchQuery: String
    @Binding var searchRequestID: Int
    @Binding var searchTermMode: SearchTermMode
    @Binding var cardToOpen: ContentCardRoute?
    @Binding var folderToSearch: PlanningSearchRoute?
    @Binding var planningFolders: [ResearchPlanFolder]
    @StateObject private var model = LibrarySearchModel()
    @StateObject private var libraryModel = LibraryBrowserModel()
    @Environment(\.updateOpenContentCard) private var updateOpenContentCard
    @StateObject private var draftingStyleStore = DraftingStyleStore()
    @State private var question = ""
    @State private var albumPrefixFilter = ""
    @AppStorage("searchShowsAlbumList") private var showsAlbumList = true
    @State private var lastOpenedCardRouteID: UUID?
    @State private var lastOpenedPlanningFolderRouteID: UUID?
    @State private var activePlanningFolder: PlanningSearchRoute?
    @State private var pendingCardResultID: String?
    @State private var restoredSeekCard: ContentCard?
    @State private var restoredAskCard: ContentCard?
    @State private var restoredAskCitations: [OllamaQuestionAnswer.CitedPage] = []
    @State private var restoredAskCitationError: String?
    @State private var isLoadingRestoredAskCitations = false
    @State private var restoredAskCitationRequestVersion = 0
    @AppStorage("seekAskPagesPhotoPicker") private var showsPhotoPicker = false
    @AppStorage("seekAskPagesPhotoPickerDetail") private var photoPickerDetail: PagePickerDetailLevel = .some
    @AppStorage("searchDraftingStyleID") private var selectedDraftingStyleID = ""
    @AppStorage(LanguageModelProvider.foundationModelsPreferenceKey)
    private var useFoundationModels = false
    @AppStorage(LanguageModelProvider.coreAIQwen3PreferenceKey)
    private var useCoreAIQwen3 = false
    @AppStorage("ollamaURL") private var ollamaURL = ""
    @AppStorage("ollamaSummarizationModel")
    private var selectedModel = OllamaModel.preferredSummarizationModelName
    @AppStorage("ollamaContextTokenLimit") private var contextTokenLimit = OllamaTokenLimit.defaultContext
    @AppStorage("ollamaOutputTokenLimit") private var outputTokenLimit = OllamaTokenLimit.defaultOutput
    @Environment(\.navigateToBrowsePage) private var navigateToBrowsePage

    var body: some View {
        Group {
            if let errorMessage = model.errorMessage,
               visibleRestoredAskCard == nil,
               visibleRestoredSeekCard == nil {
                emptyMessage("Search failed", detail: errorMessage)
            } else if hasSearchQuery,
                      model.results.isEmpty && !model.isSearching
                        && visibleRestoredAskCard == nil && visibleRestoredSeekCard == nil {
                emptyMessage("No matches", detail: "Try different keywords or a shorter query.")
            } else {
                GeometryReader { geometry in
                    HSplitView {
                        if showsAlbumList {
                            albumList
                        }

                        if shouldShowPages {
                            VStack(spacing: 0) {
                                HStack {
                                    if !showsAlbumList {
                                        Button {
                                            showsAlbumList = true
                                        } label: {
                                            Image(systemName: "sidebar.left")
                                        }
                                        .buttonStyle(.borderless)
                                        .help("Show Folders")
                                        .accessibilityLabel("Show Folders")
                                    }
                                    Text("Items")
                                        .font(.headline)
                                    Spacer()
                                    PagePickerViewToggle(
                                        showsPhotoPicker: $showsPhotoPicker,
                                        detailLevel: $photoPickerDetail
                                    )
                                    if model.isSearching {
                                        ProgressView()
                                            .controlSize(.small)
                                    }
                                    Text("\(filteredResults.count)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 12)

                                Divider()

                                if filteredResults.isEmpty {
                                    emptyMessage(
                                        "No items in matching folders",
                                        detail: "Try a different folder prefix."
                                    )
                                } else if showsPhotoPicker {
                                    PagePickerGrid(
                                        pages: filteredResults.map(\.document),
                                        selectedPageID: model.selectedResultID,
                                        detailLevel: photoPickerDetail,
                                        citedPageIDs: Set(model.citedPages.map(\.id)),
                                        onOpenCitedPage: navigateToBrowsePage
                                    ) { page in
                                        model.selectedResultID = page.id
                                    }
                                } else {
                                    List(filteredResults, selection: $model.selectedResultID) { result in
                                        PhotoListRow(
                                            page: result.document,
                                            isCited: model.citedPages.contains(where: { $0.id == result.id }),
                                            previewSearchQuery: searchQuery
                                        )
                                            .appListRow(isSelected: model.selectedResultID == result.id)
                                            .tag(result.id as String?)
                                    }
                                    .appListSurface()
                                }
                            }
                            .frame(
                                minWidth: 180,
                                idealWidth: geometry.size.width / 3,
                                maxWidth: .infinity,
                                maxHeight: .infinity
                            )
                        }

                        askPanel
                            .frame(minWidth: 310, maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
        }
        .task {
            await libraryModel.loadHierarchy()
            openRequestedFolder()
        }
        .onChange(of: filteredResults.map(\.id)) { resultIDs in
            if let pendingCardResultID,
               resultIDs.contains(pendingCardResultID) {
                model.selectedResultID = pendingCardResultID
                self.pendingCardResultID = nil
            } else if !resultIDs.contains(model.selectedResultID ?? "") {
                model.selectedResultID = resultIDs.first
            }
        }
        .onChange(of: searchQuery) { query in
            if activePlanningFolder != nil {
                guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return
                }
                activePlanningFolder = nil
            }
            if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                model.search("", matching: searchTermMode)
            }
            persistCurrentOpenCard()
        }
        .onChange(of: searchRequestID) { _ in
            activePlanningFolder = nil
            model.search(searchQuery, matching: searchTermMode)
        }
        .onChange(of: searchTermMode) { termMode in
            if let activePlanningFolder {
                model.search(
                    "",
                    matching: termMode,
                    inCollectionIdentifier: activePlanningFolder.folderID
                )
            } else {
                model.search(searchQuery, matching: termMode)
            }
        }
        .onAppear {
            if !restoreCardRoute() {
                if !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    model.search(searchQuery, matching: searchTermMode)
                }
                persistCurrentOpenCard()
            }
        }
        .task(id: restoredAskCitationRequestID) {
            await loadRestoredAskCitations(for: visibleRestoredAskCard)
        }
        .onChange(of: cardToOpen?.id) { _ in _ = restoreCardRoute() }
        .onChange(of: folderToSearch?.requestID) { _ in openRequestedFolder() }
        .onChange(of: question) { _ in persistCurrentOpenCard() }
        .onChange(of: model.answerTitle) { _ in persistCurrentOpenCard() }
        .onChange(of: model.answer) { _ in persistCurrentOpenCard() }
        .onChange(of: model.citedPages.map(\.page.id)) { _ in persistCurrentOpenCard() }
        .onReceive(NotificationCenter.default.publisher(for: .photoLibraryIndexDidChange)) { _ in
            refreshFolderOrSearch()
            Task { await libraryModel.loadHierarchy() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .photoSummaryDidChange)) { _ in
            refreshFolderOrSearch()
            Task { await libraryModel.loadHierarchy() }
        }
    }

    private var hasSearchQuery: Bool {
        !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var shouldShowPages: Bool {
        hasSearchQuery
            || !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || activePlanningFolder != nil
            || visibleRestoredAskCard != nil
            || visibleRestoredSeekCard != nil
            || !model.answer.isEmpty
    }

    private var albumList: some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                HStack {
                    Text("Folders")
                        .font(.headline)
                    Spacer(minLength: 0)
                    Text("\(filteredAlbums.count)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    if hasSearchResultFolders {
                        Button(action: addAllSearchFoldersToPlanning) {
                            Image(systemName: "folder.badge.plus")
                        }
                        .buttonStyle(.borderless)
                        .disabled(unplannedSearchAlbums.isEmpty)
                        .help(searchFoldersAddHelp)
                        .accessibilityLabel("Add all matching folders to Planning")
                    }
                    Button {
                        showsAlbumList = false
                    } label: {
                        Image(systemName: "sidebar.left")
                    }
                    .buttonStyle(.borderless)
                    .help("Hide Folders")
                    .accessibilityLabel("Hide Folders")
                }

                FolderListFilterField(text: $albumPrefixFilter)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider()

            if libraryModel.isLoading {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorMessage = libraryModel.errorMessage {
                emptyMessage("Couldn’t load folders", detail: errorMessage)
            } else if filteredAlbums.isEmpty {
                emptyMessage(
                    hasSearchQuery
                        ? "No folders in these results"
                        : albumPrefixFilter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? "No folders available"
                            : "No matching folders",
                    detail: "Try a different folder prefix."
                )
            } else {
                List(filteredAlbums) { album in
                    FolderListEntry(
                        name: album.name,
                        count: album.matchingPageCount,
                        isPlanned: planningFolders.contains { $0.id == album.id },
                        isSelected: false
                    ) {
                        addToPlanning(album)
                    }
                }
                .appListSurface()
            }
        }
        .frame(minWidth: 180, idealWidth: 240, maxWidth: .infinity, maxHeight: .infinity)
    }

    private var filteredAlbums: [SearchResultAlbum] {
        if let activePlanningFolder {
            return libraryAlbums.filter { $0.id == activePlanningFolder.folderID }
        }
        guard hasSearchQuery else {
            return libraryAlbums.filter {
                BrowseNode.matchesAlbumPrefix($0.name, prefix: albumPrefixFilter)
            }
        }

        var albumsByID: [String: SearchResultAlbum] = [:]
        for result in filteredResults {
            guard let albumID = result.document.hierarchyIdentifiers.last,
                  let albumName = result.document.hierarchy.last else { continue }
            let pageCount = (albumsByID[albumID]?.matchingPageCount ?? 0) + 1
            albumsByID[albumID] = SearchResultAlbum(
                id: albumID,
                name: albumName,
                matchingPageCount: pageCount,
                hierarchy: result.document.hierarchy
            )
        }
        return albumsByID.values.sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    private var libraryAlbums: [SearchResultAlbum] {
        func albums(in nodes: [BrowseNode]) -> [SearchResultAlbum] {
            nodes.flatMap { node in
                let album = node.kind == .album
                    ? [SearchResultAlbum(
                        id: node.id,
                        name: node.name,
                        matchingPageCount: node.photoCount,
                        hierarchy: node.hierarchy
                    )]
                    : []
                return album + albums(in: node.children ?? [])
            }
        }

        return albums(in: libraryModel.hierarchy).sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    private var filteredResults: [OCRSearchResult] {
        if activePlanningFolder != nil {
            return model.results
        }
        return LibrarySearchModel.filterResults(model.results, byAlbumPrefix: albumPrefixFilter)
    }

    private var hasSearchResultFolders: Bool {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return activePlanningFolder == nil
            && !query.isEmpty
            && model.activeQuery == query
            && !model.isSearching
            && !filteredAlbums.isEmpty
    }

    private var unplannedSearchAlbums: [SearchResultAlbum] {
        filteredAlbums.filter { album in
            !planningFolders.contains { $0.id == album.id }
        }
    }

    private var searchFoldersAddHelp: String {
        unplannedSearchAlbums.isEmpty
            ? "All matching folders are already in Planning"
            : "Add all \(unplannedSearchAlbums.count) matching folders to Planning"
    }

    private func addToPlanning(_ album: SearchResultAlbum) {
        guard !planningFolders.contains(where: { $0.id == album.id }) else { return }
        planningFolders.append(
            ResearchPlanFolder(id: album.id, name: album.name, path: album.hierarchy)
        )
    }

    private func addAllSearchFoldersToPlanning() {
        planningFolders.append(contentsOf: unplannedSearchAlbums.map {
            ResearchPlanFolder(id: $0.id, name: $0.name, path: $0.hierarchy)
        })
    }

    private func openRequestedFolder() {
        guard let route = folderToSearch,
              route.requestID != lastOpenedPlanningFolderRouteID else { return }
        lastOpenedPlanningFolderRouteID = route.requestID
        activePlanningFolder = route
        albumPrefixFilter = ""
        question = ""
        restoredSeekCard = nil
        restoredAskCard = nil
        model.clearAnswer()
        updateOpenContentCard(.search, nil)
        model.search(
            "",
            matching: searchTermMode,
            inCollectionIdentifier: route.folderID
        )
    }

    private func refreshFolderOrSearch() {
        if let activePlanningFolder {
            model.search(
                "",
                matching: searchTermMode,
                inCollectionIdentifier: activePlanningFolder.folderID
            )
        } else {
            model.refresh()
        }
    }

    private func emptyMessage(_ title: String, detail: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "text.magnifyingglass")
                .font(.system(size: 30))
                .foregroundStyle(.secondary)
            Text(title)
                .font(.headline)
            Text(detail)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var askPanel: some View {
        VStack(spacing: 0) {
            HStack {
                if !showsAlbumList && !shouldShowPages {
                    Button {
                        showsAlbumList = true
                    } label: {
                        Image(systemName: "sidebar.left")
                    }
                    .buttonStyle(.borderless)
                    .help("Show Folders")
                    .accessibilityLabel("Show Folders")
                }
                Text("Questions")
                    .font(.headline)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider()

            VStack(alignment: .leading, spacing: 12) {
                TextEditor(text: $question)
                    .font(.system(size: NSFont.systemFontSize + 2))
                    .frame(minHeight: 100, maxHeight: 200)
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .background(.background, in: RoundedRectangle(cornerRadius: 6))
                    .overlay {
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(Color.secondary.opacity(0.35))
                    }
                    .overlay(alignment: .topLeading) {
                        if question.isEmpty {
                            Text("Ask a question about these items")
                                .font(.system(size: NSFont.systemFontSize + 2))
                                .foregroundStyle(.tertiary)
                                .padding(.leading, 11)
                                .padding(.top, 8)
                                .allowsHitTesting(false)
                        }
                    }
                    .accessibilityLabel("Question")
                    .disabled(model.isAsking)

                HStack(spacing: 12) {
                    Picker("Drafting style", selection: draftingStyleSelection) {
                        ForEach(draftingStyleStore.styles) { style in
                            Text(style.name.isEmpty ? "Untitled style" : style.name)
                                .tag(style.id.uuidString)
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(maxWidth: 220, alignment: .leading)
                    .accessibilityLabel("Drafting style")
                    .help("Choose the drafting style for the answer")

                    Spacer(minLength: 0)

                    Button {
                        askQuestion()
                    } label: {
                        HStack(spacing: 8) {
                            if model.isAsking {
                                ProgressView()
                                    .controlSize(.small)
                            }
                            Text("Ask")
                        }
                    }
                    .buttonStyle(.bordered)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(
                        model.isAsking
                            || filteredResults.isEmpty
                            || question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    )
                }

                VStack(spacing: 0) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            if let errorMessage = model.askErrorMessage {
                                Text(errorMessage)
                                    .foregroundStyle(.red)
                            } else if let restoredSeekCard = visibleRestoredSeekCard {
                                ContentCardView(card: restoredSeekCard) {
                                    MarkdownAnswerView(markdown: restoredSeekCard.content)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .textSelection(.enabled)
                                        .padding(14)
                                        .markdownOutputSurface()
                                }
                            } else if let restoredAskCard = visibleRestoredAskCard {
                                ContentCardView(
                                    card: restoredAskCard,
                                    showsCitationSummary: false
                                ) {
                                    MarkdownAnswerView(markdown: restoredAskCard.content)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .textSelection(.enabled)
                                        .padding(14)
                                        .markdownOutputSurface()
                                }
                            } else if model.answer.isEmpty {
                                Text("Your answer will appear here.")
                                    .foregroundStyle(.secondary)
                            } else {
                                ContentCardView(
                                    card: .ask(
                                        answer: model.answer,
                                        title: model.answerTitle,
                                        searchTerm: model.activeQuery,
                                        question: question,
                                        citedPages: model.citedPages.map(\.page)
                                    ),
                                    showsCitationSummary: false
                                ) {
                                    MarkdownAnswerView(markdown: model.answer)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .textSelection(.enabled)
                                        .padding(14)
                                        .markdownOutputSurface()
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(12)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.background, in: RoundedRectangle(cornerRadius: 8))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(Color.secondary.opacity(0.25))
                    }

                    if let restoredAskCard = visibleRestoredAskCard,
                       !restoredAskCard.citations.isEmpty {
                        Divider()
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Sources")
                                .font(.headline)
                            if isLoadingRestoredAskCitations {
                                ProgressView("Loading cited sources…")
                            } else if let restoredAskCitationError {
                                Text(restoredAskCitationError)
                                    .font(.callout)
                                    .foregroundStyle(.red)
                                    .textSelection(.enabled)
                            } else {
                                CitationCarousel(
                                    citations: restoredAskCitations,
                                    selectedCitationID: model.selectedResultID,
                                    onSelect: { model.selectedResultID = $0 }
                                )
                            }
                        }
                        .padding(.top, 10)
                    } else if !model.answer.isEmpty && !model.citedPages.isEmpty {
                        Divider()
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Sources")
                                .font(.headline)
                            CitationCarousel(
                                citations: model.citedPages,
                                selectedCitationID: model.selectedResultID,
                                onSelect: { model.selectedResultID = $0 }
                            )
                        }
                        .padding(.top, 10)
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 310, idealWidth: 500, maxWidth: .infinity, maxHeight: .infinity)
    }

    private var draftingStyleSelection: Binding<String> {
        Binding(
            get: {
                if draftingStyleStore.styles.contains(where: { $0.id.uuidString == selectedDraftingStyleID }) {
                    return selectedDraftingStyleID
                }
                return defaultDraftingStyle?.id.uuidString ?? ""
            },
            set: { selectedDraftingStyleID = $0 }
        )
    }

    private var defaultDraftingStyle: DraftingStyle? {
        draftingStyleStore.styles.first(where: { $0.name == "Default" })
            ?? draftingStyleStore.styles.first
    }

    private var visibleRestoredAskCard: ContentCard? {
        guard let restoredAskCard,
              restoredAskCard.routeSearchTerm == searchQuery,
              restoredAskCard.routeQuestion == question else { return nil }
        return restoredAskCard
    }

    private var restoredAskCitationRequestID: String {
        "\(restoredAskCitationRequestVersion)|\(visibleRestoredAskCard?.id ?? "")"
    }

    private var visibleRestoredSeekCard: ContentCard? {
        guard let restoredSeekCard, restoredSeekCard.routeSearchTerm == searchQuery else { return nil }
        return restoredSeekCard
    }

    private var selectedDraftingStyle: DraftingStyle? {
        draftingStyleStore.styles.first(where: { $0.id.uuidString == selectedDraftingStyleID })
            ?? defaultDraftingStyle
    }

    private func askQuestion() {
        restoredSeekCard = nil
        restoredAskCard = nil
        restoredAskCitations = []
        restoredAskCitationError = nil
        restoredAskCitationRequestVersion += 1
        updateOpenContentCard(.search, nil)
        model.ask(
            question,
            using: filteredResults.map(\.document),
            draftingInstructions: selectedDraftingStyle?.instructions ?? "",
            useFoundationModels: useFoundationModels,
            useCoreAIQwen3: useCoreAIQwen3,
            baseURL: ollamaURL,
            model: selectedModel,
            contextTokenLimit: contextTokenLimit,
            outputTokenLimit: outputTokenLimit
        )
    }

    @discardableResult
    private func restoreCardRoute() -> Bool {
        guard let route = cardToOpen,
              route.id != lastOpenedCardRouteID,
              route.card.origin == .seek || route.card.origin == .ask else { return false }
        lastOpenedCardRouteID = route.id
        let card = route.card
        pendingCardResultID = card.citations.first?.id
        searchQuery = card.routeSearchTerm ?? ""
        if card.origin == .ask {
            question = card.routeQuestion ?? ""
            restoredSeekCard = nil
            restoredAskCard = card
            restoredAskCitations = []
            restoredAskCitationError = nil
        } else {
            question = ""
            restoredSeekCard = card
            restoredAskCard = nil
            restoredAskCitations = []
            restoredAskCitationError = nil
        }
        restoredAskCitationRequestVersion += 1
        updateOpenContentCard(.search, card)
        searchRequestID += 1
        return true
    }

    private func loadRestoredAskCitations(for card: ContentCard?) async {
        guard let card, !card.citations.isEmpty else {
            restoredAskCitations = []
            restoredAskCitationError = nil
            isLoadingRestoredAskCitations = false
            return
        }

        isLoadingRestoredAskCitations = true
        restoredAskCitationError = nil
        defer {
            if !Task.isCancelled {
                isLoadingRestoredAskCitations = false
            }
        }

        do {
            let citations = try await Task.detached(priority: .userInitiated) {
                try SemanticSearchService.citedPages(for: card)
            }.value
            guard !Task.isCancelled else { return }
            restoredAskCitations = citations
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            restoredAskCitationError = error.localizedDescription
        }
    }

    private func persistCurrentOpenCard() {
        if let card = visibleRestoredAskCard ?? visibleRestoredSeekCard {
            updateOpenContentCard(.search, card)
        } else if !model.answer.isEmpty {
            updateOpenContentCard(
                .search,
                .ask(
                    answer: model.answer,
                    title: model.answerTitle,
                    searchTerm: model.activeQuery,
                    question: question,
                    citedPages: model.citedPages.map(\.page)
                )
            )
        } else {
            updateOpenContentCard(.search, nil)
        }
    }
}
