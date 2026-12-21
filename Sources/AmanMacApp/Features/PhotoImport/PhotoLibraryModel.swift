import Photos
import SwiftUI

extension Notification.Name {
    static let photoLibraryIndexDidChange = Notification.Name("photoLibraryIndexDidChange")
    static let photoSummaryConfigurationDidChange = Notification.Name("photoSummaryConfigurationDidChange")
    static let languageModelProviderDidChange = Notification.Name("languageModelProviderDidChange")
    static let coreAIModelConfigurationDidChange = Notification.Name("coreAIModelConfigurationDidChange")
    static let photoSummaryDidChange = Notification.Name("photoSummaryDidChange")
    static let knowledgeBaseDidChange = Notification.Name("knowledgeBaseDidChange")
    static let showLanguageModelSettings = Notification.Name("showLanguageModelSettings")
}

@MainActor
final class PhotoLibraryModel: ObservableObject {
    enum State {
        case loading
        case folders([PhotoFolderSummary])
        case denied
        case restricted
    }

    @Published private(set) var state: State = .loading
    @Published var selectedFolderID: String?
    @Published private(set) var importProgress: PhotoImportProgress?
    @Published private(set) var importStartedAt: Date?
    @Published private(set) var isImporting = false
    @Published private(set) var isCancelling = false
    @Published private(set) var importError: String?
    @Published private(set) var completion: PhotoImportResult?

    private var importTask: Task<PhotoImportResult, Error>?

    func load() async {
        state = .loading
        importError = nil
        completion = nil

        let currentStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        let status: PHAuthorizationStatus
        if currentStatus == .notDetermined {
            status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        } else {
            status = currentStatus
        }

        switch status {
        case .authorized, .limited:
            let folders = await Task.detached(priority: .userInitiated) {
                PhotoLibraryScanner.topLevelFolders()
            }.value
            state = .folders(folders)
            if !folders.contains(where: { $0.id == selectedFolderID }) {
                selectedFolderID = folders.first?.id
            }
        case .denied:
            state = .denied
        case .restricted:
            state = .restricted
        case .notDetermined:
            state = .denied
        @unknown default:
            state = .denied
        }
    }

    func importSelectedFolder() async -> Bool {
        guard let selectedFolderID else { return false }
        defer {
            NotificationCenter.default.post(name: .photoLibraryIndexDidChange, object: nil)
        }
        isImporting = true
        isCancelling = false
        importStartedAt = Date()
        importError = nil
        completion = nil
        defer {
            isImporting = false
            importStartedAt = nil
            isCancelling = false
            importTask = nil
        }
        let model = self

        do {
            let task = Task.detached(priority: .userInitiated) {
                try await PhotoLibraryImporter.importFolder(identifier: selectedFolderID) { progress in
                    Task { @MainActor in
                        model.importProgress = progress
                    }
                }
            }
            importTask = task
            let result = try await task.value
            completion = result
            if result.cancelled {
                return true
            }
            if result.failures.isEmpty {
                return true
            }
            return false
        } catch {
            importError = error.localizedDescription
            return false
        }
    }

    func cancelImport() {
        guard isImporting, !isCancelling else { return }
        isCancelling = true
        importTask?.cancel()
    }
}
