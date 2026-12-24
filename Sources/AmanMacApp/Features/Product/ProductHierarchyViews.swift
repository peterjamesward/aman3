import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum ProductHierarchyLevel {
    case chapter
    case section

    var title: String {
        switch self {
        case .chapter: "chapter"
        case .section: "section"
        }
    }

    var titlePlaceholder: String {
        switch self {
        case .chapter: "Chapter title"
        case .section: "Section title"
        }
    }

    var abstractPlaceholder: String {
        switch self {
        case .chapter: "Add a chapter abstract…"
        case .section: "Add a section abstract…"
        }
    }

    var abstractSuggestionTitle: String {
        switch self {
        case .chapter: "Suggest chapter abstract"
        case .section: "Suggest section abstract"
        }
    }

    var titleFont: Font {
        switch self {
        case .chapter: .title3.weight(.semibold)
        case .section: .headline
        }
    }

    var indentation: CGFloat {
        switch self {
        case .chapter: 0
        case .section: 14
        }
    }
}

struct ProductHierarchyHeader: View {
    let level: ProductHierarchyLevel
    @Binding var title: String
    @Binding var abstract: String
    let compactLayout: Bool
    let isCollapsed: Bool
    let isSuggestingAbstract: Bool
    let abstractSuggestionError: String?
    let suggestAbstract: () async -> Void
    let toggleCollapse: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: compactLayout ? 4 : 7) {
            Button(action: toggleCollapse) {
                Image(systemName: "triangle.fill")
                    .font(.system(size: 7))
                    .rotationEffect(.degrees(isCollapsed ? 90 : 180))
                    .frame(width: 12, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help(isCollapsed ? "Expand \(level.title)" : "Collapse \(level.title)")
            .accessibilityLabel(isCollapsed ? "Expand \(level.title)" : "Collapse \(level.title)")

            VStack(alignment: .leading, spacing: compactLayout ? 2 : 5) {
                TextField(level.titlePlaceholder, text: $title)
                    .font(level.titleFont)
                    .textFieldStyle(.plain)

                TextField(level.abstractPlaceholder, text: $abstract, axis: .vertical)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(compactLayout ? 1...2 : 1...4)
                    .textFieldStyle(.plain)

                if abstract.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button {
                        Task { await suggestAbstract() }
                    } label: {
                        if isSuggestingAbstract {
                            ProgressView()
                                .controlSize(.small)
                            Text("Suggesting…")
                        } else {
                            Label("Suggest…", systemImage: "sparkles")
                        }
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .disabled(isSuggestingAbstract)
                    .accessibilityLabel(level.abstractSuggestionTitle)
                }

                if let abstractSuggestionError {
                    Text(abstractSuggestionError)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, level.indentation)
        .padding(.vertical, compactLayout ? 3 : 7)
    }
}

struct ProductCardSplitMenu: View {
    let compactLayout: Bool
    let offersChapter: Bool
    let splitSection: () -> Void
    let splitChapter: () -> Void

    var body: some View {
        Menu {
            Button(action: splitSection) {
                Label("Start a section after this card", systemImage: "rectangle.split.1x2")
            }
            if offersChapter {
                Button(action: splitChapter) {
                    Label("Start a chapter after this card", systemImage: "book.closed")
                }
            }
        } label: {
            splitSeparatorLabel("Split here", compactLayout: compactLayout)
        }
        .menuStyle(.borderlessButton)
        .foregroundStyle(.secondary.opacity(0.55))
        .accessibilityLabel("Split content here")
    }
}

struct ProductHierarchyPrompt: View {
    let title: String
    let compactLayout: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Rectangle()
                    .fill(.quaternary)
                    .frame(height: 1)
                Label(title, systemImage: "plus")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize()
                Rectangle()
                    .fill(.quaternary)
                    .frame(height: 1)
            }
            .padding(.vertical, compactLayout ? 2 : 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title == "Use sections"
            ? "Show section titles and abstracts"
            : "Show chapter titles and abstracts")
    }
}

struct ProductChapterBoundary: View {
    let compactLayout: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            splitSeparatorLabel("Split here", compactLayout: compactLayout)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary.opacity(0.55))
        .accessibilityLabel("Start a new chapter here")
    }
}

private func splitSeparatorLabel(_ title: String, compactLayout: Bool) -> some View {
    HStack(spacing: 8) {
        Rectangle()
            .fill(.quaternary)
            .frame(height: 1)
        Text(title)
            .font(.caption2)
            .foregroundStyle(.tertiary)
            .fixedSize()
        Rectangle()
            .fill(.quaternary)
            .frame(height: 1)
    }
    .padding(.vertical, compactLayout ? 1 : 4)
    .contentShape(Rectangle())
}

enum ProductDropError: LocalizedError {
    case unreadableImage
    case unreadableText

    var errorDescription: String? {
        switch self {
        case .unreadableImage:
            "The dropped image could not be read."
        case .unreadableText:
            "The dropped text could not be read."
        }
    }
}

struct ProductSectionDestination: Identifiable {
    let id: UUID
    let title: String
}

enum ProductCardDragPayload {
    private static let prefix = "aman-product-card:"

    static func identifier(for cardID: UUID) -> String {
        "\(prefix)\(cardID.uuidString)"
    }

    static func cardID(from value: String) -> UUID? {
        guard value.hasPrefix(prefix) else { return nil }
        return UUID(uuidString: String(value.dropFirst(prefix.count)))
    }
}

struct ProductCardRow: View {
    let productCard: ProductContentCard
    let index: Int
    let count: Int
    let compactLayout: Bool
    let moveDestinations: [ProductSectionDestination]
    let renderingHint: ProductContentCard.RenderingHint
    let updateRenderingHint: (ProductContentCard.RenderingHint) -> Void
    let duplicate: () -> Void
    let move: (Int) -> Void
    let moveToSection: (UUID) -> Void
    let dropCard: (UUID, Bool) -> Bool
    let remove: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: compactLayout ? 6 : 10) {
            VStack(alignment: .leading, spacing: compactLayout ? 3 : 5) {
                HStack {
                    Text(productCard.card.title)
                        .font(.headline)
                        .lineLimit(2)
                }
                if !productCard.card.context.isEmpty {
                    Text(productCard.card.context)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(compactLayout ? 1 : 2)
                }
                if let imageData = productCard.card.pastedImagePNGData,
                   let image = NSImage(data: imageData) {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 180)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Text(productCard.card.content)
                    .font(.callout)
                    .lineLimit(compactLayout ? 2 : 4)
                    .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack {
                VStack(spacing: compactLayout ? 2 : 5) {
                    Button {
                        move(-1)
                    } label: {
                        Image(systemName: "arrow.up")
                    }
                    .disabled(index == 0)
                    .help("Move card up")
                    .accessibilityLabel("Move card up")

                    Button {
                        move(1)
                    } label: {
                        Image(systemName: "arrow.down")
                    }
                    .disabled(index == count - 1)
                    .help("Move card down")
                    .accessibilityLabel("Move card down")

                    if !moveDestinations.isEmpty {
                        Menu {
                            ForEach(moveDestinations) { destination in
                                Button(destination.title) {
                                    moveToSection(destination.id)
                                }
                            }
                        } label: {
                            Image(systemName: "arrowshape.turn.up.right")
                        }
                        .help("Move card to another section")
                        .accessibilityLabel("Move card to another section")
                    }

                    Button(action: duplicate) {
                        Image(systemName: "plus.square.on.square")
                    }
                    .disabled(productCard.source != nil)
                    .help(
                        productCard.source == nil
                            ? "Duplicate this card in the product"
                            : "Return this card to its source instead of duplicating it"
                    )
                    .accessibilityLabel("Duplicate this card in the product")

                    Button(action: remove) {
                        Image(systemName: "xmark")
                    }
                    .help(
                        productCard.source == nil
                            ? "Remove card from product"
                            : "Return card to its source list"
                    )
                    .accessibilityLabel(
                        productCard.source == nil
                            ? "Remove card from product"
                            : "Return card to its source list"
                    )
                }
                Spacer(minLength: 4)
                Menu {
                    ForEach(ProductContentCard.RenderingHint.allCases) { hint in
                        Button {
                            updateRenderingHint(hint)
                        } label: {
                            Label(hint.title, systemImage: hint.symbolName)
                        }
                    }
                } label: {
                    Image(systemName: renderingHint.symbolName)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                .menuStyle(.borderlessButton)
                .help("Rendering style: \(renderingHint.title)")
                .accessibilityLabel("Rendering style: \(renderingHint.title)")
            }
            .frame(maxHeight: .infinity)
            .buttonStyle(.borderless)
        }
        .padding(compactLayout ? 7 : 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background, in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(.quaternary, lineWidth: 1)
        }
        .background {
            GeometryReader { geometry in
                Color.clear
                    .dropDestination(for: String.self) { values, location in
                        guard let value = values.first,
                              let cardID = ProductCardDragPayload.cardID(from: value) else {
                            return false
                        }
                        return dropCard(cardID, location.y >= geometry.size.height / 2)
                    }
            }
        }
        .draggable(ProductCardDragPayload.identifier(for: productCard.id))
    }
}
