import SwiftUI

struct PhotoImportView: View {
    static let windowID = "photo-import"

    @StateObject private var model = PhotoLibraryModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Top-Level Folders")
                    .font(.title2.weight(.semibold))
                Text("Photo counts include images in nested folders and albums.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Divider()

            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(24)
        .task {
            await model.load()
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .loading:
            ProgressView("Requesting Photos access…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .folders(let folders):
            if folders.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "folder")
                        .font(.system(size: 32))
                        .foregroundStyle(.secondary)
                    Text("No top-level folders")
                        .font(.headline)
                    Text("Folders in your Photos library will appear here.")
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(folders) { folder in
                    HStack(spacing: 12) {
                        Label(folder.name, systemImage: "folder")
                            .lineLimit(1)
                        Spacer()
                        Text(folder.photoCount.formatted())
                            .monospacedDigit()
                        Text(folder.photoCount == 1 ? "Photo" : "Photos")
                            .foregroundStyle(.secondary)
                            .frame(width: 56, alignment: .leading)
                    }
                    .padding(.vertical, 3)
                }
                .listStyle(.inset)
            }
        case .denied:
            permissionMessage(
                title: "Photos access is off",
                message: "Allow Aman to access Photos in System Settings > Privacy & Security > Photos, then try again."
            )
        case .restricted:
            permissionMessage(
                title: "Photos access is restricted",
                message: "This Mac does not allow this app to access the Photos library."
            )
        }
    }

    private func permissionMessage(title: String, message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "lock.photo")
                .font(.system(size: 32))
                .foregroundStyle(.secondary)
            Text(title)
                .font(.headline)
            Text(message)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Try Again") {
                Task {
                    await model.load()
                }
            }
        }
        .frame(maxWidth: 380)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
