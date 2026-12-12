import SwiftUI
import AppKit

struct DraftingStylesSettingsView: View {
    @StateObject private var store = DraftingStyleStore()
    @State private var selectedStyleID: UUID?

    var body: some View {
        VStack(spacing: 0) {
            if let persistenceError = store.persistenceError {
                HStack(spacing: 8) {
                    Label(persistenceError, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                    Spacer()
                    Button("Reset") {
                        store.reset()
                    }
                    .disabled(!store.requiresReset)
                }
                .font(.callout)
                .padding(12)
                Divider()
            }

            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    List(selection: $selectedStyleID) {
                        ForEach(store.styles) { style in
                            Text(style.name.isEmpty ? "Untitled style" : style.name)
                                .lineLimit(1)
                                .tag(style.id as UUID?)
                                .listRowBackground(rowBackground(for: style.id))
                        }
                    }
                    .listStyle(.plain)

                    Divider()

                    HStack(spacing: 8) {
                        Button {
                            selectedStyleID = store.addStyle().id
                        } label: {
                            Image(systemName: "plus")
                        }
                        .help("Add drafting style")
                        .disabled(store.requiresReset)

                        Button {
                            deleteSelectedStyle()
                        } label: {
                            Image(systemName: "minus")
                        }
                        .help("Delete selected drafting style")
                        .disabled(selectedStyleID == nil || store.requiresReset)
                    }
                    .buttonStyle(.borderless)
                    .padding(8)
                }
                .frame(width: 190)

                Divider()

                if selectedStyle != nil, let styleBinding = selectedStyleBinding {
                    VStack(alignment: .leading, spacing: 12) {
                        TextField("Style name", text: styleBinding.name)
                            .font(.title3)
                            .textFieldStyle(.plain)

                        Text("Instructions")
                            .font(.callout)
                            .foregroundStyle(.secondary)

                        TextEditor(text: styleBinding.instructions)
                            .font(.body)
                            .scrollContentBackground(.hidden)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .padding(16)
                    .accessibilityIdentifier("draftingStyleEditor")
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "text.alignleft")
                            .font(.largeTitle)
                            .foregroundStyle(.secondary)
                        Text("No Drafting Styles")
                            .font(.headline)
                        Text("Add a style to get started.")
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .onAppear {
            selectFirstStyleIfNeeded()
        }
        .onChange(of: store.styles.map(\.id)) { styleIDs in
            if let selectedID = selectedStyleID, styleIDs.contains(selectedID) {
                return
            }
            selectedStyleID = styleIDs.first
        }
    }

    private var selectedStyle: DraftingStyle? {
        store.styles.first { $0.id == selectedStyleID }
    }

    private var selectedStyleBinding: Binding<DraftingStyle>? {
        guard let selectedStyle else { return nil }
        return Binding(
            get: { store.styles.first(where: { $0.id == selectedStyle.id }) ?? selectedStyle },
            set: { store.update($0) }
        )
    }

    private func rowBackground(for id: UUID) -> Color {
        let index = store.styles.firstIndex(where: { $0.id == id }) ?? 0
        return Color(nsColor: NSColor.alternatingContentBackgroundColors[index % 2])
    }

    private func selectFirstStyleIfNeeded() {
        guard selectedStyleID == nil else { return }
        selectedStyleID = store.styles.first?.id
    }

    private func deleteSelectedStyle() {
        guard let selectedID = selectedStyleID,
              let index = store.styles.firstIndex(where: { $0.id == selectedID }) else {
            return
        }

        store.deleteStyle(id: selectedID)
        selectedStyleID = store.styles.dropFirst(index).first?.id ?? store.styles.last?.id
    }
}
