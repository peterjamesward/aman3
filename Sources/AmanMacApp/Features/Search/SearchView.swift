import SwiftUI

struct SearchView: View {
    @Binding var searchQuery: String
    @Binding var searchRequestID: Int
    @Binding var searchTermMode: SearchTermMode
    @StateObject private var model = LibrarySearchModel()

    var body: some View {
        Group {
            if let errorMessage = model.errorMessage {
                emptyMessage("Search failed", detail: errorMessage)
            } else if searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                emptyMessage("Search the archive", detail: "Enter keywords recognized in your imported photos.")
            } else if model.results.isEmpty && !model.isSearching {
                emptyMessage("No matches", detail: "Try different keywords or a shorter query.")
            } else {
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
                            PhotoListRow(page: result.document)
                                .tag(result.id as String?)
                        }
                        .listStyle(.inset)
                    }
                    .frame(minWidth: 180, idealWidth: 390, maxWidth: .infinity, maxHeight: .infinity)

                    if let result = model.selectedResult {
                        PageDetailView(page: result.document, searchQuery: model.activeQuery)
                            .frame(minWidth: 310, idealWidth: 500, maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        emptyMessage("Select a page", detail: "Choose a page to view its image and recognized text.")
                            .frame(minWidth: 310, idealWidth: 500, maxWidth: .infinity, maxHeight: .infinity)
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
}
