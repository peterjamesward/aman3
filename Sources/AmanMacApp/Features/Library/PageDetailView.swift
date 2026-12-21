import AppKit
import Photos
import SwiftUI

enum PageDetailTab: String, CaseIterable, Identifiable {
    case image = "Image"
    case text = "Text"
    case summary = "Summary"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .image: "photo"
        case .text: "text.alignleft"
        case .summary: "doc.text"
        }
    }
}

struct PageDetailTabPicker: View {
    @Binding var selection: PageDetailTab

    var body: some View {
        Picker("Preview", selection: $selection) {
            ForEach(PageDetailTab.allCases) { tab in
                Image(systemName: tab.symbol)
                    .accessibilityLabel(tab.rawValue)
                    .help(tab.rawValue)
                    .tag(tab)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(width: 108)
    }
}

@MainActor
private final class PhotoAssetImageModel: ObservableObject {
    @Published private(set) var image: NSImage?
    @Published private(set) var isLoading = false
    @Published private(set) var downloadProgress: Double?
    @Published private(set) var errorMessage: String?

    private var requestID: PHImageRequestID?
    private var generation = 0

    func load(assetIdentifier: String) async {
        cancel()
        generation += 1
        let currentGeneration = generation
        isLoading = true
        errorMessage = nil
        downloadProgress = nil

        let assets = PHAsset.fetchAssets(withLocalIdentifiers: [assetIdentifier], options: nil)
        guard let asset = assets.firstObject else {
            isLoading = false
            errorMessage = "This photo is no longer available in Photos."
            return
        }

        let manager = PHImageManager.default()
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let options = PHImageRequestOptions()
                options.isNetworkAccessAllowed = true
                options.deliveryMode = .highQualityFormat
                options.resizeMode = .fast
                options.progressHandler = { [weak self] value, _, _, _ in
                    Task { @MainActor in
                        guard let self, self.generation == currentGeneration else { return }
                        self.downloadProgress = min(1, max(0, value))
                    }
                }

                let request = manager.requestImage(
                    for: asset,
                    targetSize: CGSize(width: 1800, height: 1800),
                    contentMode: .aspectFit,
                    options: options
                ) { [weak self] image, info in
                    if info?[PHImageResultIsDegradedKey] as? Bool == true { return }
                    Task { @MainActor in
                        guard let self, self.generation == currentGeneration else {
                            continuation.resume()
                            return
                        }
                        self.requestID = nil
                        self.isLoading = false
                        if let error = info?[PHImageErrorKey] as? Error {
                            self.errorMessage = error.localizedDescription
                        } else if info?[PHImageCancelledKey] as? Bool == true {
                            self.errorMessage = "Photo loading was cancelled."
                        } else if let image {
                            self.image = image
                        } else {
                            self.errorMessage = "Photos could not provide this image."
                        }
                        continuation.resume()
                    }
                }
                requestID = request
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.cancel()
            }
        }
    }

    func cancel() {
        generation += 1
        if let requestID {
            PHImageManager.default().cancelImageRequest(requestID)
            self.requestID = nil
        }
        isLoading = false
    }
}

struct PageDetailView: View {
    let page: OCRSearchDocument
    let searchQuery: String
    let showsPageContext: Bool
    let showsPreviewTabs: Bool
    let showsPreviewPicker: Bool
    let opensImageOnDoubleClick: Bool
    let onImageDoubleClick: (() -> Void)?

    @StateObject private var imageModel = PhotoAssetImageModel()
    @Environment(\.navigateToImagePage) private var navigateToImagePage
    @Environment(\.openWindow) private var openWindow
    @Environment(\.researchWorkspaceID) private var researchWorkspaceID
    @AppStorage("pageDetailTab") private var selectedTab: PageDetailTab = .image
    private let selectedTabBinding: Binding<PageDetailTab>?
    @State private var zoomScale: CGFloat = 1
    @State private var pinchStartScale: CGFloat = 1
    @State private var panOffset: CGSize = .zero
    @State private var dragStartOffset: CGSize = .zero
    @State private var imageNote = ""
    @State private var imageNoteDraft = ""
    @State private var isImageNoteEditorExpanded = false
    @State private var imageNoteSaveError: String?
    @State private var imageNoteSaveGeneration = 0
    @FocusState private var isImageNoteFieldFocused: Bool
    @AppStorage(ImageDoubleClickBehavior.storageKey)
    private var imageDoubleClickBehavior = ImageDoubleClickBehavior.newWindow.rawValue

    private let maximumZoomScale: CGFloat = 8

    init(
        page: OCRSearchDocument,
        searchQuery: String,
        showsPageContext: Bool = true,
        showsPreviewTabs: Bool = true,
        showsPreviewPicker: Bool = true,
        selectedTab: Binding<PageDetailTab>? = nil,
        opensImageOnDoubleClick: Bool = false,
        onImageDoubleClick: (() -> Void)? = nil
    ) {
        self.page = page
        self.searchQuery = searchQuery
        self.showsPageContext = showsPageContext
        self.showsPreviewTabs = showsPreviewTabs
        self.showsPreviewPicker = showsPreviewPicker
        self.opensImageOnDoubleClick = opensImageOnDoubleClick
        self.onImageDoubleClick = onImageDoubleClick
        selectedTabBinding = selectedTab
    }

    private var previewTabSelection: Binding<PageDetailTab> {
        selectedTabBinding ?? $selectedTab
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if showsPageContext {
                VStack(alignment: .leading, spacing: 6) {
                    Text(page.hierarchy.joined(separator: " › "))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    if hasCurrentSummary, let possibleAuthor = page.possibleAuthor {
                        LabeledContent("Possible author", value: possibleAuthor)
                            .font(.caption)
                    }
                }
            }

            if showsPageContext || (showsPreviewTabs && showsPreviewPicker) {
                Divider()
            }

            if showsPreviewTabs && showsPreviewPicker {
                Picker("Preview", selection: previewTabSelection) {
                    ForEach(PageDetailTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 360)
            }

            Group {
                if !showsPreviewTabs {
                    imagePreview
                } else {
                    switch previewTabSelection.wrappedValue {
                    case .image:
                        imagePreview
                    case .text:
                        textPreview
                    case .summary:
                        summaryPreview
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(20)
        .task(id: page.id) {
            imageNote = page.imageNote ?? ""
            imageNoteDraft = imageNote
            isImageNoteEditorExpanded = false
            await imageModel.load(assetIdentifier: page.sourceAssetIdentifier)
        }
        .onChange(of: page.sourceAssetIdentifier) { _ in
            resetImageTransform()
        }
        .onDisappear {
            imageModel.cancel()
        }
    }

    private var imagePreview: some View {
        GeometryReader { geometry in
            if let image = imageModel.image {
                let imageSize = image.size
                let scale = min(
                    geometry.size.width / max(imageSize.width, 1),
                    geometry.size.height / max(imageSize.height, 1)
                )
                let fittedSize = CGSize(
                    width: imageSize.width * scale,
                    height: imageSize.height * scale
                )
                let origin = CGPoint(
                    x: (geometry.size.width - fittedSize.width) / 2,
                    y: (geometry.size.height - fittedSize.height) / 2
                )

                ZStack {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(width: geometry.size.width, height: geometry.size.height)

                    ForEach(matchingTextBlocks) { block in
                        let bounds = block.bounds
                        Rectangle()
                            .fill(Color.yellow.opacity(0.24))
                            .overlay {
                                Rectangle().stroke(Color.yellow, lineWidth: 1)
                            }
                            .frame(
                                width: bounds.width * fittedSize.width,
                                height: bounds.height * fittedSize.height
                            )
                            .position(
                                x: origin.x + (bounds.x + bounds.width / 2) * fittedSize.width,
                                y: origin.y + (1 - bounds.y - bounds.height / 2) * fittedSize.height
                            )
                    }
                }
                .frame(width: geometry.size.width, height: geometry.size.height)
                .scaleEffect(zoomScale)
                .offset(panOffset)
                .frame(width: geometry.size.width, height: geometry.size.height)
                .contentShape(Rectangle())
                .simultaneousGesture(
                    MagnificationGesture()
                        .onChanged { magnification in
                            zoomScale = min(max(pinchStartScale * magnification, 1), maximumZoomScale)
                            if zoomScale == 1 {
                                panOffset = .zero
                                dragStartOffset = .zero
                            }
                        }
                        .onEnded { _ in
                            pinchStartScale = zoomScale
                        }
                )
                .simultaneousGesture(
                    DragGesture()
                        .onChanged { value in
                            guard zoomScale > 1 else { return }
                            panOffset = CGSize(
                                width: dragStartOffset.width + value.translation.width,
                                height: dragStartOffset.height + value.translation.height
                            )
                        }
                        .onEnded { _ in
                            dragStartOffset = panOffset
                        }
                )
                .clipped()
                .overlay(alignment: .topTrailing) {
                    zoomControls
                        .padding(12)
                }
                .overlay(alignment: .bottomLeading) {
                    imageNoteOverlay
                        .padding(12)
                }
                .contextMenu {
                    Button {
                        beginEditingImageNote()
                    } label: {
                        Label(
                            imageNote.isEmpty ? "Add note…" : "Edit note…",
                            systemImage: "note.text"
                        )
                    }
                    if !imageNote.isEmpty {
                        Button(role: .destructive) {
                            deleteImageNote()
                        } label: {
                            Label("Delete note", systemImage: "trash")
                        }
                    }
                }
                .simultaneousGesture(
                    TapGesture(count: 2)
                        .onEnded {
                            if let onImageDoubleClick {
                                onImageDoubleClick()
                                return
                            }
                            guard opensImageOnDoubleClick else { return }
                            openImageAccordingToPreference()
                        }
                )
            } else if imageModel.isLoading {
                VStack(spacing: 10) {
                    ProgressView(value: imageModel.downloadProgress)
                        .frame(maxWidth: 240)
                    Text(imageModel.downloadProgress == nil ? "Loading from Photos…" : "Downloading from Photos…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Text(imageModel.errorMessage ?? "Photo preview unavailable.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    @ViewBuilder
    private var imageNoteOverlay: some View {
        if isImageNoteEditorExpanded {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Label("Image note", systemImage: "note.text")
                        .font(.caption.weight(.semibold))
                    Spacer(minLength: 8)
                    Button {
                        deleteImageNote()
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.plain)
                    .help("Delete note")
                    .accessibilityLabel("Delete note")

                    Button {
                        collapseImageNoteEditor()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.plain)
                    .help("Collapse note")
                    .accessibilityLabel("Collapse note")
                }

                HStack(spacing: 8) {
                    TextField("Add a note…", text: $imageNoteDraft)
                        .submitLabel(.done)
                        .textFieldStyle(.plain)
                        .focused($isImageNoteFieldFocused)
                        .onSubmit(saveImageNote)
                    Button(action: saveImageNote) {
                        Image(systemName: "checkmark")
                    }
                    .buttonStyle(.plain)
                    .help("Save note")
                    .accessibilityLabel("Save note")
                }

                if let imageNoteSaveError {
                    Text(imageNoteSaveError)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(10)
            .frame(maxWidth: 360, alignment: .leading)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10))
        } else if !imageNote.isEmpty {
            Button {
                beginEditingImageNote()
            } label: {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "note.text")
                    Text(imageNote)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                .font(.caption)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 9))
            }
            .buttonStyle(.plain)
            .help("Click to expand and edit image note")
            .accessibilityLabel("Image note: \(imageNote). Click to expand.")
        }
    }

    private func beginEditingImageNote() {
        imageNoteDraft = imageNote
        imageNoteSaveError = nil
        isImageNoteEditorExpanded = true
        isImageNoteFieldFocused = true
    }

    private func collapseImageNoteEditor() {
        imageNoteDraft = imageNote
        imageNoteSaveError = nil
        isImageNoteEditorExpanded = false
        isImageNoteFieldFocused = false
    }

    private func saveImageNote() {
        let note = imageNoteDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        persistImageNote(note.isEmpty ? nil : note)
    }

    private func deleteImageNote() {
        persistImageNote(nil)
    }

    private func persistImageNote(_ note: String?) {
        imageNoteSaveGeneration += 1
        let generation = imageNoteSaveGeneration
        let pageID = page.id
        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    try OCRIndexStore().saveImageNote(note, forPhotoIdentifier: pageID)
                }.value
                guard generation == imageNoteSaveGeneration else { return }
                imageNote = note ?? ""
                imageNoteDraft = imageNote
                imageNoteSaveError = nil
                isImageNoteEditorExpanded = false
                isImageNoteFieldFocused = false
            } catch {
                guard generation == imageNoteSaveGeneration else { return }
                imageNoteSaveError = error.localizedDescription
            }
        }
    }

    private var zoomControls: some View {
        HStack(spacing: 4) {
            zoomButton("minus", label: "Zoom out") {
                setZoomScale(zoomScale / 1.25)
            }
            Text("\(Int((zoomScale * 100).rounded()))%")
                .font(.caption.monospacedDigit())
                .frame(minWidth: 42)
            zoomButton("plus", label: "Zoom in") {
                setZoomScale(zoomScale * 1.25)
            }
            zoomButton("arrow.up.left.and.arrow.down.right", label: "Fit image") {
                resetImageTransform()
            }
        }
        .padding(5)
        .background(.regularMaterial, in: Capsule())
    }

    private func zoomButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    private func setZoomScale(_ scale: CGFloat) {
        zoomScale = min(max(scale, 1), maximumZoomScale)
        pinchStartScale = zoomScale
        if zoomScale == 1 {
            panOffset = .zero
            dragStartOffset = .zero
        }
    }

    private func resetImageTransform() {
        zoomScale = 1
        pinchStartScale = 1
        panOffset = .zero
        dragStartOffset = .zero
    }

    private func openImageAccordingToPreference() {
        switch ImageDoubleClickBehavior(rawValue: imageDoubleClickBehavior) ?? .newWindow {
        case .inPlace:
            navigateToImagePage(page)
        case .newWindow:
            openWindow(
                id: ImageViewerWindow.windowID,
                value: ImageViewerRequest(pageID: page.id, researchID: researchWorkspaceID)
            )
        }
    }

    private var textPreview: some View {
        ScrollView {
            Text(page.text.isEmpty ? "No text was recognized in this photo." : page.text)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
        }
        .background(.regularMaterial)
    }

    private var summaryPreview: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if hasCurrentSummary {
                    Text(page.summaryTitle ?? "Untitled item")
                        .font(.title2.weight(.semibold))
                    Text(page.summaryText ?? "")
                        .font(.body)
                        .textSelection(.enabled)
                } else {
                    Text("Summary pending")
                        .font(.headline)
                    Text(page.text.isEmpty ? "No OCR text is available for this image." : page.text)
                        .font(.body)
                        .textSelection(.enabled)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
        }
        .background(.regularMaterial)
    }

    private var hasCurrentSummary: Bool {
        page.summaryModel == FoundationModelService.modelIdentifier
            && page.summaryPromptVersion == OCRIndexStore.summaryPromptVersion
            && page.summaryTitle != nil
            && page.summaryText != nil
    }

    private var matchingTextBlocks: [OCRTextBlock] {
        let terms = searchQuery
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map { String($0).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current) }
        guard !terms.isEmpty else { return [] }
        return page.textBlocks.filter { block in
            let text = block.text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            return terms.contains { text.contains($0) }
        }
    }
}
