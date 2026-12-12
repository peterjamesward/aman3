import SwiftUI

private struct SearchAlbumGroup: Identifiable {
    let id: String
    let hierarchy: [String]
    let fields: ArchiveAlbumFields
    let results: [OCRSearchResult]
}

struct SearchView: View {
    @StateObject private var model = LibrarySearchModel()

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search recognized text", text: $model.query)
                    .textFieldStyle(.plain)
                    .accessibilityLabel("Search recognized text")
                if model.isSearching {
                    ProgressView()
                        .controlSize(.small)
                }
                Picker("Results", selection: $model.resultLayout) {
                    ForEach(LibrarySearchModel.ResultLayout.allCases) { layout in
                        Text(layout.title).tag(layout)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 180)
            }
            .padding(16)

            Divider()

            if let errorMessage = model.errorMessage {
                emptyMessage("Search failed", detail: errorMessage)
            } else if model.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                emptyMessage("Search the archive", detail: "Enter keywords recognized in your imported photos.")
            } else if model.results.isEmpty && !model.isSearching {
                emptyMessage("No matches", detail: "Try different keywords or a shorter query.")
            } else {
                HSplitView {
                    VStack(spacing: 0) {
                        HStack {
                            Text("Results")
                                .font(.headline)
                            Spacer()
                            Text("\(model.results.count)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)

                        Divider()

                        resultsList
                    }
                    .frame(minWidth: 260, idealWidth: 390, maxWidth: 520, maxHeight: .infinity)

                    if let result = model.selectedResult {
                        PhotoDocumentDetailView(
                            document: result.document,
                            searchQuery: model.query
                        )
                        .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        emptyMessage("Select a result", detail: "Choose an image to view its text and location.")
                            .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
        }
        .onChange(of: model.results.map(\.id)) { _ in
            if !model.results.contains(where: { $0.id == model.selectedResultID }) {
                model.selectedResultID = model.results.first?.id
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .photoLibraryIndexDidChange)) { _ in
            model.refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: .photoSummaryDidChange)) { _ in
            model.refresh()
        }
    }

    @ViewBuilder
    private var resultsList: some View {
        if model.resultLayout == .list {
            List(model.results, selection: $model.selectedResultID) { result in
                SearchResultRow(result: result)
                    .tag(result.id as String?)
            }
            .listStyle(.inset)
        } else {
            List(selection: $model.selectedResultID) {
                ForEach(albumGroups) { group in
                    Section {
                        ForEach(group.results) { result in
                            SearchResultRow(result: result)
                                .tag(result.id as String?)
                        }
                    } header: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(group.hierarchy.dropLast().joined(separator: " › "))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Text(group.hierarchy.last ?? "Album")
                                .font(.subheadline.weight(.semibold))
                            archiveAddress(group.fields)
                        }
                        .padding(.vertical, 3)
                    }
                }
            }
            .listStyle(.inset)
        }
    }

    private var albumGroups: [SearchAlbumGroup] {
        Dictionary(grouping: model.results) { $0.document.hierarchyIdentifiers.joined(separator: "|") }
            .map { id, results in
                let first = results[0].document
                return SearchAlbumGroup(
                    id: id,
                    hierarchy: first.hierarchy,
                    fields: first.archiveFields,
                    results: results.sorted { $0.document.albumPosition < $1.document.albumPosition }
                )
            }
            .sorted {
                $0.hierarchy.joined(separator: "/").localizedStandardCompare(
                    $1.hierarchy.joined(separator: "/")
                ) == .orderedAscending
            }
    }

    private func archiveAddress(_ fields: ArchiveAlbumFields) -> some View {
        HStack(spacing: 8) {
            if let code = fields.code { Text("Code \(code)") }
            if let series = fields.series { Text("Series \(series)") }
            if let piece = fields.piece { Text("Piece \(piece)") }
            if let item = fields.item { Text("Item \(item)") }
        }
        .font(.caption2)
        .foregroundStyle(.tertiary)
        .lineLimit(1)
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

private struct SearchResultRow: View {
    let result: OCRSearchResult

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(result.document.imageName)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer()
                Text("Page \(result.document.albumPosition + 1)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Text(result.document.hierarchy.joined(separator: " › "))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            Text(result.snippet
                .replacingOccurrences(of: "\u{E000}", with: "")
                .replacingOccurrences(of: "\u{E001}", with: "")
            )
            .font(.caption)
            .lineLimit(3)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}
