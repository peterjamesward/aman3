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
    @StateObject private var model = KnowledgeBaseViewModel()
    @State private var selectedEntryID: String?
    @State private var selectedCitationID: String?
    @State private var selectedType = ""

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
        } else {
            Text("Select an entry to view its citations.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
