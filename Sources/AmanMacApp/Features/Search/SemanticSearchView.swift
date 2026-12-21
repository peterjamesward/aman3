import AppKit
import SwiftUI

struct SemanticSearchView: View {
    @Binding var searchQuery: String
    @Binding var searchRequestID: Int
    @Binding var cardToOpen: ContentCardRoute?
    let recentQuestions: RecentSemanticQuestions
    @StateObject private var retrievalModel = SemanticSearchModel()
    @StateObject private var answerModel = LibrarySearchModel()
    @StateObject private var draftingStyleStore = DraftingStyleStore()
    @Environment(\.updateOpenContentCard) private var updateOpenContentCard
    @State private var activeQuestion = ""
    @State private var lastOpenedCardRouteID: UUID?
    @State private var restoredCard: ContentCard?
    @State private var restoredCitedPages: [OllamaQuestionAnswer.CitedPage] = []
    @State private var restoredCitationError: String?
    @State private var isLoadingRestoredCitations = false
    @State private var didSearch = false
    @State private var selectedCitationID: String?
    @AppStorage("semanticSearchPagesPhotoPicker") private var showsPhotoPicker = false
    @AppStorage("semanticSearchPagesPhotoPickerDetail") private var photoPickerDetail: PagePickerDetailLevel = .some
    @AppStorage(LanguageModelProvider.foundationModelsPreferenceKey)
    private var useFoundationModels = false
    @AppStorage(LanguageModelProvider.coreAIQwen3PreferenceKey)
    private var useCoreAIQwen3 = false
    @AppStorage("ollamaURL") private var ollamaURL = ""
    @AppStorage("ollamaSummarizationModel")
    private var selectedModel = OllamaModel.preferredSummarizationModelName
    @AppStorage("ollamaContextTokenLimit") private var contextTokenLimit = OllamaTokenLimit.defaultContext
    @AppStorage("ollamaOutputTokenLimit") private var outputTokenLimit = OllamaTokenLimit.defaultOutput

    var body: some View {
        GeometryReader { geometry in
            Group {
                if let errorMessage = retrievalModel.errorMessage {
                    statusMessage("Semantic search failed", detail: errorMessage, isError: true)
                } else if retrievalModel.isSearching {
                    ProgressView("Preparing on-device semantic search…")
                        .frame(maxWidth: .infinity, minHeight: 160)
                } else if let restoredCard = visibleRestoredCard {
                    responseLayout(restoredCard: restoredCard, availableWidth: geometry.size.width)
                } else if let errorMessage = answerModel.askErrorMessage {
                    statusMessage("Could not answer question", detail: errorMessage, isError: true)
                } else if answerModel.isAsking {
                    ProgressView("Reasoning over ranked sources…")
                        .frame(maxWidth: .infinity, minHeight: 160)
                } else if !answerModel.answer.isEmpty {
                    responseLayout(restoredCard: nil, availableWidth: geometry.size.width)
                } else if didSearch && retrievalModel.sources.isEmpty {
                    statusMessage(
                        "No relevant sources found",
                        detail: retrievalModel.usedSemanticEmbeddings
                            ? "Try a different question or include a distinctive name, date, or phrase."
                            : "This question could not be embedded and no exact OCR keyword matches were found.",
                        isError: false
                    )
                } else {
                    statusMessage(
                        "Ask your archive",
                        detail: "Uses on-device English sentence embeddings with exact OCR keyword matching.",
                        isError: false
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onChange(of: searchQuery) { query in
            if let restoredCard,
               normalized(query) != normalized(restoredCard.routeQuestion ?? restoredCard.routeSearchTerm ?? "") {
                self.restoredCard = nil
                if cardToOpen?.card.origin == .semanticSearch {
                    cardToOpen = nil
                }
            }
            if normalized(query).isEmpty {
                retrievalModel.cancel()
                answerModel.search("", matching: .any)
                didSearch = false
            }
            persistCurrentOpenCard()
        }
        .onChange(of: searchRequestID) { _ in
            if let route = cardToOpen,
               route.card.origin == .semanticSearch,
               route.id != lastOpenedCardRouteID,
               restoreCardRoute() {
                return
            }
            performSearch()
        }
        .onAppear {
            if !restoreCardRoute() {
                persistCurrentOpenCard()
            }
        }
        .onChange(of: cardToOpen?.id) { _ in
            _ = restoreCardRoute()
        }
        .task(id: visibleRestoredCard?.id) {
            await loadRestoredCitations(for: visibleRestoredCard)
        }
        .onChange(of: answerModel.answerTitle) { _ in persistCurrentOpenCard() }
        .onChange(of: answerModel.answer) { _ in persistCurrentOpenCard() }
        .onChange(of: answerModel.citedPages.map(\.page.id)) { pageIDs in
            persistCurrentOpenCard()
            if !pageIDs.contains(selectedCitationID ?? "") {
                selectedCitationID = pageIDs.first
            }
        }
        .onChange(of: restoredCitedPages.map(\.page.id)) { pageIDs in
            if !pageIDs.contains(selectedCitationID ?? "") {
                selectedCitationID = pageIDs.first
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .photoLibraryIndexDidChange)) { _ in
            guard !normalized(activeQuestion).isEmpty,
                  normalized(activeQuestion) == normalized(searchQuery) else {
                return
            }
            performSearch()
        }
    }

    private func responseLayout(restoredCard: ContentCard?, availableWidth: CGFloat) -> some View {
        HSplitView {
            answerPane(restoredCard: restoredCard)
                .frame(
                    minWidth: 320,
                    idealWidth: max(320, availableWidth * 2 / 3),
                    maxWidth: .infinity,
                    maxHeight: .infinity
                )

            sourcesPane
                .frame(
                    minWidth: 220,
                    idealWidth: max(220, availableWidth / 3),
                    maxWidth: .infinity,
                    maxHeight: .infinity
                )
        }
    }

    @ViewBuilder
    private func answerPane(restoredCard: ContentCard?) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text("Answer")
                    .font(.headline)
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Divider()

            if let restoredCard {
                ContentCardView(card: restoredCard, showsCitationSummary: false) {
                    restoredAnswerContent(restoredCard)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(8)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    if !retrievalModel.usedSemanticEmbeddings {
                        Label(
                            "Semantic embeddings were unavailable for this question; showing keyword matches.",
                            systemImage: "info.circle"
                        )
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    }
                    answerCard
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(8)
            }
        }
    }

    private var sourcesPane: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Sources")
                    .font(.headline)
                Spacer()
                PagePickerViewToggle(
                    showsPhotoPicker: $showsPhotoPicker,
                    detailLevel: $photoPickerDetail
                )
                Text(sourceCount.formatted())
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Divider()

            if visibleRestoredCard != nil, isLoadingRestoredCitations {
                ProgressView("Loading cited sources…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if visibleRestoredCard != nil, let restoredCitationError {
                Text(restoredCitationError)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(16)
            } else if sourcePages.isEmpty {
                Text("No source items")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if showsPhotoPicker {
                PagePickerGrid(
                    pages: sourcePages,
                    selectedPageID: selectedCitationID,
                    detailLevel: photoPickerDetail
                ) { page in
                    selectedCitationID = page.id
                }
            } else {
                List(sourcePages, selection: $selectedCitationID) { page in
                    PhotoListRow(page: page, previewSearchQuery: activeQuestion)
                        .appListRow(isSelected: selectedCitationID == page.id)
                        .tag(page.id as String?)
                }
                .appListSurface()
            }
        }
    }

    private var answerCard: some View {
        ContentCardView(card: currentAnswerCard, showsCitationSummary: false) {
            ScrollView {
                MarkdownAnswerView(markdown: answerModel.answer)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding(14)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .markdownOutputSurface()
        }
    }

    private func restoredAnswerContent(_ card: ContentCard) -> some View {
        ScrollView {
            MarkdownAnswerView(markdown: card.content)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                .padding(14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .markdownOutputSurface()
    }

    private var sourcePages: [OCRSearchDocument] {
        if visibleRestoredCard != nil {
            return restoredCitedPages.map(\.page)
        }
        return answerModel.citedPages.map(\.page)
    }

    private var sourceCount: Int {
        visibleRestoredCard?.citations.count ?? answerModel.citedPages.count
    }

    private var currentAnswerCard: ContentCard {
        .semanticSearch(
            answer: answerModel.answer,
            title: answerModel.answerTitle,
            question: activeQuestion,
            citedPages: answerModel.citedPages.map(\.page)
        )
    }

    private var semanticSearchDraftingInstructions: String {
        draftingStyleStore.styles.first(where: { $0.name == "Default" })?.instructions
            ?? DraftingStyle.defaultStyle.instructions
    }

    private var visibleRestoredCard: ContentCard? {
        guard let restoredCard,
              normalized(restoredCard.routeQuestion ?? restoredCard.routeSearchTerm ?? "")
                == normalized(searchQuery) else {
            return nil
        }
        return restoredCard
    }

    private func performSearch() {
        let question = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else {
            retrievalModel.cancel()
            answerModel.search("", matching: .any)
            didSearch = false
            return
        }

        restoredCard = nil
        restoredCitedPages = []
        restoredCitationError = nil
        didSearch = true
        activeQuestion = question
        recentQuestions.record(question)
        selectedCitationID = nil
        answerModel.search("", matching: .any)
        updateOpenContentCard(.semanticSearch, nil)
        retrievalModel.search(question) { result in
            guard !result.sources.isEmpty else { return }
            answerModel.ask(
                question,
                using: result.sources,
                draftingInstructions: semanticSearchDraftingInstructions,
                useFoundationModels: useFoundationModels,
                useCoreAIQwen3: useCoreAIQwen3,
                baseURL: ollamaURL,
                model: selectedModel,
                contextTokenLimit: contextTokenLimit,
                outputTokenLimit: outputTokenLimit
            )
        }
    }

    @discardableResult
    private func restoreCardRoute() -> Bool {
        guard let route = cardToOpen,
              route.id != lastOpenedCardRouteID,
              route.card.origin == .semanticSearch else {
            return false
        }
        lastOpenedCardRouteID = route.id
        restoredCard = route.card
        restoredCitedPages = []
        restoredCitationError = nil
        activeQuestion = route.card.routeQuestion ?? route.card.routeSearchTerm ?? ""
        searchQuery = activeQuestion
        didSearch = true
        retrievalModel.cancel()
        answerModel.search("", matching: .any)
        updateOpenContentCard(.semanticSearch, route.card)
        return true
    }

    private func loadRestoredCitations(for card: ContentCard?) async {
        guard let card, !card.citations.isEmpty else {
            restoredCitedPages = []
            restoredCitationError = nil
            isLoadingRestoredCitations = false
            return
        }

        isLoadingRestoredCitations = true
        restoredCitationError = nil
        defer {
            if !Task.isCancelled {
                isLoadingRestoredCitations = false
            }
        }

        do {
            let citations = try await Task.detached(priority: .userInitiated) {
                try SemanticSearchService.citedPages(for: card)
            }.value
            guard !Task.isCancelled else { return }
            restoredCitedPages = citations
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            restoredCitationError = error.localizedDescription
        }
    }

    private func persistCurrentOpenCard() {
        if let restoredCard = visibleRestoredCard {
            updateOpenContentCard(.semanticSearch, restoredCard)
        } else if !answerModel.answer.isEmpty,
                  normalized(activeQuestion) == normalized(searchQuery) {
            updateOpenContentCard(.semanticSearch, currentAnswerCard)
        } else {
            updateOpenContentCard(.semanticSearch, nil)
        }
    }

    private func statusMessage(_ title: String, detail: String, isError: Bool) -> some View {
        VStack(spacing: 8) {
            Image(systemName: isError ? "exclamationmark.triangle" : "sparkles")
                .font(.system(size: 30))
                .foregroundStyle(isError ? Color.red : Color.secondary)
            Text(title)
                .font(.headline)
            Text(detail)
                .font(.callout)
                .foregroundStyle(isError ? Color.red : Color.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity, minHeight: 180)
    }

    private func normalized(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
