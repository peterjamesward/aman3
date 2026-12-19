import SwiftUI

private struct BrowseColumnResizeHandle: View {
    @Binding var width: CGFloat
    @State private var startingWidth: CGFloat?

    private let minimumWidth: CGFloat = 150

    var body: some View {
        Rectangle()
            .fill(Color.secondary.opacity(0.25))
            .frame(width: 5)
            .overlay {
                Rectangle()
                    .fill(Color.secondary.opacity(0.4))
                    .frame(width: 1)
            }
            .contentShape(Rectangle())
            .frame(maxHeight: .infinity)
            .gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { value in
                        let initialWidth = startingWidth ?? width
                        if startingWidth == nil {
                            startingWidth = initialWidth
                        }
                        width = max(minimumWidth, initialWidth + value.translation.width)
                    }
                    .onEnded { _ in
                        startingWidth = nil
                    }
            )
            .help("Drag to resize column")
            .accessibilityLabel("Resize column")
            .accessibilityValue("\(Int(width)) points")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment:
                    width += 20
                case .decrement:
                    width = max(minimumWidth, width - 20)
                @unknown default:
                    break
                }
            }
    }
}

struct BrowseView: View {
    private enum HierarchyLayout: Equatable {
        case tree
        case columns
    }

    private var hasSearchQuery: Bool {
        !model.activeSearchQuery.isEmpty
    }

    @StateObject private var model = LibraryBrowserModel()
    @Environment(\.updateOpenContentCard) private var updateOpenContentCard
    @State private var hierarchyLayout = HierarchyLayout.tree
    @State private var hierarchyColumnWidths: [Int: CGFloat] = [:]
    @State private var lastOpenedCardRouteID: UUID?
    @Binding var searchQuery: String
    @Binding var searchRequestID: Int
    @Binding var searchTermMode: SearchTermMode
    @Binding var cardToOpen: ContentCardRoute?
    @AppStorage("showInnerFolders") private var showInnerFolders = true
    @AppStorage("browsePagesPhotoPicker") private var showsPhotoPicker = false
    @AppStorage("browsePagesPhotoPickerDetail") private var photoPickerDetail: PagePickerDetailLevel = .some
    @AppStorage("ollamaSummarizationModel")
    private var selectedSummaryModel = OllamaModel.preferredSummarizationModelName

    private var hierarchyForDisplay: [BrowseNode] {
        model.hierarchyForDisplay(showInnerFolders: showInnerFolders)
    }

    private var albumPrefixBinding: Binding<String> {
        Binding(
            get: { model.albumPrefixFilter },
            set: { model.updateAlbumPrefixFilter($0, showInnerFolders: showInnerFolders) }
        )
    }

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    paneHeader("Folders and Albums", showsHierarchyLayoutToggle: true)
                    Divider()
                    if model.isLoading && model.hierarchy.isEmpty {
                        ProgressView("Loading index…")
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if let searchErrorMessage = model.searchErrorMessage {
                        emptyMessage("Search failed", detail: searchErrorMessage)
                    } else if hierarchyForDisplay.isEmpty && model.hasAlbumPrefixFilter {
                        emptyMessage(
                            "No matching albums",
                            detail: hasSearchQuery
                                ? "Try a different search term or album prefix."
                                : "Try a different album prefix."
                        )
                    } else if hierarchyForDisplay.isEmpty && !hasSearchQuery {
                        emptyMessage("No imported photos", detail: "Import a Photos folder to browse its hierarchy.")
                    } else if hierarchyForDisplay.isEmpty {
                        emptyMessage("No matching pages", detail: "Try a different search term.")
                    } else if hierarchyLayout == .columns {
                        hierarchyColumnView
                    } else {
                        List(selection: $model.selectedCollectionID) {
                            OutlineGroup(hierarchyForDisplay, children: \.children) { node in
                                hierarchyNodeLabel(node)
                                    .appListRow(isSelected: model.selectedCollectionID == node.id)
                                    .tag(node.id as String?)
                            }
                        }
                        .appListSurface()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                Divider()

                photoList
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(minWidth: 420, idealWidth: 700, maxWidth: .infinity, maxHeight: .infinity)

            if let photo = model.selectedPhoto {
                ContentCardView(card: .browse(photo)) {
                    PageDetailView(
                        page: photo,
                        searchQuery: model.activeSearchQuery,
                        showsPageContext: false
                    )
                }
                    .frame(minWidth: 310, idealWidth: 500, maxWidth: .infinity, maxHeight: .infinity)
            } else {
                emptyMessage(
                    model.errorMessage == nil && model.searchErrorMessage == nil
                        ? "Select a page"
                        : "Could not load the index",
                    detail: model.errorMessage ?? model.searchErrorMessage
                        ?? "Choose a folder or album, then select a page to view it."
                )
                .frame(minWidth: 310, idealWidth: 500, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onChange(of: model.selectedCollectionID) { collectionID in
            Task {
                await model.loadPhotos(in: collectionID, model: selectedSummaryModel)
            }
        }
        .onChange(of: showInnerFolders) { showInnerFolders in
            model.updateInnerFolderVisibility(showInnerFolders: showInnerFolders)
        }
        .onChange(of: searchQuery) { query in
            if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                model.searchPages("", matching: searchTermMode)
            }
        }
        .onChange(of: searchRequestID) { _ in
            model.searchPages(searchQuery, matching: searchTermMode)
        }
        .onChange(of: searchTermMode) { termMode in
            if !model.activeSearchQuery.isEmpty {
                model.searchPages(model.activeSearchQuery, matching: termMode)
            }
        }
        .onAppear {
            if let photo = model.selectedPhoto {
                updateOpenContentCard(.browse, .browse(photo))
            }
            restoreCardRoute()
        }
        .onChange(of: model.selectedPhotoID) { _ in
            updateOpenContentCard(.browse, model.selectedPhoto.map(ContentCard.browse))
        }
        .onChange(of: cardToOpen?.id) { _ in restoreCardRoute() }
        .onReceive(NotificationCenter.default.publisher(for: .photoLibraryIndexDidChange)) { _ in
            Task {
                await model.refresh(model: selectedSummaryModel)
                if !model.activeSearchQuery.isEmpty {
                    model.searchPages(model.activeSearchQuery, matching: model.activeSearchTermMode)
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .photoSummaryDidChange)) { _ in
            Task {
                await model.refresh(model: selectedSummaryModel)
                if !model.activeSearchQuery.isEmpty {
                    model.searchPages(model.activeSearchQuery, matching: model.activeSearchTermMode)
                }
            }
        }
        .onChange(of: selectedSummaryModel) { _ in
            Task {
                await model.refresh(model: selectedSummaryModel)
            }
        }
        .task {
            await model.loadHierarchy()
        }
    }

    private func restoreCardRoute() {
        guard let route = cardToOpen,
              route.id != lastOpenedCardRouteID,
              route.card.origin == .browse,
              let pageID = route.card.routeSourceIdentifier else { return }
        lastOpenedCardRouteID = route.id
        updateOpenContentCard(.browse, route.card)
        searchQuery = ""
        Task {
            await model.showPage(withID: pageID)
        }
    }

    private var photoList: some View {
        HSplitView {
            VStack(spacing: 0) {
                HStack {
                    Text("Album Summary")
                        .font(.headline)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                Divider()

                if model.isAlbumSummaryLoading {
                    ProgressView("Loading album summary…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let summary = model.albumSummary {
                    ScrollView {
                        Text(summary)
                            .font(.callout)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                    }
                } else if let errorMessage = model.errorMessage {
                    emptyMessage("Could not load album summary", detail: errorMessage)
                } else if model.selectedAlbumName == nil {
                    emptyMessage("Select an album", detail: "Album summaries appear here when an album is selected.")
                } else {
                    emptyMessage(
                        "Summary pending",
                        detail: "The album summary is generated after its pages have been summarized."
                    )
                }
            }
            .frame(minWidth: 180, maxWidth: .infinity, maxHeight: .infinity)

            VStack(spacing: 0) {
                HStack {
                    Text("Pages")
                        .font(.headline)
                    Spacer()
                    PagePickerViewToggle(
                        showsPhotoPicker: $showsPhotoPicker,
                        detailLevel: $photoPickerDetail
                    )
                    Text("\(model.visiblePages.count)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                Divider()

                if model.visiblePages.isEmpty {
                    if let searchErrorMessage = model.searchErrorMessage {
                        emptyMessage("Search failed", detail: searchErrorMessage)
                    } else if let errorMessage = model.errorMessage {
                        emptyMessage("Could not load pages", detail: errorMessage)
                    } else {
                        emptyMessage(
                            hasSearchQuery || model.hasAlbumPrefixFilter
                                ? "No matching pages"
                                : "No pages in this selection",
                            detail: hasSearchQuery && model.hasAlbumPrefixFilter
                                ? "Try a different search term or album prefix."
                                : hasSearchQuery
                                    ? "Try a different search term."
                                    : model.hasAlbumPrefixFilter
                                        ? "Try a different album prefix."
                                        : "Select an album or folder containing pages."
                        )
                    }
                } else if showsPhotoPicker {
                    PagePickerGrid(
                        pages: model.visiblePages,
                        selectedPageID: model.selectedPhotoID,
                        detailLevel: photoPickerDetail
                    ) { page in
                        model.selectedPhotoID = page.id
                    }
                } else {
                    List(selection: $model.selectedPhotoID) {
                        ForEach(model.visiblePages) { photo in
                            PhotoListRow(page: photo)
                                .appListRow(isSelected: model.selectedPhotoID == photo.id)
                                .tag(photo.id as String?)
                        }
                    }
                    .appListSurface()
                }
            }
            .frame(minWidth: 180, maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func paneHeader(_ title: String, showsHierarchyLayoutToggle: Bool = false) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.headline)
                .lineLimit(1)
            if showsHierarchyLayoutToggle {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Filter albums by prefix", text: albumPrefixBinding)
                        .textFieldStyle(.plain)
                        .accessibilityLabel("Filter albums by prefix")
                    if !model.albumPrefixFilter.isEmpty {
                        Button {
                            model.updateAlbumPrefixFilter("", showInnerFolders: showInnerFolders)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Clear album prefix filter")
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity)
                .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 7))
            } else {
                Spacer()
            }
            if showsHierarchyLayoutToggle {
                hierarchyLayoutButton(
                    .tree,
                    symbol: "list.bullet.indent",
                    label: "Tree view"
                )
                hierarchyLayoutButton(
                    .columns,
                    symbol: "rectangle.split.3x1",
                    label: "Column view"
                )
            }
            if model.isLoading || model.isSearching {
                ProgressView()
                    .controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var hierarchyColumnView: some View {
        let columns = model.hierarchyColumns(for: hierarchyForDisplay)
        return GeometryReader { geometry in
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(Array(columns.enumerated()), id: \.offset) { column, nodes in
                        List {
                            ForEach(nodes) { node in
                                Button {
                                    model.selectedCollectionID = node.id
                                } label: {
                                    hierarchyNodeLabel(node)
                                        .appListRow(isSelected: model.isOnSelectedHierarchyPath(
                                            node.id,
                                            in: hierarchyForDisplay
                                        ))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .appListSurface()
                        .frame(width: hierarchyColumnWidth(
                            at: column,
                            count: columns.count,
                            availableWidth: geometry.size.width
                        ))
                        .frame(maxHeight: .infinity)

                        if column < columns.count - 1 {
                            BrowseColumnResizeHandle(
                                width: hierarchyColumnWidthBinding(at: column)
                            )
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func hierarchyColumnWidth(
        at index: Int,
        count: Int,
        availableWidth: CGFloat
    ) -> CGFloat {
        let defaultWidth: CGFloat = 230
        guard index == count - 1 else {
            return hierarchyColumnWidths[index] ?? defaultWidth
        }

        let precedingWidth = (0..<index).reduce(CGFloat.zero) { total, precedingIndex in
            total + (hierarchyColumnWidths[precedingIndex] ?? defaultWidth)
        }
        let dividerWidth: CGFloat = 5
        let dividerCount = CGFloat(max(0, count - 1))
        return max(defaultWidth, availableWidth - precedingWidth - dividerWidth * dividerCount)
    }

    private func hierarchyColumnWidthBinding(at index: Int) -> Binding<CGFloat> {
        Binding(
            get: { hierarchyColumnWidths[index] ?? 230 },
            set: { hierarchyColumnWidths[index] = $0 }
        )
    }

    private func hierarchyLayoutButton(
        _ layout: HierarchyLayout,
        symbol: String,
        label: String
    ) -> some View {
        Button {
            hierarchyLayout = layout
        } label: {
            Image(systemName: symbol)
                .foregroundStyle(hierarchyLayout == layout ? Color.accentColor : Color.secondary)
                .padding(5)
                .background {
                    if hierarchyLayout == layout {
                        RoundedRectangle(cornerRadius: 5)
                            .fill(Color.accentColor.opacity(0.12))
                    }
                }
        }
        .buttonStyle(.borderless)
        .help(label)
        .accessibilityLabel(label)
    }

    private func hierarchyNodeLabel(_ node: BrowseNode) -> some View {
        Label {
            HStack {
                Text(node.name)
                    .lineLimit(1)
                Spacer()
                Text(node.photoCount.formatted())
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        } icon: {
            Image(systemName: node.kind == .folder ? "folder" : "rectangle.stack")
        }
    }

    private func emptyMessage(_ title: String, detail: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "folder")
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

struct PhotoListRow: View {
    let page: OCRSearchDocument
    @Environment(\.navigateToBrowsePage) private var navigateToBrowsePage
    var isCited = false
    var previewSearchQuery = ""
    var contentCard: ContentCard?
    @AppStorage("ollamaSummarizationModel")
    private var selectedSummaryModel = OllamaModel.preferredSummarizationModelName
    @State private var isCitationBadgeHovered = false
    @State private var isPreviewHovered = false
    @State private var isPreviewPresented = false
    @State private var previewDismissTask: Task<Void, Never>?

    var body: some View {
        Group {
            if let contentCard {
                ContentCardView(card: contentCard) {
                    rowContent
                }
            } else {
                rowContent
            }
        }
        .onDisappear {
            previewDismissTask?.cancel()
        }
    }

    private var rowContent: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 5) {
                if let contentCard {
                    Text(contentCard.content)
                        .font(.callout)
                        .lineLimit(3)
                } else {
                    Text(hasCurrentSummary ? page.summaryTitle ?? "Untitled page" : "Image \(page.albumPosition + 1)")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                }
                if contentCard == nil, hasCurrentSummary {
                    Text(page.summaryText ?? "")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                } else if contentCard == nil {
                    if !page.text.isEmpty {
                        Text(page.text)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    } else {
                        Text("No text recognized")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if isCited {
                Button {
                    navigateToBrowsePage(page)
                } label: {
                    Image(systemName: "checkmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(Color.green.opacity(0.75), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open cited page in Browse")
                .help("Open cited page in Browse")
                .onHover { hovering in
                    isCitationBadgeHovered = hovering
                    if hovering {
                        previewDismissTask?.cancel()
                        isPreviewPresented = true
                    } else {
                        schedulePreviewDismissal()
                    }
                }
                .popover(isPresented: $isPreviewPresented, arrowEdge: .trailing) {
                    PageDetailView(page: page, searchQuery: previewSearchQuery)
                        .frame(width: 520, height: 420)
                        .onHover { hovering in
                            isPreviewHovered = hovering
                            if hovering {
                                previewDismissTask?.cancel()
                            } else {
                                schedulePreviewDismissal()
                            }
                        }
                }
            }
        }
        .contentShape(Rectangle())
    }

    private func schedulePreviewDismissal() {
        previewDismissTask?.cancel()
        previewDismissTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled, !isCitationBadgeHovered, !isPreviewHovered else { return }
            isPreviewPresented = false
        }
    }

    private var hasCurrentSummary: Bool {
        page.summaryModel == selectedSummaryModel
            && page.summaryPromptVersion == OCRIndexStore.summaryPromptVersion
            && page.summaryTitle != nil
            && page.summaryText != nil
    }
}
