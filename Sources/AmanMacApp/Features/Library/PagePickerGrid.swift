import AppKit
import Photos
import SwiftUI

enum PagePickerDetailLevel: String {
    case titleOnly
    case some
    case more

    var minimumTileWidth: CGFloat {
        switch self {
        case .titleOnly: 112
        case .some: 92
        case .more: 140
        }
    }

    var maximumTileWidth: CGFloat {
        switch self {
        case .titleOnly: 190
        case .some: 150
        case .more: 230
        }
    }

    var thumbnailSize: CGFloat {
        switch self {
        case .titleOnly: 400
        case .some: 320
        case .more: 500
        }
    }
}

private enum PagePickerToolbarMode: String, CaseIterable, Identifiable {
    case list
    case titleOnly
    case some
    case more

    var id: String { rawValue }

    var detailLevel: PagePickerDetailLevel? {
        switch self {
        case .list: nil
        case .titleOnly: .titleOnly
        case .some: .some
        case .more: .more
        }
    }

    var symbol: String {
        switch self {
        case .list: "list.bullet"
        case .titleOnly: "photo"
        case .some: "text.alignleft"
        case .more: "text.justify"
        }
    }

    var label: String {
        switch self {
        case .list: "List"
        case .titleOnly: "Image title only"
        case .some: "Some summary"
        case .more: "More summary"
        }
    }
}

struct PagePickerViewToggle: View {
    @Binding var showsPhotoPicker: Bool
    @Binding var detailLevel: PagePickerDetailLevel

    private var selection: Binding<PagePickerToolbarMode> {
        Binding(
            get: {
                guard showsPhotoPicker else { return .list }
                switch detailLevel {
                case .titleOnly: return .titleOnly
                case .some: return .some
                case .more: return .more
                }
            },
            set: { mode in
                showsPhotoPicker = mode != .list
                if let detailLevel = mode.detailLevel {
                    self.detailLevel = detailLevel
                }
            }
        )
    }

    var body: some View {
        Picker("Items view", selection: selection) {
            ForEach(PagePickerToolbarMode.allCases) { mode in
                Image(systemName: mode.symbol)
                    .accessibilityLabel(mode.label)
                    .help(mode.label)
                    .tag(mode)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(width: 136)
    }
}

struct PagePickerGrid: View {
    let pages: [OCRSearchDocument]
    let selectedPageID: String?
    let detailLevel: PagePickerDetailLevel
    let citedPageIDs: Set<String>
    let onOpenCitedPage: ((OCRSearchDocument) -> Void)?
    let onSelect: (OCRSearchDocument) -> Void

    @Environment(\.openWindow) private var openWindow
    @Environment(\.navigateToImagePage) private var navigateToImagePage
    @Environment(\.researchWorkspaceID) private var researchWorkspaceID
    @EnvironmentObject private var researchNotesCatalog: ResearchNotesCatalog
    @AppStorage(ImageDoubleClickBehavior.storageKey)
    private var imageDoubleClickBehavior = ImageDoubleClickBehavior.newWindow.rawValue

    init(
        pages: [OCRSearchDocument],
        selectedPageID: String?,
        detailLevel: PagePickerDetailLevel,
        citedPageIDs: Set<String> = [],
        onOpenCitedPage: ((OCRSearchDocument) -> Void)? = nil,
        onSelect: @escaping (OCRSearchDocument) -> Void
    ) {
        self.pages = pages
        self.selectedPageID = selectedPageID
        self.detailLevel = detailLevel
        self.citedPageIDs = citedPageIDs
        self.onOpenCitedPage = onOpenCitedPage
        self.onSelect = onSelect
    }

    private var columns: [GridItem] {
        [GridItem(.adaptive(
            minimum: detailLevel.minimumTileWidth,
            maximum: detailLevel.maximumTileWidth
        ), spacing: 10)]
    }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
                ForEach(pages) { page in
                    let isSelected = selectedPageID == page.id
                    let researchNote = researchWorkspaceID.flatMap {
                        researchNotesCatalog.noteContent(photoID: page.id, in: $0)
                    }
                    let hasResearchNote = researchNote != nil
                    let hasCitedPage = citedPageIDs.contains(page.id) && onOpenCitedPage != nil
                    ZStack(alignment: .topTrailing) {
                        Button {
                            onSelect(page)
                        } label: {
                            PagePickerTile(page: page, isSelected: isSelected, detailLevel: detailLevel)
                        }
                        .buttonStyle(.plain)
                        .simultaneousGesture(
                            TapGesture(count: 2).onEnded {
                                openPage(page)
                            }
                        )
                        .accessibilityLabel(page.summaryTitle ?? "Image \(page.albumPosition + 1)")
                        .accessibilityValue(isSelected ? "Selected" : "Not selected")

                        if hasResearchNote || hasCitedPage {
                            HStack(spacing: 4) {
                                if let researchNote {
                                    ResearchNoteBadge(noteContent: researchNote)
                                }
                                if let onOpenCitedPage, hasCitedPage {
                                    Button {
                                        onOpenCitedPage(page)
                                    } label: {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 12, weight: .bold))
                                            .foregroundStyle(.white)
                                            .frame(width: 26, height: 26)
                                            .background(Color.green.opacity(0.8), in: Circle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("Open cited item in Browse")
                                    .help("Open cited item in Browse")
                                }
                            }
                            .padding(10)
                        }
                    }
                }
            }
            .padding(12)
        }
    }

    private func openPage(_ page: OCRSearchDocument) {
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
}

private struct PagePickerTile: View {
    let page: OCRSearchDocument
    let isSelected: Bool
    let detailLevel: PagePickerDetailLevel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            PhotoAssetThumbnail(page: page, targetSize: detailLevel.thumbnailSize)
            Text(page.summaryTitle ?? "Image \(page.albumPosition + 1)")
                .font(.caption)
                .lineLimit(1)
            if detailLevel != .titleOnly,
               page.summaryTitle != nil,
               let summaryText = page.summaryText {
                Text(summaryText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(detailLevel == .some ? 2 : 8)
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

struct PhotoAssetThumbnail: View {
    let assetIdentifier: String
    let targetSize: CGFloat

    @StateObject private var model = PhotoAssetThumbnailModel()

    init(assetIdentifier: String, targetSize: CGFloat) {
        self.assetIdentifier = assetIdentifier
        self.targetSize = targetSize
    }

    init(page: OCRSearchDocument, targetSize: CGFloat) {
        self.init(assetIdentifier: page.sourceAssetIdentifier, targetSize: targetSize)
    }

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
        .task(id: "\(assetIdentifier)-\(Int(targetSize))") {
            model.load(assetIdentifier: assetIdentifier, targetSize: targetSize)
        }
        .onDisappear {
            model.cancel()
        }
    }
}

@MainActor
private final class PhotoAssetThumbnailModel: ObservableObject {
    @Published private(set) var image: NSImage?
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?

    private var requestID: PHImageRequestID?
    private var generation = 0

    func load(assetIdentifier: String, targetSize: CGFloat) {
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
            targetSize: CGSize(width: targetSize, height: targetSize),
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
