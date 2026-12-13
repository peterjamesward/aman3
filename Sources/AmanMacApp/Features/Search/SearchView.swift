import SwiftUI
import AppKit

struct SearchView: View {
    @Binding var searchQuery: String
    @Binding var searchRequestID: Int
    @Binding var searchTermMode: SearchTermMode
    @StateObject private var model = LibrarySearchModel()
    @StateObject private var draftingStyleStore = DraftingStyleStore()
    @State private var question = ""
    @AppStorage("searchDraftingStyleID") private var selectedDraftingStyleID = ""
    @AppStorage("searchCitationStyle") private var selectedCitationStyleRawValue =
        OllamaQuestionAnswer.CitationStyle.albumTitle.rawValue
    @AppStorage("ollamaURL") private var ollamaURL = ""
    @AppStorage("ollamaSummarizationModel")
    private var selectedModel = OllamaModel.preferredSummarizationModelName
    @AppStorage("ollamaContextTokenLimit") private var contextTokenLimit = OllamaTokenLimit.defaultContext
    @AppStorage("ollamaOutputTokenLimit") private var outputTokenLimit = OllamaTokenLimit.defaultOutput

    var body: some View {
        Group {
            if let errorMessage = model.errorMessage {
                emptyMessage("Search failed", detail: errorMessage)
            } else if searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                emptyMessage("Search the archive", detail: "Enter keywords recognized in your imported photos.")
            } else if model.results.isEmpty && !model.isSearching {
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
                                    .tag(result.id as String?)
                            }
                            .listStyle(.inset)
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
            if !model.results.contains(where: { $0.id == model.selectedResultID }) {
                model.selectedResultID = model.results.first?.id
            }
        }
        .onChange(of: searchQuery) { query in
            if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                model.search("", matching: searchTermMode)
            }
        }
        .onChange(of: searchRequestID) { _ in
            model.search(searchQuery, matching: searchTermMode)
        }
        .onChange(of: searchTermMode) { termMode in
            model.search(searchQuery, matching: termMode)
        }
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

                    Picker("Citation style", selection: citationStyleSelection) {
                        ForEach(OllamaQuestionAnswer.CitationStyle.allCases) { style in
                            Text(style.title)
                                .tag(style)
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(maxWidth: 220, alignment: .leading)
                    .accessibilityLabel("Citation style")
                    .help("Choose how cited sources are formatted")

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

                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if let errorMessage = model.askErrorMessage {
                            Text(errorMessage)
                                .foregroundStyle(.red)
                        } else if model.answer.isEmpty {
                            Text("Your answer will appear here.")
                                .foregroundStyle(.secondary)
                        } else {
                            Group {
                                if let markdownAnswer = try? AttributedString(markdown: model.answer) {
                                    Text(markdownAnswer)
                                } else {
                                    Text(model.answer)
                                }
                            }
                                .foregroundStyle(.primary)
                            if !model.citedPages.isEmpty {
                                Divider()
                                Text("Sources")
                                    .font(.headline)
                                ForEach(model.citedPages) { citation in
                                    Text(citation.formattedCitation(for: citationStyleSelection.wrappedValue))
                                        .font(.callout)
                                }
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

    private var citationStyleSelection: Binding<OllamaQuestionAnswer.CitationStyle> {
        Binding(
            get: {
                OllamaQuestionAnswer.CitationStyle(rawValue: selectedCitationStyleRawValue) ?? .albumTitle
            },
            set: { selectedCitationStyleRawValue = $0.rawValue }
        )
    }

    private var defaultDraftingStyle: DraftingStyle? {
        draftingStyleStore.styles.first(where: { $0.name == "Default" })
            ?? draftingStyleStore.styles.first
    }

    private var selectedDraftingStyle: DraftingStyle? {
        draftingStyleStore.styles.first(where: { $0.id.uuidString == selectedDraftingStyleID })
            ?? defaultDraftingStyle
    }

    private func askQuestion() {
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
}
