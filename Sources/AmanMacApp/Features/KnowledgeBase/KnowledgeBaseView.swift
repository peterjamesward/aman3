import AppKit
import SwiftUI

@MainActor
private final class KnowledgeBaseViewModel: ObservableObject {
    @Published private(set) var entries: [KnowledgeBaseEntry] = []
    @Published private(set) var knownTypes: [String] = []
    @Published private(set) var errorMessage: String?

    func refresh() async {
        do {
            let result = try await Task.detached(priority: .userInitiated) {
                let store = try OCRIndexStore()
                return (
                    entries: try store.knowledgeEntries(),
                    knownTypes: try store.distinctKnowledgeTypes()
                )
            }.value
            entries = result.entries
            knownTypes = result.knownTypes
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct KnowledgeBaseView: View {
    @Binding var searchQuery: String
    @Binding var searchRequestID: Int
    @Binding var cardToOpen: ContentCardRoute?

    private enum DetailTab: String, CaseIterable, Identifiable {
        case citations = "Citations & Image"
        case facts = "Facts"

        var id: String { rawValue }
    }

    @StateObject private var model = KnowledgeBaseViewModel()
    @State private var selectedEntryID: String?
    @State private var selectedCitationID: String?
    @State private var selectedType = ""
    @State private var selectedDetailTab = DetailTab.facts
    @State private var pendingSearchResultID: String?
    @State private var pendingCardEntryID: String?
    @State private var restoredFactsCard: ContentCard?
    @State private var lastOpenedCardRouteID: UUID?
    @State private var didSearchAllTypesWithoutMatch = false

    private var categoryEntries: [KnowledgeBaseEntry] {
        guard !selectedType.isEmpty else { return model.entries }
        return model.entries.filter { $0.observedTypes.contains(selectedType) }
    }

    private var filteredEntries: [KnowledgeBaseEntry] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return categoryEntries }
        return categoryEntries.filter { matches($0, query: query) }
    }

    private var selectedEntry: KnowledgeBaseEntry? {
        filteredEntries.first { $0.id == selectedEntryID }
    }

    private var selectedPage: OCRSearchDocument? {
        selectedEntry?.citations.first { $0.id == selectedCitationID }
    }

    var body: some View {
        Group {
            if let errorMessage = model.errorMessage, restoredFactsCard == nil {
                Label("Could not load the knowledge base: \(errorMessage)", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .padding(24)
            } else if model.entries.isEmpty {
                if let restoredFactsCard {
                    restoredFactsView(restoredFactsCard)
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "books.vertical")
                            .font(.largeTitle)
                            .foregroundStyle(.secondary)
                        Text("No knowledge entries yet")
                            .font(.title3.weight(.semibold))
                        Text("Entries will appear here as indexed pages are analyzed with Ollama.")
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                HSplitView {
                    entryList
                        .frame(minWidth: 200, idealWidth: 250, maxWidth: 340)
                    entryDetail
                        .frame(minWidth: 480, maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .task {
            await refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: .knowledgeBaseDidChange)) { _ in
            Task { await refresh() }
        }
        .onChange(of: selectedType) { _ in
            if let pendingSearchResultID,
               filteredEntries.contains(where: { $0.id == pendingSearchResultID }) {
                selectedEntryID = pendingSearchResultID
                self.pendingSearchResultID = nil
            } else if !filteredEntries.contains(where: { $0.id == selectedEntryID }) {
                selectedEntryID = filteredEntries.first?.id
            }
        }
        .onChange(of: model.entries.map(\.id)) { _ in
            guard let pendingCardEntryID,
                  model.entries.contains(where: { $0.id == pendingCardEntryID }) else { return }
            selectedEntryID = pendingCardEntryID
            selectedDetailTab = .facts
            self.pendingCardEntryID = nil
        }
        .onAppear(perform: restoreCardRoute)
        .onChange(of: cardToOpen?.id) { _ in restoreCardRoute() }
        .onChange(of: searchQuery) { _ in
            didSearchAllTypesWithoutMatch = false
        }
        .onChange(of: searchRequestID) { _ in
            selectSearchResultAcrossTypes()
        }
        .onChange(of: selectedEntryID) { _ in
            selectedCitationID = selectedEntry?.citations.first?.id
        }
    }

    private func restoreCardRoute() {
        guard let route = cardToOpen,
              route.id != lastOpenedCardRouteID,
              route.card.origin == .knowledgeBase,
              let entryID = route.card.routeSourceIdentifier else { return }
        lastOpenedCardRouteID = route.id
        restoredFactsCard = route.card
        pendingCardEntryID = entryID
        selectedType = ""
        searchQuery = ""
        selectedDetailTab = .facts
        if model.entries.contains(where: { $0.id == entryID }) {
            selectedEntryID = entryID
            pendingCardEntryID = nil
        }
    }

    private var entryList: some View {
        VStack(spacing: 0) {
            Picker("Type", selection: $selectedType) {
                Text("Any").tag("")
                ForEach(model.knownTypes, id: \.self) { type in
                    Text(type.capitalized).tag(type)
                }
            }
            .pickerStyle(.menu)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            Divider()

            if filteredEntries.isEmpty {
                Text(emptySearchMessage)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(filteredEntries, selection: $selectedEntryID) { entry in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(entry.title)
                            .font(.body.weight(.medium))
                            .lineLimit(2)
                        HStack {
                            Text(entry.typeDescription)
                            Spacer()
                            Text(entry.citations.count.formatted())
                                .monospacedDigit()
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    .appListRow(isSelected: selectedEntryID == entry.id)
                    .tag(entry.id as String?)
                }
                .appListSurface()
            }
        }
    }

    private var emptySearchMessage: String {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.isEmpty {
            return "No entries match this type."
        }
        if didSearchAllTypesWithoutMatch {
            return "No entries match this search across types."
        }
        return selectedType.isEmpty
            ? "No matching entries."
            : "No matches in this type. Press Return to search all types."
    }

    private func matches(_ entry: KnowledgeBaseEntry, query: String) -> Bool {
        entry.title.localizedCaseInsensitiveContains(query)
            || entry.typeDescription.localizedCaseInsensitiveContains(query)
            || entry.observedTypes.contains { $0.localizedCaseInsensitiveContains(query) }
            || entry.citations.contains { page in
                page.summaryTitle?.localizedCaseInsensitiveContains(query) == true
                    || page.hierarchy.contains { $0.localizedCaseInsensitiveContains(query) }
            }
    }

    private func selectSearchResultAcrossTypes() {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }

        let matchingEntries = model.entries.filter { matches($0, query: query) }
        let result = matchingEntries.first(where: {
            !selectedType.isEmpty && $0.observedTypes.contains(selectedType)
        }) ?? matchingEntries.first
        guard let result else {
            didSearchAllTypesWithoutMatch = true
            return
        }

        didSearchAllTypesWithoutMatch = false
        let resultType = result.observedTypes.first(where: { $0 == selectedType })
            ?? result.observedTypes.first
        if let resultType {
            if resultType == selectedType {
                selectedEntryID = result.id
            } else {
                pendingSearchResultID = result.id
                selectedType = resultType
            }
        } else {
            selectedType = ""
            selectedEntryID = result.id
        }
    }

    private func refresh() async {
        await model.refresh()
        if !filteredEntries.contains(where: { $0.id == selectedEntryID }) {
            selectedEntryID = filteredEntries.first?.id
        }
    }

    @ViewBuilder
    private var entryDetail: some View {
        if let entry = selectedEntry {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.title)
                        .font(.title2.weight(.semibold))
                    Text("\(entry.typeDescription) · \(entry.citations.count.formatted()) page citations")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)

                Picker("Knowledge details", selection: $selectedDetailTab) {
                    ForEach(DetailTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(.horizontal, 18)
                .padding(.bottom, 10)

                switch selectedDetailTab {
                case .citations:
                    citationsAndImage(for: entry)
                case .facts:
                    if let restoredFactsCard, shouldShowRestoredFactsCard(for: entry) {
                        restoredFactsView(restoredFactsCard)
                    } else {
                        KnowledgeFactsPane(entry: entry)
                    }
                }
            }
        } else {
            Text("Select an entry to view its citations.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func shouldShowRestoredFactsCard(for entry: KnowledgeBaseEntry) -> Bool {
        guard let restoredFactsCard else { return false }
        return restoredFactsCard.routeSourceIdentifier == entry.id
            || pendingCardEntryID == restoredFactsCard.routeSourceIdentifier
    }

    private func restoredFactsView(_ card: ContentCard) -> some View {
        ContentCardView(card: card, contentPadding: 8) {
            ScrollView {
                MarkdownAnswerView(markdown: card.displayContent)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding(14)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.regularMaterial)
        }
        .padding(8)
    }

    private func citationsAndImage(for entry: KnowledgeBaseEntry) -> some View {
        VStack(spacing: 0) {
            CitationCarousel(
                citations: entry.citations.map { page in
                    OllamaQuestionAnswer.CitedPage(
                        page: page,
                        title: page.summaryTitle ?? "Page \(page.albumPosition + 1)"
                    )
                },
                selectedCitationID: selectedCitationID,
                onSelect: { selectedCitationID = $0 }
            )

            Divider()
            if let page = selectedPage {
                PageDetailView(page: page, searchQuery: "")
            } else {
                Text("Select a citation to view its scanned image.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

@MainActor
private final class KnowledgeFactsViewModel: ObservableObject {
    @Published private(set) var facts: String?
    @Published private(set) var errorMessage: String?
    @Published private(set) var isLoading = false

    private var generation = 0

    func load(
        entry: KnowledgeBaseEntry,
        sourceSignature: String,
        baseURL: String,
        model: String,
        contextTokenLimit: Int,
        outputTokenLimit: Int
    ) async {
        generation += 1
        let currentGeneration = generation
        isLoading = true
        facts = nil
        errorMessage = nil
        defer {
            if generation == currentGeneration {
                isLoading = false
            }
        }

        guard !model.isEmpty else {
            errorMessage = "Choose a model in Settings > Language models to generate facts."
            return
        }

        do {
            let cachedFacts = try await Task.detached(priority: .utility) {
                try OCRIndexStore().cachedKnowledgeFacts(
                    for: entry.id,
                    sourceSignature: sourceSignature,
                    model: model
                )
            }.value
            guard !Task.isCancelled, generation == currentGeneration else { return }
            if let cachedFacts,
               !cachedFacts.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                facts = cachedFacts
                return
            }

            let connection = try await OllamaService.shared.connectOrStart(preferredURL: baseURL)
            guard !Task.isCancelled, generation == currentGeneration else { return }
            guard connection.models.contains(where: { $0.name == model }) else {
                throw OllamaServiceError.invalidResponse("The selected model “\(model)” is not available.")
            }
            let generatedFacts = try await OllamaService.shared.generateKnowledgeFacts(
                for: entry,
                model: model,
                baseURL: connection.baseURL,
                contextTokenLimit: contextTokenLimit,
                outputTokenLimit: outputTokenLimit
            )
            guard !Task.isCancelled, generation == currentGeneration else { return }
            try await Task.detached(priority: .utility) {
                try OCRIndexStore().saveKnowledgeFacts(
                    generatedFacts,
                    for: entry.id,
                    sourceSignature: sourceSignature,
                    model: model
                )
            }.value
            facts = generatedFacts
        } catch {
            if !Task.isCancelled, generation == currentGeneration {
                errorMessage = error.localizedDescription
            }
        }
    }
}

private struct KnowledgeFactsPane: View {
    let entry: KnowledgeBaseEntry

    @Environment(\.updateOpenContentCard) private var updateOpenContentCard
    @AppStorage("ollamaURL") private var ollamaURL = ""
    @AppStorage("ollamaSummarizationModel")
    private var selectedModel = OllamaModel.preferredSummarizationModelName
    @AppStorage("ollamaContextTokenLimit") private var contextTokenLimit = OllamaTokenLimit.defaultContext
    @AppStorage("ollamaOutputTokenLimit") private var outputTokenLimit = OllamaTokenLimit.defaultOutput
    @StateObject private var model = KnowledgeFactsViewModel()
    @State private var retryCount = 0
    @State private var selectedCitationID: String?

    private var sourceSignature: String {
        KnowledgeFactsSource.signature(for: entry)
    }

    private var requestID: String {
        "\(entry.id)|\(sourceSignature)|\(ollamaURL)|\(selectedModel)|\(retryCount)"
    }

    var body: some View {
        Group {
            if model.isLoading {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("Building facts from \(entry.citations.count.formatted()) cited pages…")
                        .foregroundStyle(.secondary)
                }
            } else if let facts = model.facts {
                let card = ContentCard.knowledgeBase(entry: entry, facts: facts)
                ContentCardView(card: card, contentPadding: 8) {
                    VStack(spacing: 0) {
                        ScrollView {
                            MarkdownAnswerView(markdown: card.displayContent)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                                .padding(14)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.regularMaterial)

                        if !entry.citations.isEmpty {
                            Divider()
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Sources")
                                    .font(.headline)
                                CitationCarousel(
                                    citations: entry.citations.map { page in
                                        OllamaQuestionAnswer.CitedPage(
                                            page: page,
                                            title: page.summaryTitle ?? "Page \(page.albumPosition + 1)"
                                        )
                                    },
                                    selectedCitationID: selectedCitationID,
                                    onSelect: { selectedCitationID = $0 }
                                )
                            }
                            .padding(.top, 10)
                        }
                    }
                }
            } else if let errorMessage = model.errorMessage {
                VStack(spacing: 12) {
                    Label(errorMessage, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    HStack {
                        Button("Retry") {
                            retryCount += 1
                        }
                        Button("Language Model Settings") {
                            NotificationCenter.default.post(name: .showLanguageModelSettings, object: nil)
                        }
                    }
                }
                .padding(24)
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            if let facts = model.facts {
                updateOpenContentCard(.knowledgeBase, .knowledgeBase(entry: entry, facts: facts))
            }
        }
        .onChange(of: model.facts) { facts in
            let card = facts.map { ContentCard.knowledgeBase(entry: entry, facts: $0) }
            updateOpenContentCard(.knowledgeBase, card)
        }
        .task(id: requestID) {
            await model.load(
                entry: entry,
                sourceSignature: sourceSignature,
                baseURL: ollamaURL,
                model: selectedModel,
                contextTokenLimit: contextTokenLimit,
                outputTokenLimit: outputTokenLimit
            )
        }
    }
}
