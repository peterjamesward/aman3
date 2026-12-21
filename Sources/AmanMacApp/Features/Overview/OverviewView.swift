import SwiftUI

@MainActor
private final class OverviewIndexModel: ObservableObject {
    @Published private(set) var summary: LibraryIndexSummary?
    @Published private(set) var productCount: Int?
    @Published private(set) var errorMessage: String?
    @Published private(set) var productErrorMessage: String?
    @Published private(set) var localStorageBytes: Int64?
    @Published private(set) var storageErrorMessage: String?
    @Published private(set) var isRebuildingKnowledgeBase = false

    func refresh(model: String) async {
        refreshProductCount()
        do {
            summary = try await Task.detached(priority: .userInitiated) {
                try OCRIndexStore().summary(model: model.isEmpty ? nil : model)
            }.value
            errorMessage = nil
        } catch {
            summary = nil
            errorMessage = error.localizedDescription
        }
        await refreshStorageUsage()
    }

    func refreshProductCount() {
        do {
            productCount = try ProductRepository().productCount()
            productErrorMessage = nil
        } catch {
            productCount = nil
            productErrorMessage = error.localizedDescription
        }
    }

    func refreshStorageUsage() async {
        do {
            localStorageBytes = try await Task.detached(priority: .utility) {
                let directoryURL = try AmanStorageUsage.applicationSupportDirectoryURL()
                return try AmanStorageUsage.fileSize(in: directoryURL)
            }.value
            storageErrorMessage = nil
        } catch {
            localStorageBytes = nil
            storageErrorMessage = error.localizedDescription
        }
    }

    func rebuildKnowledgeBase() async -> Bool {
        isRebuildingKnowledgeBase = true
        defer { isRebuildingKnowledgeBase = false }
        do {
            try await Task.detached(priority: .userInitiated) {
                try OCRIndexStore().rebuildKnowledgeBase()
            }.value
            errorMessage = nil
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }
}

struct OverviewView: View {
    let compactLayout: Bool
    let isVisible: Bool
    @AppStorage("showSampleActivity") private var showSampleActivity = true
    @AppStorage(LanguageModelProvider.foundationModelsPreferenceKey)
    private var useFoundationModels = false
    @AppStorage(LanguageModelProvider.coreAIQwen3PreferenceKey)
    private var useCoreAIQwen3 = false
    @AppStorage("ollamaURL") private var ollamaURL = ""
    @AppStorage("ollamaSummarizationModel")
    private var ollamaSummarizationModel = OllamaModel.preferredSummarizationModelName
    @AppStorage("ollamaContextTokenLimit") private var ollamaContextTokenLimit = OllamaTokenLimit.defaultContext
    @AppStorage("ollamaOutputTokenLimit") private var ollamaOutputTokenLimit = OllamaTokenLimit.defaultOutput
    @StateObject private var indexModel = OverviewIndexModel()
    @EnvironmentObject private var summaryQueue: SummaryQueueModel

    private let columns = [GridItem(.adaptive(minimum: 170), spacing: 16)]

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

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: compactLayout ? 16 : DesignTokens.sectionSpacing) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Your workspace")
                        .font(.largeTitle.weight(.bold))
                    Text("A clear view of what is happening today.")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }

                LazyVGrid(columns: columns, spacing: compactLayout ? 10 : 16) {
                    MetricCard(
                        title: "Photos folders",
                        value: indexModel.summary?.folderCount.formatted() ?? "—",
                        detail: "In the imported archive",
                        symbol: "folder"
                    )
                    MetricCard(
                        title: "Folders",
                        value: indexModel.summary?.albumCount.formatted() ?? "—",
                        detail: "In the imported archive",
                        symbol: "folder"
                    )
                    MetricCard(
                        title: "Folders summarised",
                        value: indexModel.summary?.summarizedAlbumCount.formatted() ?? "—",
                        detail: "With a current folder summary",
                        symbol: "folder"
                    )
                    MetricCard(
                        title: "Images processed",
                        value: indexModel.summary?.imageCount.formatted() ?? "—",
                        detail: "Indexed from Photos",
                        symbol: "photo"
                    )
                    MetricCard(
                        title: "Knowledge entries",
                        value: indexModel.summary?.knowledgeEntryCount.formatted() ?? "—",
                        detail: "People, places, things, events, and concepts",
                        symbol: "books.vertical",
                        actionTitle: indexModel.isRebuildingKnowledgeBase ? "Rebuilding…" : "Rebuild",
                        actionHelp: "Clear and re-extract all knowledge entries from the indexed items.",
                        actionDisabled: indexModel.isRebuildingKnowledgeBase
                    ) {
                        Task {
                            await summaryQueue.stopAndWait()
                            guard await indexModel.rebuildKnowledgeBase() else {
                                summaryQueue.resume(
                                    baseURL: ollamaURL,
                                    model: ollamaSummarizationModel,
                                    useFoundationModels: useFoundationModels,
                                    useCoreAIQwen3: useCoreAIQwen3,
                                    contextTokenLimit: ollamaContextTokenLimit,
                                    outputTokenLimit: ollamaOutputTokenLimit,
                                    forceRestart: true
                                )
                                return
                            }
                            NotificationCenter.default.post(name: .knowledgeBaseDidChange, object: nil)
                            summaryQueue.resume(
                                baseURL: ollamaURL,
                                model: ollamaSummarizationModel,
                                useFoundationModels: useFoundationModels,
                                useCoreAIQwen3: useCoreAIQwen3,
                                contextTokenLimit: ollamaContextTokenLimit,
                                outputTokenLimit: ollamaOutputTokenLimit,
                                forceRestart: true
                            )
                        }
                    }
                    MetricCard(
                        title: "Products",
                        value: indexModel.productCount?.formatted() ?? "—",
                        detail: "Saved in the product repository",
                        symbol: "shippingbox"
                    )
                    MetricCard(
                        title: "Local storage",
                        value: localStorageValue,
                        detail: "Aman index, products, and model logs",
                        symbol: "internaldrive"
                    )
                    MetricCard(
                        title: "Items summarised",
                        value: indexModel.summary?.summarizedPageCount.formatted() ?? "—",
                        detail: activeLanguageModelIdentifier.isEmpty ? "Stored summaries" : "For the selected model",
                        symbol: "text.alignleft",
                        actionTitle: summaryQueue.isRunning
                            ? "Analyzing…"
                            : activeLanguageModelIdentifier.isEmpty ? "Choose a model" : "Start analysis",
                        actionHelp: activeLanguageModelIdentifier.isEmpty
                            ? "Choose a model in Settings > Language models first."
                            : "Summarize items and extract knowledge entries with the selected language model.",
                        actionDisabled: summaryQueue.isRunning || summaryQueue.remainingRequests == 0
                    ) {
                        if activeLanguageModelIdentifier.isEmpty {
                            NotificationCenter.default.post(name: .showLanguageModelSettings, object: nil)
                        } else {
                            summaryQueue.resume(
                                baseURL: ollamaURL,
                                model: ollamaSummarizationModel,
                                useFoundationModels: useFoundationModels,
                                useCoreAIQwen3: useCoreAIQwen3,
                                contextTokenLimit: ollamaContextTokenLimit,
                                outputTokenLimit: ollamaOutputTokenLimit,
                                forceRestart: true
                            )
                        }
                    }
                }

                if let summaryProblem = summaryQueue.problem {
                    Label(summaryProblem, systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }

                if let errorMessage = indexModel.errorMessage {
                    Label("Could not update archive data: \(errorMessage)", systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }

                if let productErrorMessage = indexModel.productErrorMessage {
                    Label("Could not count saved products: \(productErrorMessage)", systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }

                if let storageErrorMessage = indexModel.storageErrorMessage {
                    Label("Could not measure local storage: \(storageErrorMessage)", systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }

                if showSampleActivity {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            Text("Recent activity")
                                .font(.title2.weight(.semibold))
                            Spacer()
                            Text("A sample section")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }

                        VStack(spacing: 0) {
                            ActivityRow(
                                title: "Workspace created",
                                subtitle: "Your space is ready to customize",
                                time: "Just now",
                                symbol: "sparkles"
                            )
                            Divider().padding(.leading, 44)
                            ActivityRow(
                                title: "Add your first project",
                                subtitle: "Projects help organize your work",
                                time: "Next step",
                                symbol: "folder.badge.plus"
                            )
                        }
                        .padding(.horizontal, 16)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: DesignTokens.cardCornerRadius))
                        .overlay {
                            RoundedRectangle(cornerRadius: DesignTokens.cardCornerRadius)
                                .strokeBorder(.quaternary, lineWidth: 1)
                        }
                    }
                }
            }
            .padding(compactLayout ? 20 : DesignTokens.pagePadding)
            .frame(maxWidth: 1100, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .task {
            await indexModel.refresh(model: activeLanguageModelIdentifier)
        }
        .onReceive(NotificationCenter.default.publisher(for: .photoLibraryIndexDidChange)) { _ in
            Task {
                await indexModel.refresh(model: activeLanguageModelIdentifier)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .photoSummaryDidChange)) { _ in
            Task {
                await indexModel.refresh(model: activeLanguageModelIdentifier)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .knowledgeBaseDidChange)) { _ in
            Task {
                await indexModel.refresh(model: activeLanguageModelIdentifier)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .productsDidChange)) { _ in
            indexModel.refreshProductCount()
            Task { await indexModel.refreshStorageUsage() }
        }
        .onChange(of: ollamaSummarizationModel) { _ in
            Task { await indexModel.refresh(model: activeLanguageModelIdentifier) }
        }
        .onChange(of: activeLanguageModelProvider) { _ in
            Task { await indexModel.refresh(model: activeLanguageModelIdentifier) }
        }
        .onChange(of: isVisible) { isVisible in
            if isVisible {
                Task { await indexModel.refreshStorageUsage() }
            }
        }
    }

    private var localStorageValue: String {
        guard let bytes = indexModel.localStorageBytes else { return "—" }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

private struct ActivityRow: View {
    let title: String
    let subtitle: String
    let time: String
    let symbol: String

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.body)
                .foregroundStyle(Color.accentColor)
                .frame(width: 30, height: 30)
                .background(Color.accentColor.opacity(0.1), in: Circle())

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.body.weight(.medium))
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Text(time)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 14)
    }
}
