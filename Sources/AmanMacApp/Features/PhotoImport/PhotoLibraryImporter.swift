import AppKit
import Photos
import Vision

private struct PhotoWorkItem {
    let asset: PHAsset
    let imageName: String
    let hierarchy: [String]
    let hierarchyIdentifiers: [String]
    let albumPosition: Int
}

private final class PhotoRequestCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var requestID: PHImageRequestID?
    private var isCancelled = false

    func install(_ requestID: PHImageRequestID, manager: PHImageManager) {
        lock.lock()
        let shouldCancel = isCancelled
        if !shouldCancel {
            self.requestID = requestID
        }
        lock.unlock()

        if shouldCancel {
            manager.cancelImageRequest(requestID)
        }
    }

    func cancel(manager: PHImageManager) {
        lock.lock()
        isCancelled = true
        let requestID = self.requestID
        lock.unlock()

        if let requestID {
            manager.cancelImageRequest(requestID)
        }
    }
}

enum PhotoLibraryImporter {
    static func importFolder(
        identifier: String,
        progress: @escaping @Sendable (PhotoImportProgress) -> Void
    ) async throws -> PhotoImportResult {
        progress(PhotoImportProgress(
            completed: 0,
            total: 1,
            detail: "Preparing folder…",
            downloadFraction: nil
        ))

        let folderResult = PHCollectionList.fetchCollectionLists(
            withLocalIdentifiers: [identifier],
            options: nil
        )
        guard let rootFolder = folderResult.firstObject,
              rootFolder.collectionListType == .folder else {
            throw PhotoImportError.folderUnavailable
        }

        let workItems = workItems(
            in: rootFolder,
            hierarchy: [rootFolder.localizedTitle ?? "Untitled Folder"],
            hierarchyIdentifiers: [rootFolder.localIdentifier]
        )
        let store = try OCRIndexStore()
        var indexedCount = 0
        var alreadyIndexedCount = 0
        var failures: [String] = []
        var processedCount = 0

        for (index, item) in workItems.enumerated() {
            if Task.isCancelled {
                return importResult(
                    processedCount: processedCount,
                    indexedCount: indexedCount,
                    alreadyIndexedCount: alreadyIndexedCount,
                    failures: failures,
                    cancelled: true
                )
            }
            var itemFailed = false
            var operation = "loading image"
            var recognizedDocument: OCRSearchDocument?
            progress(PhotoImportProgress(
                completed: index,
                total: workItems.count,
                detail: "Waiting for Photos: \(item.imageName)",
                downloadFraction: nil
            ))

            guard let albumIdentifier = item.hierarchyIdentifiers.last else {
                throw PhotoImportError.folderUnavailable
            }
            let location = OCRSearchDocument(
                id: "\(item.asset.localIdentifier)|\(albumIdentifier)",
                sourceAssetIdentifier: item.asset.localIdentifier,
                imageName: item.imageName,
                hierarchy: item.hierarchy,
                hierarchyIdentifiers: item.hierarchyIdentifiers,
                albumPosition: item.albumPosition,
                archiveFields: ArchiveAlbumFields.parse(item.hierarchy.last ?? ""),
                text: "",
                textBlocks: [],
                importedAt: Date(),
                creationDate: item.asset.creationDate
            )
            if try store.containsProcessedImage(
                assetIdentifier: item.asset.localIdentifier,
                albumIdentifier: albumIdentifier
            ) {
                try store.refreshLocation(for: location)
                alreadyIndexedCount += 1
                processedCount += 1
                progress(PhotoImportProgress(
                    completed: index + 1,
                    total: workItems.count,
                    detail: "Already imported \(item.imageName)",
                    downloadFraction: nil
                ))
                continue
            }

            do {
                let image = try await requestImage(for: item.asset) { fraction in
                    progress(PhotoImportProgress(
                        completed: index,
                        total: workItems.count,
                        detail: "Downloading \(item.imageName)",
                        downloadFraction: fraction
                    ))
                }

                if Task.isCancelled {
                    return importResult(
                        processedCount: processedCount,
                        indexedCount: indexedCount,
                        alreadyIndexedCount: alreadyIndexedCount,
                        failures: failures,
                        cancelled: true
                    )
                }

                operation = "recognizing text"
                progress(PhotoImportProgress(
                    completed: index,
                    total: workItems.count,
                    detail: "Recognizing text in \(item.imageName)",
                    downloadFraction: nil
                ))
                let recognizedText = try recognizeText(in: image)
                recognizedDocument = OCRSearchDocument(
                    id: location.id,
                    sourceAssetIdentifier: location.sourceAssetIdentifier,
                    imageName: location.imageName,
                    hierarchy: location.hierarchy,
                    hierarchyIdentifiers: location.hierarchyIdentifiers,
                    albumPosition: location.albumPosition,
                    archiveFields: location.archiveFields,
                    text: recognizedText.text,
                    textBlocks: recognizedText.blocks,
                    importedAt: Date(),
                    creationDate: location.creationDate
                )
            } catch is CancellationError {
                return importResult(
                    processedCount: processedCount,
                    indexedCount: indexedCount,
                    alreadyIndexedCount: alreadyIndexedCount,
                    failures: failures,
                    cancelled: true
                )
            } catch {
                itemFailed = true
                let message = "\(item.hierarchy.joined(separator: " › ")) / \(item.imageName) (\(operation)): \(diagnostic(for: error))"
                failures.append(message)
                NSLog("Photos OCR skipped item: %@", message)
            }

            if let recognizedDocument {
                try store.upsert(recognizedDocument)
                if !recognizedDocument.text.isEmpty {
                    indexedCount += 1
                }
            }
            progress(PhotoImportProgress(
                completed: index + 1,
                total: workItems.count,
                detail: itemFailed
                    ? "Skipped \(item.imageName)"
                    : "Processed \(item.imageName)",
                downloadFraction: nil
            ))
            processedCount += 1

            if Task.isCancelled {
                return importResult(
                    processedCount: processedCount,
                    indexedCount: indexedCount,
                    alreadyIndexedCount: alreadyIndexedCount,
                    failures: failures,
                    cancelled: true
                )
            }
        }

        return importResult(
            processedCount: processedCount,
            indexedCount: indexedCount,
            alreadyIndexedCount: alreadyIndexedCount,
            failures: failures,
            cancelled: false
        )
    }

    private static func importResult(
        processedCount: Int,
        indexedCount: Int,
        alreadyIndexedCount: Int,
        failures: [String],
        cancelled: Bool
    ) -> PhotoImportResult {
        PhotoImportResult(
            processedCount: processedCount,
            indexedCount: indexedCount,
            alreadyIndexedCount: alreadyIndexedCount,
            failures: failures,
            cancelled: cancelled
        )
    }

    private static func workItems(
        in folder: PHCollectionList,
        hierarchy: [String],
        hierarchyIdentifiers: [String]
    ) -> [PhotoWorkItem] {
        PhotoLibraryScanner.collections(in: folder).flatMap { collection in
            if let album = collection as? PHAssetCollection,
               album.assetCollectionType == .album {
                let assets = PHAsset.fetchAssets(in: album, options: PhotoLibraryScanner.imageOptions())
                let albumPath = hierarchy + [album.localizedTitle ?? "Untitled Album"]
                let albumIdentifiers = hierarchyIdentifiers + [album.localIdentifier]
                var items: [PhotoWorkItem] = []
                assets.enumerateObjects { asset, albumPosition, _ in
                    let name = PHAssetResource.assetResources(for: asset).first?.originalFilename
                        ?? "Photo"
                    items.append(PhotoWorkItem(
                        asset: asset,
                        imageName: name,
                        hierarchy: albumPath,
                        hierarchyIdentifiers: albumIdentifiers,
                        albumPosition: albumPosition
                    ))
                }
                return items
            }

            if let nestedFolder = collection as? PHCollectionList,
               nestedFolder.collectionListType == .folder {
                return workItems(
                    in: nestedFolder,
                    hierarchy: hierarchy + [nestedFolder.localizedTitle ?? "Untitled Folder"],
                    hierarchyIdentifiers: hierarchyIdentifiers + [nestedFolder.localIdentifier]
                )
            }

            return []
        }
    }

    private static func requestImage(
        for asset: PHAsset,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> CGImage {
        let manager = PHImageManager.default()
        let cancellation = PhotoRequestCancellation()

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let options = PHImageRequestOptions()
                options.isNetworkAccessAllowed = true
                options.deliveryMode = .highQualityFormat
                options.resizeMode = .none
                options.progressHandler = { value, _, _, _ in
                    progress(min(1, max(0, value)))
                }

                let requestID = manager.requestImage(
                    for: asset,
                    targetSize: PHImageManagerMaximumSize,
                    contentMode: .aspectFit,
                    options: options
                ) { image, info in
                    if info?[PHImageResultIsDegradedKey] as? Bool == true {
                        return
                    }
                    if let error = info?[PHImageErrorKey] as? Error {
                        continuation.resume(throwing: error)
                    } else if info?[PHImageCancelledKey] as? Bool == true {
                        continuation.resume(throwing: CancellationError())
                    } else if let image,
                              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                        continuation.resume(returning: cgImage)
                    } else {
                        continuation.resume(throwing: PhotoImportError.imageUnavailable)
                    }
                }

                cancellation.install(requestID, manager: manager)
            }
        } onCancel: {
            cancellation.cancel(manager: manager)
        }
    }

    private static func recognizeText(in image: CGImage) throws -> (text: String, blocks: [OCRTextBlock]) {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true

        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try handler.perform([request])

        let blocks = (request.results ?? []).enumerated().compactMap { index, observation -> OCRTextBlock? in
            guard let text = observation.topCandidates(1).first?.string,
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return nil
            }
            let bounds = observation.boundingBox
            return OCRTextBlock(
                id: index,
                text: text,
                bounds: NormalizedBounds(
                    x: bounds.minX,
                    y: bounds.minY,
                    width: bounds.width,
                    height: bounds.height
                )
            )
        }
        return (blocks.map(\.text).joined(separator: "\n"), blocks)
    }

    private static func diagnostic(for error: Error) -> String {
        let error = error as NSError
        let reason = error.localizedFailureReason ?? error.localizedDescription
        return "\(reason) [\(error.domain), \(error.code)]"
    }
}

private enum PhotoImportError: LocalizedError {
    case folderUnavailable
    case imageUnavailable

    var errorDescription: String? {
        switch self {
        case .folderUnavailable:
            "The selected Photos folder is no longer available."
        case .imageUnavailable:
            "Photos could not provide image data for one of the selected items."
        }
    }
}
