import SwiftUI

struct PhotoImportView: View {
    static let windowID = "photo-import"

    @StateObject private var model = PhotoLibraryModel()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Import from Photos")
                    .font(.title2.weight(.semibold))
                Text("Select a folder to recognize text in its photos and nested folders.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Divider()

            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            if model.isImporting {
                Divider()
                HStack {
                    Spacer()
                    Button(model.isCancelling ? "Cancelling…" : "Cancel") {
                        model.cancelImport()
                    }
                    .disabled(model.isCancelling)
                }
            } else {
                Divider()
                HStack {
                    if let importError = model.importError {
                        Label(importError, systemImage: "exclamationmark.triangle")
                            .font(.callout)
                            .foregroundStyle(.red)
                            .lineLimit(2)
                    }
                    Spacer()
                    if model.completion != nil {
                        Button("Close") {
                            dismiss()
                        }
                        .keyboardShortcut(.defaultAction)
                    } else {
                        Button("Import") {
                            Task {
                                if await model.importSelectedFolder() {
                                    dismiss()
                                }
                            }
                        }
                        .keyboardShortcut(.defaultAction)
                        .disabled(model.selectedFolderID == nil || !isFolderListReady)
                    }
                }
            }
        }
        .padding(24)
        .task {
            await model.load()
        }
    }

    @ViewBuilder
    private var content: some View {
        if model.isImporting {
            importProgressContent
        } else if let completion = model.completion {
            importCompletionContent(completion)
        } else {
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
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Folders")
                                .font(.headline)
                            Spacer()
                            Text("\(folders.count)")
                                .foregroundStyle(.secondary)
                        }

                        List(folders, selection: $model.selectedFolderID) { folder in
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
                            .appListRow(isSelected: model.selectedFolderID == folder.id)
                            .tag(folder.id as String?)
                        }
                        .appListSurface()
                    }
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
    }

    private var importProgressContent: some View {
        VStack(spacing: 14) {
            Image(systemName: "text.viewfinder")
                .font(.system(size: 34))
                .foregroundStyle(Color.accentColor)
            Text("Reading text from photos")
                .font(.headline)
            if let progress = model.importProgress {
                if progress.downloadFraction != nil {
                    ProgressView(value: progress.fractionCompleted)
                        .frame(maxWidth: 360)
                } else {
                    ProgressView()
                        .frame(maxWidth: 360)
                }
                Text(progress.detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 400)
                Text("\(progress.completed) of \(progress.total) photos")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            if let importStartedAt = model.importStartedAt {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text("Elapsed \(Int(context.date.timeIntervalSince(importStartedAt))) sec")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .monospacedDigit()
                }
            }
            if model.isCancelling {
                Text("Stopping and saving completed photos…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func importCompletionContent(_ result: PhotoImportResult) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "checkmark.circle")
                .font(.system(size: 34))
                .foregroundStyle(result.failures.isEmpty ? Color.accentColor : .orange)
            Text(
                result.cancelled
                    ? "Import stopped"
                    : result.failures.isEmpty ? "Import complete" : "Import completed with errors"
            )
                .font(.headline)
            Text(
                "Processed \(result.processedCount) photos; indexed text from \(result.indexedCount); "
                    + "already indexed \(result.alreadyIndexedCount)."
            )
                .foregroundStyle(.secondary)
            if !result.failures.isEmpty {
                Text(result.failures.prefix(3).joined(separator: "\n"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .lineLimit(5)
                if result.failures.count > 3 {
                    Text("And \(result.failures.count - 3) more.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var isFolderListReady: Bool {
        if case .folders = model.state {
            return true
        }
        return false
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
