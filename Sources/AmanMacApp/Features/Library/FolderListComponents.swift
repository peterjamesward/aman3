import SwiftUI

struct FolderListFilterField: View {
    @Binding var text: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Filter folders by prefix", text: $text)
                .textFieldStyle(.plain)
                .accessibilityLabel("Filter folders by prefix")
                .onExitCommand { text = "" }
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Clear folder prefix filter")
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 7))
    }
}

struct FolderListEntry: View {
    let name: String
    let count: Int
    let isPlanned: Bool
    let isSelected: Bool
    let onAddToPlanning: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "rectangle.stack")
                .foregroundStyle(.secondary)
            Text(name)
                .lineLimit(1)
            Spacer(minLength: 0)
            Text(count.formatted())
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            Button(action: onAddToPlanning) {
                Image(systemName: isPlanned ? "checkmark.circle.fill" : "plus.circle")
            }
            .buttonStyle(.borderless)
            .disabled(isPlanned)
            .help(isPlanned ? "Already in Planning" : "Add to Planning")
            .accessibilityLabel(
                isPlanned ? "\(name) is in Planning" : "Add \(name) to Planning"
            )
        }
        .appListRow(isSelected: isSelected)
    }
}
