import AppKit
import Photos
import SwiftUI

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
    private enum PreviewTab: String, CaseIterable, Identifiable {
        case image = "Image"
        case text = "Text"
        case summary = "Summary"

        var id: String { rawValue }
    }

    let page: OCRSearchDocument
    let searchQuery: String
    var showsPageContext = true

    @StateObject private var imageModel = PhotoAssetImageModel()
    @State private var selectedTab: PreviewTab = .image
    @State private var zoomScale: CGFloat = 1
    @State private var pinchStartScale: CGFloat = 1
    @State private var panOffset: CGSize = .zero
    @State private var dragStartOffset: CGSize = .zero
    @AppStorage("ollamaSummarizationModel")
    private var selectedSummaryModel = OllamaModel.preferredSummarizationModelName

    private let maximumZoomScale: CGFloat = 8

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

            Divider()

            Picker("Preview", selection: $selectedTab) {
                ForEach(PreviewTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 360)

            Group {
                switch selectedTab {
                case .image:
                    imagePreview
                case .text:
                    textPreview
                case .summary:
                    summaryPreview
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(20)
        .task(id: page.sourceAssetIdentifier) {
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
                    Text(page.summaryTitle ?? "Untitled page")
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
        page.summaryModel == selectedSummaryModel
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
