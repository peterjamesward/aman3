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

    @StateObject private var model = KnowledgeBaseViewModel()
    @State private var selectedEntryID: String?
    @State private var selectedCitationID: String?
    @State private var selectedType = ""
    @State private var pendingSearchResultID: String?
    @State private var pendingCardEntryID: String?
    @State private var restoredFactsCard: ContentCard?
    @State private var lastOpenedCardRouteID: UUID?
    @State private var didSearchAllTypesWithoutMatch = false
    @AppStorage("knowledgeBasePagesPhotoPicker") private var showsPhotoPicker = false
    @AppStorage("knowledgeBasePagesPhotoPickerDetail") private var photoPickerDetail: PagePickerDetailLevel = .some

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
                        Text("Entries will appear here as indexed items are analyzed with Ollama.")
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
                        .frame(minWidth: 500, maxWidth: .infinity, maxHeight: .infinity)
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
            VStack(spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(entry.title)
                        .font(.title2.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(entry.typeDescription)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                Divider()

                HSplitView {
                    VStack(spacing: 0) {
                        paneHeader("Facts")
                        Divider()
                        if let restoredFactsCard, shouldShowRestoredFactsCard(for: entry) {
                            restoredFactsView(restoredFactsCard)
                        } else {
                            KnowledgeFactsPane(entry: entry)
                        }
                    }
                    .frame(minWidth: 240, maxWidth: .infinity, maxHeight: .infinity)

                    sourcePane(for: entry)
                        .frame(minWidth: 240, maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        } else {
            Text("Select an entry to view its facts and sources.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func paneHeader(_ title: String) -> some View {
        HStack {
            Text(title)
                .font(.headline)
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func shouldShowRestoredFactsCard(for entry: KnowledgeBaseEntry) -> Bool {
        guard let restoredFactsCard else { return false }
        return restoredFactsCard.routeSourceIdentifier == entry.id
            || pendingCardEntryID == restoredFactsCard.routeSourceIdentifier
    }

    private func restoredFactsView(_ card: ContentCard) -> some View {
        ContentCardView(
            card: card,
            contentPadding: 8,
            showsCardDetails: false,
            showsCitationSummary: false
        ) {
            ScrollView {
                MarkdownAnswerView(markdown: card.displayContent)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding(14)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .markdownOutputSurface()
        }
        .padding(8)
    }

    private func sourcePane(for entry: KnowledgeBaseEntry) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text("Sources")
                    .font(.headline)
                Spacer()
                PagePickerViewToggle(
                    showsPhotoPicker: $showsPhotoPicker,
                    detailLevel: $photoPickerDetail
                )
                Text(entry.citations.count.formatted())
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            Divider()

            if entry.citations.isEmpty {
                Text("No source items")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if showsPhotoPicker {
                PagePickerGrid(
                    pages: entry.citations,
                    selectedPageID: selectedCitationID,
                    detailLevel: photoPickerDetail
                ) { page in
                    selectedCitationID = page.id
                }
            } else {
                List(entry.citations, selection: $selectedCitationID) { page in
                    PhotoListRow(page: page)
                        .appListRow(isSelected: selectedCitationID == page.id)
                        .tag(page.id as String?)
                }
                .appListSurface()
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
        useFoundationModels: Bool,
        useCoreAIQwen3: Bool,
        baseURL: String,
        model: String,
        contextTokenLimit: Int,
        outputTokenLimit: Int
    ) async {
        generation += 1
        let currentGeneration = generation
        isLoading = true
        errorMessage = nil
        defer {
            if generation == currentGeneration {
                isLoading = false
            }
        }

        guard useFoundationModels || useCoreAIQwen3 || !model.isEmpty else {
            errorMessage = "Choose a model in Settings > Language models to generate facts."
            return
        }

        do {
            let modelIdentifier = LanguageModelProvider.modelIdentifier(
                useFoundationModels: useFoundationModels,
                useCoreAIQwen3: useCoreAIQwen3,
                ollamaModel: model
            )
            let cachedFacts = try await Task.detached(priority: .utility) {
                try OCRIndexStore().cachedKnowledgeFacts(
                    for: entry.id,
                    sourceSignature: sourceSignature,
                    model: modelIdentifier
                )
            }.value
            guard !Task.isCancelled, generation == currentGeneration else { return }
            if let cachedFacts,
               !cachedFacts.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                facts = cachedFacts
                return
            }

            let connection: OllamaConnection?
            if useFoundationModels || useCoreAIQwen3 {
                connection = nil
            } else {
                let ollamaConnection = try await OllamaService.shared.connectOrStart(preferredURL: baseURL)
                guard !Task.isCancelled, generation == currentGeneration else { return }
                guard ollamaConnection.models.contains(where: { $0.name == model }) else {
                    throw OllamaServiceError.invalidResponse("The selected model “\(model)” is not available.")
                }
                connection = ollamaConnection
            }
            let generatedFacts = try await TextGenerationService.generateKnowledgeFacts(
                for: entry,
                useFoundationModels: useFoundationModels,
                useCoreAIQwen3: useCoreAIQwen3,
                model: model,
                baseURL: connection?.baseURL,
                contextTokenLimit: contextTokenLimit,
                outputTokenLimit: outputTokenLimit
            )
            guard !Task.isCancelled, generation == currentGeneration else { return }
            try await Task.detached(priority: .utility) {
                try OCRIndexStore().saveKnowledgeFacts(
                    generatedFacts,
                    for: entry.id,
                    sourceSignature: sourceSignature,
                    model: modelIdentifier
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
    @AppStorage(LanguageModelProvider.foundationModelsPreferenceKey)
    private var useFoundationModels = false
    @AppStorage(LanguageModelProvider.coreAIQwen3PreferenceKey)
    private var useCoreAIQwen3 = false
    @AppStorage(LanguageModelProvider.coreAIQwen3ModelPathKey)
    private var coreAIQwen3ModelPath = ""
    @AppStorage("ollamaURL") private var ollamaURL = ""
    @AppStorage("ollamaSummarizationModel")
    private var selectedModel = OllamaModel.preferredSummarizationModelName
    @AppStorage("ollamaContextTokenLimit") private var contextTokenLimit = OllamaTokenLimit.defaultContext
    @AppStorage("ollamaOutputTokenLimit") private var outputTokenLimit = OllamaTokenLimit.defaultOutput
    @StateObject private var model = KnowledgeFactsViewModel()
    @State private var retryCount = 0

    private var sourceSignature: String {
        KnowledgeFactsSource.signature(for: entry)
    }

    private var activeLanguageModelIdentifier: String {
        LanguageModelProvider.modelIdentifier(
            useFoundationModels: useFoundationModels,
            useCoreAIQwen3: useCoreAIQwen3,
            ollamaModel: selectedModel
        )
    }

    private var requestID: String {
        "\(entry.id)|\(sourceSignature)|\(ollamaURL)|\(coreAIQwen3ModelPath)|\(activeLanguageModelIdentifier)|\(retryCount)"
    }

    var body: some View {
        Group {
            if model.isLoading {
                VStack(alignment: .leading, spacing: 10) {
                    ProgressView()
                    Text("Building facts from \(entry.citations.count.formatted()) cited items…")
                        .foregroundStyle(.secondary)
                    if let facts = model.facts {
                        factsContent(facts)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let facts = model.facts {
                VStack(spacing: 0) {
                    if let errorMessage = model.errorMessage {
                        Label("Could not generate with the selected provider: \(errorMessage)", systemImage: "exclamationmark.triangle")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .padding(12)
                    }
                    factsContent(facts)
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
                useFoundationModels: useFoundationModels,
                useCoreAIQwen3: useCoreAIQwen3,
                baseURL: ollamaURL,
                model: selectedModel,
                contextTokenLimit: contextTokenLimit,
                outputTokenLimit: outputTokenLimit
            )
        }
    }

    @ViewBuilder
    private func factsContent(_ facts: String) -> some View {
        let card = ContentCard.knowledgeBase(entry: entry, facts: facts)
        ContentCardView(
            card: card,
            contentPadding: 8,
            showsCardDetails: false,
            showsCitationSummary: false
        ) {
            ScrollView {
                MarkdownAnswerView(markdown: card.displayContent)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding(14)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .markdownOutputSurface()
        }
    }
}
