import Photos
import SwiftUI

@MainActor
final class PhotoLibraryModel: ObservableObject {
    enum State {
        case loading
        case folders([PhotoFolderSummary])
        case denied
        case restricted
    }

    @Published private(set) var state: State = .loading

    func load() async {
        state = .loading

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
}
