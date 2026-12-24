import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension ProductView {
    var availableContentCards: [ContentCard] {
        let assignedIDs = Set(model.contentCards.map(\.card.id))
        return sourceContentCards.filter { !assignedIDs.contains($0.id) }
    }

    var consolidatedMarkdown: String {
        model.consolidatedMarkdown(
            citationLocality: citationLocality,
            citationDetailLevel: citationDetailLevel
        )
    }

    var availableResearchNotes: [ResearchNote] {
        let assignedIDs = Set(
            model.contentCards
                .filter { $0.card.origin == .researchNote }
                .compactMap { $0.card.sourceIdentifier }
        )
        return model.researchNotes.filter {
            !assignedIDs.contains($0.id)
                && !$0.markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    var previewPane: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Preview")
                    .font(.headline)
                Spacer()
                Picker("Citation locality", selection: $citationLocality) {
                    ForEach(ProductCitationLocality.allCases) { locality in
                        Text(locality.title).tag(locality)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .accessibilityLabel("Citation locality")
                Picker("Citation details", selection: $citationDetailLevel) {
                    ForEach(ProductCitationDetailLevel.allCases) { detail in
                        Text(detail.title).tag(detail)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .accessibilityLabel("Citation detail level")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, compactLayout ? 6 : 10)

            Divider()

            if consolidatedMarkdown.isEmpty {
                Text("The preview will appear here.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    MarkdownAnswerView(markdown: consolidatedMarkdown)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(14)
                }
                .markdownOutputSurface()
            }
        }
    }

    var researchNotesPane: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Research Notes")
                    .font(.headline)
                Spacer()
                Text(availableResearchNotes.count.formatted())
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Picker("Research Notes display", selection: $researchNotesLayout) {
                    Image(systemName: "list.bullet")
                        .help("List view")
                        .tag(ResearchNotesLayout.list)
                    Image(systemName: "square.grid.2x2")
                        .help("Grid view")
                        .tag(ResearchNotesLayout.grid)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
                .accessibilityLabel("Research Notes display")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, compactLayout ? 6 : 10)
            Divider()

            if model.isLoadingResearchNotes {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error = model.researchNotesError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
                    .padding(14)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else if availableResearchNotes.isEmpty {
                Text("No available research notes. Drag notes here to return them.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(20)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    switch researchNotesLayout {
                    case .list:
                        LazyVStack(alignment: .leading, spacing: compactLayout ? 6 : 10) {
                            ForEach(availableResearchNotes) { note in
                                researchNoteRow(note)
                            }
                        }
                        .padding(compactLayout ? 8 : 14)
                    case .grid:
                        LazyVGrid(
                            columns: [
                                GridItem(
                                    .adaptive(minimum: compactLayout ? 160 : 210),
                                    spacing: compactLayout ? 8 : 12
                                )
                            ],
                            alignment: .leading,
                            spacing: compactLayout ? 8 : 12
                        ) {
                            ForEach(availableResearchNotes) { note in
                                researchNoteRow(note)
                            }
                        }
                        .padding(compactLayout ? 8 : 14)
                    }
                }
            }
        }
        .dropDestination(for: String.self) { values, _ in
            returnToSourceList(values, source: .researchNotes)
        }
    }

    var contentCardsPane: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Content Cards")
                    .font(.headline)
                Spacer()
                Text(availableContentCards.count.formatted())
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Picker("Content Cards display", selection: $contentCardsLayout) {
                    Image(systemName: "list.bullet")
                        .help("List view")
                        .tag(ContentCardsLayout.list)
                    Image(systemName: "square.grid.2x2")
                        .help("Grid view")
                        .tag(ContentCardsLayout.grid)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
                .accessibilityLabel("Content Cards display")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, compactLayout ? 6 : 10)
            Divider()

            if !sourceContentCardsErrors.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(sourceContentCardsErrors, id: \.self) { error in
                        Label(error, systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(compactLayout ? 8 : 12)
            }

            if availableContentCards.isEmpty {
                Text("No saved Content Cards. Save cards from other views or drag them here to return them.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(20)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    switch contentCardsLayout {
                    case .list:
                        LazyVStack(alignment: .leading, spacing: compactLayout ? 6 : 10) {
                            ForEach(availableContentCards) { card in
                                contentCardRow(card)
                            }
                        }
                        .padding(compactLayout ? 8 : 14)
                    case .grid:
                        LazyVGrid(
                            columns: [
                                GridItem(
                                    .adaptive(minimum: compactLayout ? 150 : 190),
                                    spacing: compactLayout ? 8 : 12
                                )
                            ],
                            alignment: .leading,
                            spacing: compactLayout ? 8 : 12
                        ) {
                            ForEach(availableContentCards) { card in
                                contentCardRow(card)
                            }
                        }
                        .padding(compactLayout ? 8 : 14)
                    }
                }
            }
        }
        .dropDestination(for: String.self) { values, _ in
            returnToSourceList(values, source: .contentCards)
        }
        .confirmationDialog(
            "Delete saved Content Card?",
            isPresented: Binding(
                get: { pendingContentCardDeletion != nil },
                set: { if !$0 { pendingContentCardDeletion = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let pendingContentCardDeletion {
                    consumeContentCard(pendingContentCardDeletion)
                }
                pendingContentCardDeletion = nil
            }
            Button("Cancel", role: .cancel) {
                pendingContentCardDeletion = nil
            }
        } message: {
            Text(
                pendingContentCardDeletion.map {
                    "'\($0.title)' will be removed from Saved Content Cards."
                } ?? "This removes the card from Saved Content Cards."
            )
        }
    }

    func researchNoteRow(_ note: ResearchNote) -> some View {
        let card = ContentCard.researchNote(note)
        let assetIdentifier = model.researchNoteAssetIdentifier(note)
        return Group {
            if researchNotesLayout == .list {
                HStack(alignment: .top, spacing: compactLayout ? 8 : 12) {
                    researchNoteThumbnail(assetIdentifier: assetIdentifier, size: compactLayout ? 48 : 64)
                    researchNoteSummary(note)
                }
            } else {
                VStack(alignment: .leading, spacing: compactLayout ? 6 : 9) {
                    HStack {
                        researchNoteThumbnail(assetIdentifier: assetIdentifier, size: compactLayout ? 54 : 68)
                        Spacer(minLength: 0)
                    }
                    researchNoteSummary(note)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(compactLayout ? 8 : 10)
        .background(.background, in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(.quaternary, lineWidth: 1)
        }
        .draggable(ProductSourceDragItem(card: card, source: .researchNotes))
        .onTapGesture(count: 2) {
            openResearchNote(note)
        }
        .help("Double-click to open the image and note, or drag into Product Structure")
    }

    func researchNoteSummary(_ note: ResearchNote) -> some View {
        VStack(alignment: .leading, spacing: compactLayout ? 3 : 5) {
            Text(model.researchNoteTitle(note))
                .font(.headline)
                .lineLimit(2)
            Text(note.markdown)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(compactLayout ? 2 : 5)
            Text("Updated \(note.updatedAt.formatted(date: .abbreviated, time: .shortened))")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    func researchNoteThumbnail(assetIdentifier: String?, size: CGFloat) -> some View {
        if let assetIdentifier, !assetIdentifier.isEmpty {
            PhotoAssetThumbnail(assetIdentifier: assetIdentifier, targetSize: max(160, size * 2))
                .frame(width: size, height: size)
        } else {
            Image(systemName: "photo")
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(width: size, height: size)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
        }
    }

    func contentCardRow(_ card: ContentCard) -> some View {
        let preview = card.displayContent.isEmpty
            ? (card.pastedImagePNGData == nil ? "No text preview" : "Pasted image")
            : card.displayContent
        return VStack(alignment: .leading, spacing: compactLayout ? 3 : 6) {
            HStack(alignment: .top, spacing: 6) {
                Text(card.title)
                    .font(.headline)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Button {
                    pendingContentCardDeletion = card
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Delete saved Content Card")
                .accessibilityLabel("Delete \(card.title)")
            }
            if !card.context.isEmpty {
                Text(card.context)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(compactLayout ? 1 : 2)
            }
            Text(preview)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(compactLayout ? 3 : 5)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(compactLayout ? 8 : 11)
        .background(.background, in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(.quaternary, lineWidth: 1)
        }
        .draggable(ProductSourceDragItem(card: card, source: .contentCards))
        .onTapGesture(count: 2) {
            navigateToContentCard(card)
        }
        .help("Double-click to open the source, or drag into Product Structure")
    }
}
