import AppKit
import SwiftUI

struct AppShellView: View {
    @State private var selection: AppSection? = .overview
    @State private var visitedSections: Set<AppSection> = [.overview]
    @State private var isSidebarVisible = true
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
            await checkOllamaAtLaunch()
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
