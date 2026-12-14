import AppKit
import Photos
import SwiftUI
import UniformTypeIdentifiers

struct AppShellView: View {
    @State private var selection: AppSection? = .overview
    @State private var visitedSections: Set<AppSection> = [.overview]
    @State private var isSidebarVisible = true
    @State private var parkedCards: [ParkedContentCard] = []
    @State private var didRestoreParkedCards = false
    @State private var cardParkStorageError: String?
    @State private var isCardParkTargeted = false
    @State private var selectedParkedCard: ParkedContentCard?
    @SceneStorage("parkedContentCards") private var parkedCardsData = Data()
    @State private var browseSearchQuery = ""
    @State private var browseSearchRequestID = 0
    @State private var searchQuery = ""
    @State private var searchRequestID = 0
    @State private var knowledgeBaseSearchQuery = ""
    @State private var knowledgeBaseSearchRequestID = 0
    @State private var searchTermMode: SearchTermMode = .all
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
                                            .contentShape(Rectangle())
                                            .onTapGesture {
                                                selection = section
                                            }
                                    }
                                }
                            }
                            .listStyle(.sidebar)
                        }
                        .frame(minHeight: 200, maxHeight: .infinity)

                        VStack(spacing: 0) {
                            HStack {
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
                                                selectedParkedCard = parkedCard
                                            }
                                        }
                                    }
                                    .padding(10)
                                }
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(
                                isCardParkTargeted ? Color.accentColor.opacity(0.07) : Color.clear
                            )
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
                }
                VStack(spacing: 0) {
                    HStack(spacing: 12) {
                        Text((selection ?? .overview).title)
                            .font(.title2.weight(.semibold))
                        Spacer()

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

                    ZStack {
                        if visitedSections.contains(.overview) {
                            OverviewView(compactLayout: isCompactLayout)
                                .environmentObject(summaryQueue)
                                .opacity(selection == .overview ? 1 : 0)
                                .allowsHitTesting(selection == .overview)
                                .accessibilityHidden(selection != .overview)
                        }

                        if visitedSections.contains(.browse) {
                            BrowseView(
                                searchQuery: $browseSearchQuery,
                                searchRequestID: $browseSearchRequestID,
                                searchTermMode: $searchTermMode
                            )
                            .opacity(selection == .browse ? 1 : 0)
                            .allowsHitTesting(selection == .browse)
                            .accessibilityHidden(selection != .browse)
                        }

                        if visitedSections.contains(.search) {
                            SearchView(
                                searchQuery: $searchQuery,
                                searchRequestID: $searchRequestID,
                                searchTermMode: $searchTermMode
                            )
                            .opacity(selection == .search ? 1 : 0)
                            .allowsHitTesting(selection == .search)
                            .accessibilityHidden(selection != .search)
                        }

                        if visitedSections.contains(.knowledgeBase) {
                            KnowledgeBaseView(
                                searchQuery: $knowledgeBaseSearchQuery,
                                searchRequestID: $knowledgeBaseSearchRequestID
                            )
                                .opacity(selection == .knowledgeBase ? 1 : 0)
                                .allowsHitTesting(selection == .knowledgeBase)
                                .accessibilityHidden(selection != .knowledgeBase)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(minWidth: 500, maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.bottom, 6)

            Divider()
            summaryStatusFooter
        }
        .onReceive(NotificationCenter.default.publisher(for: .toggleViewsSidebar)) { _ in
            isSidebarVisible.toggle()
        }
        .onChange(of: selection) { section in
            if let section {
                visitedSections.insert(section)
            }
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
            await checkOllamaAtLaunch()
        }
        .sheet(item: $selectedParkedCard) { parkedCard in
            ContentCardDetailView(card: parkedCard.card)
        }
    }

    private func restoreParkedCards() {
        guard !didRestoreParkedCards else { return }
        didRestoreParkedCards = true
        guard !parkedCardsData.isEmpty else { return }

        do {
            parkedCards = try JSONDecoder().decode([ParkedContentCard].self, from: parkedCardsData)
        } catch {
            do {
                let legacyCards = try JSONDecoder().decode([ContentCard].self, from: parkedCardsData)
                parkedCards = legacyCards.map(ParkedContentCard.init(card:))
                saveParkedCards()
            } catch {
                cardParkStorageError = "Could not restore Card Park: \(error.localizedDescription)"
            }
        }
    }

    private func saveParkedCards() {
        do {
            parkedCardsData = try JSONEncoder().encode(parkedCards)
            cardParkStorageError = nil
        } catch {
            cardParkStorageError = "Could not save Card Park: \(error.localizedDescription)"
        }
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
                    guard !parkedCards.contains(where: { $0.contentHash == card.deduplicationHash }) else {
                        return
                    }
                    parkedCards.append(ParkedContentCard(card: card))
                    saveParkedCards()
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
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(.bar)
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

private struct ParkedContentCard: Codable, Identifiable {
    let id: UUID
    let contentHash: String
    let card: ContentCard

    private enum CodingKeys: String, CodingKey {
        case id
        case contentHash
        case card
    }

    init(card: ContentCard) {
        self.id = UUID()
        self.contentHash = card.deduplicationHash
        self.card = card
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let card = try container.decode(ContentCard.self, forKey: .card)
        self.id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.contentHash = try container.decodeIfPresent(String.self, forKey: .contentHash)
            ?? card.deduplicationHash
        self.card = card
    }
}

private struct SearchBar: View {
    @Binding var query: String
    let onSubmit: () -> Void
    var placeholder = "Search pages"
    var searchHelp = "Search matching pages"

    var body: some View {
        HStack(spacing: 6) {
            TextField(placeholder, text: $query)
                .textFieldStyle(.roundedBorder)
                .frame(width: 250)
                .accessibilityLabel(placeholder)
                .onSubmit(onSubmit)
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
        .accessibilityElement(children: .contain)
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
        let fragment = card.content.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if !fragment.isEmpty {
            return String(fragment.prefix(110))
        }
        return card.imageName.map { "Image: \($0)" } ?? "No text preview"
    }

    private var originSymbol: String {
        switch card.origin {
        case .browse: "photo"
        case .seek: "magnifyingglass"
        case .ask: "text.bubble"
        case .knowledgeBase: "books.vertical"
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
        .contentShape(RoundedRectangle(cornerRadius: DesignTokens.cardCornerRadius))
        .draggable(card)
        .onTapGesture(count: 2, perform: onOpen)
        .help("Double-click to open or drag this card from Card Park")
    }
}

private struct ContentCardDetailView: View {
    let card: ContentCard
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label(card.origin.title, systemImage: "rectangle.stack")
                    .font(.headline)
                Spacer()
                Button("Close") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }

            ContentCardView(card: card) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if let imageAssetIdentifier = card.imageAssetIdentifier {
                            ParkedCardImagePreview(assetIdentifier: imageAssetIdentifier)
                        }
                        MarkdownAnswerView(markdown: card.content)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    .padding(12)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(20)
        .frame(minWidth: 480, minHeight: 360)
    }
}

@MainActor
private final class ParkedCardImageModel: ObservableObject {
    @Published private(set) var image: NSImage?
    @Published private(set) var errorMessage: String?

    func load(assetIdentifier: String) async {
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: [assetIdentifier], options: nil)
        guard let asset = assets.firstObject else {
            errorMessage = "The source image is no longer available in Photos."
            return
        }

        await withCheckedContinuation { continuation in
            let options = PHImageRequestOptions()
            options.isNetworkAccessAllowed = true
            options.deliveryMode = .highQualityFormat
            options.resizeMode = .fast

            PHImageManager.default().requestImage(
                for: asset,
                targetSize: CGSize(width: 1600, height: 1600),
                contentMode: .aspectFit,
                options: options
            ) { [weak self] image, info in
                if info?[PHImageResultIsDegradedKey] as? Bool == true { return }
                Task { @MainActor in
                    if let error = info?[PHImageErrorKey] as? Error {
                        self?.errorMessage = error.localizedDescription
                    } else if let image {
                        self?.image = image
                    } else {
                        self?.errorMessage = "Photos could not provide this image."
                    }
                    continuation.resume()
                }
            }
        }
    }
}

private struct ParkedCardImagePreview: View {
    let assetIdentifier: String
    @StateObject private var model = ParkedCardImageModel()

    var body: some View {
        Group {
            if let image = model.image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 360)
            } else if let errorMessage = model.errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                ProgressView("Loading image…")
                    .frame(maxWidth: .infinity, minHeight: 120)
            }
        }
        .task(id: assetIdentifier) {
            await model.load(assetIdentifier: assetIdentifier)
        }
    }
}
