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

struct PhotoDocumentDetailView: View {
    private enum PreviewTab: String, CaseIterable, Identifiable {
        case image = "Image"
        case text = "Text"
        case summary = "Summary"

        var id: String { rawValue }
    }

    let document: OCRSearchDocument
    let searchQuery: String

    @StateObject private var imageModel = PhotoAssetImageModel()
    @State private var selectedTab: PreviewTab = .image
    @AppStorage("ollamaSummarizationModel") private var selectedSummaryModel = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(document.imageName)
                    .font(.title3.weight(.semibold))
                    .lineLimit(1)
                Text(document.hierarchy.joined(separator: " › "))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                archiveAddress
                Text("Page \(document.albumPosition + 1)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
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
        .task(id: document.sourceAssetIdentifier) {
            await imageModel.load(assetIdentifier: document.sourceAssetIdentifier)
        }
        .onDisappear {
            imageModel.cancel()
        }
    }

    private var archiveAddress: some View {
        let fields = document.archiveFields
        return HStack(spacing: 12) {
            if let code = fields.code { Text("Code: \(code)") }
            if let series = fields.series { Text("Series: \(series)") }
            if let piece = fields.piece { Text("Piece: \(piece)") }
            if let item = fields.item { Text("Item: \(item)") }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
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
                                Rectangle().stroke(Color.yellow, lineWidth: 2)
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

    private var textPreview: some View {
        ScrollView {
            Text(document.text.isEmpty ? "No text was recognized in this photo." : document.text)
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
                    Text(document.summaryTitle ?? "Untitled page")
                        .font(.title2.weight(.semibold))
                    if let pageNumber = document.summaryPageNumber {
                        Text("Page \(pageNumber)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Text(document.summaryText ?? "")
                        .font(.body)
                        .textSelection(.enabled)
                } else {
                    Text("Summary pending")
                        .font(.headline)
                    Text(document.text.isEmpty ? "No OCR text is available for this image." : document.text)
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
        document.summaryModel == selectedSummaryModel
            && document.summaryPromptVersion == OCRIndexStore.summaryPromptVersion
            && document.summaryTitle != nil
            && document.summaryText != nil
    }

    private var matchingTextBlocks: [OCRTextBlock] {
        let terms = searchQuery
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map { String($0).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current) }
        guard !terms.isEmpty else { return [] }
        return document.textBlocks.filter { block in
            let text = block.text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            return terms.contains { text.contains($0) }
        }
    }
}
