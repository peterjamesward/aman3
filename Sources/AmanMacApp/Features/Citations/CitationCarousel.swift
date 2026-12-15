import SwiftUI

struct CitationCarousel: View {
    @Environment(\.navigateToBrowsePage) private var navigateToBrowsePage

    let citations: [OllamaQuestionAnswer.CitedPage]
    let selectedCitationID: String?
    let onSelect: (String) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(citations) { citation in
                    Button {
                        onSelect(citation.id)
                        navigateToBrowsePage(citation.page)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(citation.title)
                                .font(.subheadline.weight(.medium))
                                .lineLimit(1)
                            Text(citation.page.hierarchy.joined(separator: " › "))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Label(citation.page.imageName, systemImage: "photo")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .padding(10)
                        .frame(width: 220, alignment: .leading)
                        .background(
                            selectedCitationID == citation.id ? Color.accentColor.opacity(0.12) : Color.clear,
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
    }
}
