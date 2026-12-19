import AppKit
import Photos
import SwiftUI

struct PagePickerViewToggle: View {
    @Binding var showsPhotoPicker: Bool

    var body: some View {
        Picker("Pages view", selection: $showsPhotoPicker) {
            Image(systemName: "list.bullet")
                .tag(false)
            Image(systemName: "square.grid.2x2")
                .tag(true)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(width: 72)
        .help("Toggle between the page list and photo picker")
    }
}

struct PagePickerGrid: View {
    let pages: [OCRSearchDocument]
    let selectedPageID: String?
    let onSelect: (OCRSearchDocument) -> Void

    private let columns = [GridItem(.adaptive(minimum: 92, maximum: 150), spacing: 10)]

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
                ForEach(pages) { page in
                    let isSelected = selectedPageID == page.id
                    Button {
                        onSelect(page)
                    } label: {
                        PagePickerTile(page: page, isSelected: isSelected)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(page.summaryTitle ?? "Image \(page.albumPosition + 1)")
                    .accessibilityValue(isSelected ? "Selected" : "Not selected")
                }
            }
            .padding(12)
        }
    }
}

private struct PagePickerTile: View {
    let page: OCRSearchDocument
    let isSelected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            PagePickerThumbnail(page: page)
            Text(page.summaryTitle ?? "Image \(page.albumPosition + 1)")
                .font(.caption)
                .lineLimit(1)
            if page.summaryTitle != nil, let summaryText = page.summaryText {
                Text(summaryText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(6)
        .background(
            isSelected ? Color.accentColor.opacity(0.14) : Color.clear,
            in: RoundedRectangle(cornerRadius: 8)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(
                    isSelected ? Color.accentColor : Color.secondary.opacity(0.18),
                    lineWidth: isSelected ? 2 : 1
                )
        }
    }
}

private struct PagePickerThumbnail: View {
    let page: OCRSearchDocument

    @StateObject private var model = PagePickerThumbnailModel()

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.secondary.opacity(0.1)
                if let image = model.image {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .clipped()
                } else {
                    Image(systemName: "photo")
                        .font(.system(size: 24))
                        .foregroundStyle(.secondary)
                }
                if model.isLoading {
                    ProgressView()
                        .controlSize(.small)
                } else if model.errorMessage != nil {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .padding(5)
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .task(id: page.sourceAssetIdentifier) {
            model.load(assetIdentifier: page.sourceAssetIdentifier)
        }
        .onDisappear {
            model.cancel()
        }
    }
}

@MainActor
private final class PagePickerThumbnailModel: ObservableObject {
    @Published private(set) var image: NSImage?
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?

    private var requestID: PHImageRequestID?
    private var generation = 0

    func load(assetIdentifier: String) {
        cancel()
        generation += 1
        let currentGeneration = generation
        image = nil
        isLoading = true
        errorMessage = nil

        let assets = PHAsset.fetchAssets(withLocalIdentifiers: [assetIdentifier], options: nil)
        guard let asset = assets.firstObject else {
            isLoading = false
            errorMessage = "This photo is no longer available in Photos."
            return
        }

        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .opportunistic
        options.resizeMode = .fast

        requestID = PHImageManager.default().requestImage(
            for: asset,
            targetSize: CGSize(width: 320, height: 320),
            contentMode: .aspectFill,
            options: options
        ) { [weak self] image, info in
            let isDegraded = info?[PHImageResultIsDegradedKey] as? Bool == true
            Task { @MainActor [weak self] in
                guard let self, self.generation == currentGeneration else { return }
                if let image {
                    self.image = image
                }
                guard !isDegraded else { return }
                self.requestID = nil
                self.isLoading = false
                if let error = info?[PHImageErrorKey] as? Error {
                    self.errorMessage = error.localizedDescription
                } else if info?[PHImageCancelledKey] as? Bool == true {
                    self.errorMessage = "Photo loading was cancelled."
                } else if image == nil {
                    self.errorMessage = "Photos could not provide this image."
                }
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
