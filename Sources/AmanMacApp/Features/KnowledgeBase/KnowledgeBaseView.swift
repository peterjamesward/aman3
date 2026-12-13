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
    private enum DetailTab: String, CaseIterable, Identifiable {
        case citations = "Citations & Image"
        case facts = "Facts"

        var id: String { rawValue }
    }

    @StateObject private var model = KnowledgeBaseViewModel()
    @State private var selectedEntryID: String?
    @State private var selectedCitationID: String?
    @State private var selectedType = ""
    @State private var selectedDetailTab = DetailTab.citations

    private var filteredEntries: [KnowledgeBaseEntry] {
        guard !selectedType.isEmpty else { return model.entries }
        return model.entries.filter { $0.observedTypes.contains(selectedType) }
    }

    private var selectedEntry: KnowledgeBaseEntry? {
        filteredEntries.first { $0.id == selectedEntryID }
    }

    private var selectedPage: OCRSearchDocument? {
        selectedEntry?.citations.first { $0.id == selectedCitationID }
    }

    var body: some View {
        Group {
            if let errorMessage = model.errorMessage {
                Label("Could not load the knowledge base: \(errorMessage)", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .padding(24)
            } else if model.entries.isEmpty {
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
            selectedEntryID = filteredEntries.first?.id
        }
        .onChange(of: selectedEntryID) { _ in
            selectedCitationID = selectedEntry?.citations.first?.id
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
                Text("No entries match this type.")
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
                    .padding(.vertical, 3)
                    .tag(entry.id as String?)
                }
                .listStyle(.sidebar)
            }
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
                .padding(.horizontal, 18)
                .padding(.bottom, 10)

                switch selectedDetailTab {
                case .citations:
                    citationsAndImage(for: entry)
                case .facts:
                    KnowledgeFactsPane(entry: entry)
                }
            }
        } else {
            Text("Select an entry to view its citations.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func citationsAndImage(for entry: KnowledgeBaseEntry) -> some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(entry.citations) { page in
                        Button {
                            selectedCitationID = page.id
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(page.summaryTitle ?? "Page \(page.albumPosition + 1)")
                                    .font(.subheadline.weight(.medium))
                                    .lineLimit(1)
                                Text(page.hierarchy.joined(separator: " › "))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                Label(page.imageName, systemImage: "photo")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            .padding(10)
                            .frame(width: 220, alignment: .leading)
                            .background(
                                selectedCitationID == page.id ? Color.accentColor.opacity(0.12) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 8)
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 10)
            }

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

    @AppStorage("ollamaURL") private var ollamaURL = ""
    @AppStorage("ollamaSummarizationModel")
    private var selectedModel = OllamaModel.preferredSummarizationModelName
    @AppStorage("ollamaContextTokenLimit") private var contextTokenLimit = OllamaTokenLimit.defaultContext
    @AppStorage("ollamaOutputTokenLimit") private var outputTokenLimit = OllamaTokenLimit.defaultOutput
    @AppStorage("searchCitationStyle")
    private var selectedCitationStyleRawValue = OllamaQuestionAnswer.CitationStyle.albumTitle.rawValue
    @StateObject private var model = KnowledgeFactsViewModel()
    @State private var retryCount = 0

    private var citationStyle: OllamaQuestionAnswer.CitationStyle {
        OllamaQuestionAnswer.CitationStyle(rawValue: selectedCitationStyleRawValue) ?? .albumTitle
    }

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
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(facts)
                            .foregroundStyle(.primary)
                        if !entry.citations.isEmpty {
                            Divider()
                            Text("Sources")
                                .font(.headline)
                            ForEach(entry.citations) { page in
                                let title = page.summaryTitle ?? "Page \(page.albumPosition + 1)"
                                let citation = OllamaQuestionAnswer.CitedPage(page: page, title: title)
                                Text(citation.formattedCitation(for: citationStyle))
                                    .font(.callout)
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
