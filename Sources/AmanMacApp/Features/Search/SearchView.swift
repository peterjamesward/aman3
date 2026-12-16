import SwiftUI
import AppKit

struct SearchView: View {
    @Binding var searchQuery: String
    @Binding var searchRequestID: Int
    @Binding var searchTermMode: SearchTermMode
    @Binding var cardToOpen: ContentCardRoute?
    @StateObject private var model = LibrarySearchModel()
    @Environment(\.updateOpenContentCard) private var updateOpenContentCard
    @StateObject private var draftingStyleStore = DraftingStyleStore()
    @State private var question = ""
    @State private var lastOpenedCardRouteID: UUID?
    @State private var pendingCardResultID: String?
    @State private var restoredSeekCard: ContentCard?
    @State private var restoredAskCard: ContentCard?
    @AppStorage("searchDraftingStyleID") private var selectedDraftingStyleID = ""
    @AppStorage("ollamaURL") private var ollamaURL = ""
    @AppStorage("ollamaSummarizationModel")
    private var selectedModel = OllamaModel.preferredSummarizationModelName
    @AppStorage("ollamaContextTokenLimit") private var contextTokenLimit = OllamaTokenLimit.defaultContext
    @AppStorage("ollamaOutputTokenLimit") private var outputTokenLimit = OllamaTokenLimit.defaultOutput

    var body: some View {
        Group {
            if let errorMessage = model.errorMessage,
               visibleRestoredAskCard == nil,
               visibleRestoredSeekCard == nil {
                emptyMessage("Search failed", detail: errorMessage)
            } else if searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      visibleRestoredAskCard == nil,
                      visibleRestoredSeekCard == nil {
                emptyMessage("Search the archive", detail: "Enter keywords recognized in your imported photos.")
            } else if model.results.isEmpty && !model.isSearching
                        && visibleRestoredAskCard == nil && visibleRestoredSeekCard == nil {
                emptyMessage("No matches", detail: "Try different keywords or a shorter query.")
            } else {
                GeometryReader { geometry in
                    HSplitView {
                        VStack(spacing: 0) {
                            HStack {
                                Text("Pages")
                                    .font(.headline)
                                Spacer()
                                if model.isSearching {
                                    ProgressView()
                                        .controlSize(.small)
                                }
                                Text("\(model.results.count)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)

                            Divider()

                            List(model.results, selection: $model.selectedResultID) { result in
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
                        .frame(
                            minWidth: 180,
                            idealWidth: geometry.size.width / 3,
                            maxWidth: .infinity,
                            maxHeight: .infinity
                        )

                        askPanel
                            .frame(minWidth: 310, maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
        }
        .onChange(of: model.results.map(\.id)) { _ in
            if let pendingCardResultID,
               model.results.contains(where: { $0.id == pendingCardResultID }) {
                model.selectedResultID = pendingCardResultID
                self.pendingCardResultID = nil
            } else if !model.results.contains(where: { $0.id == model.selectedResultID }) {
                model.selectedResultID = model.results.first?.id
            }
        }
        .onChange(of: searchQuery) { query in
            if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                model.search("", matching: searchTermMode)
            }
            persistCurrentOpenCard()
        }
        .onChange(of: searchRequestID) { _ in
            model.search(searchQuery, matching: searchTermMode)
        }
        .onChange(of: searchTermMode) { termMode in
            model.search(searchQuery, matching: termMode)
        }
        .onAppear {
            if !restoreCardRoute() {
                persistCurrentOpenCard()
            }
        }
        .onChange(of: cardToOpen?.id) { _ in _ = restoreCardRoute() }
        .onChange(of: question) { _ in persistCurrentOpenCard() }
        .onChange(of: model.answerTitle) { _ in persistCurrentOpenCard() }
        .onChange(of: model.answer) { _ in persistCurrentOpenCard() }
        .onChange(of: model.citedPages.map(\.page.id)) { _ in persistCurrentOpenCard() }
        .onReceive(NotificationCenter.default.publisher(for: .photoLibraryIndexDidChange)) { _ in
            model.refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: .photoSummaryDidChange)) { _ in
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
                            Text("Ask a question about these pages")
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
                            || model.results.isEmpty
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
                                        .background(.regularMaterial)
                                }
                            } else if let restoredAskCard = visibleRestoredAskCard {
                                ContentCardView(card: restoredAskCard) {
                                    MarkdownAnswerView(markdown: restoredAskCard.content)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .textSelection(.enabled)
                                        .padding(14)
                                        .background(.regularMaterial)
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
                                    )
                                ) {
                                    MarkdownAnswerView(markdown: model.answer)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .textSelection(.enabled)
                                        .padding(14)
                                        .background(.regularMaterial)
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

                    if !model.answer.isEmpty && !model.citedPages.isEmpty {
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
        updateOpenContentCard(.search, nil)
        model.ask(
            question,
            using: model.results.map(\.document),
            draftingInstructions: selectedDraftingStyle?.instructions ?? "",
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
        } else {
            question = ""
            restoredSeekCard = card
            restoredAskCard = nil
        }
        updateOpenContentCard(.search, card)
        searchRequestID += 1
        return true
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
