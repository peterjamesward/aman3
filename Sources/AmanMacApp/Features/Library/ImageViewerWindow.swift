import SwiftUI

struct ImageViewerRequest: Codable, Hashable, Sendable {
    let pageID: String
    let researchID: UUID?
    let opensResearchNote: Bool

    init(pageID: String, researchID: UUID?, opensResearchNote: Bool = false) {
        self.pageID = pageID
        self.researchID = researchID
        self.opensResearchNote = opensResearchNote
    }

    private enum CodingKeys: String, CodingKey {
        case pageID
        case researchID
        case opensResearchNote
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        pageID = try container.decode(String.self, forKey: .pageID)
        researchID = try container.decodeIfPresent(UUID.self, forKey: .researchID)
        opensResearchNote = try container.decodeIfPresent(Bool.self, forKey: .opensResearchNote) ?? false
    }
}

@MainActor
private final class ImageViewerWindowModel: ObservableObject {
    @Published private(set) var page: OCRSearchDocument?
    @Published private(set) var errorMessage: String?

    func loadPage(withID pageID: String) async {
        page = nil
        errorMessage = nil

        do {
            let page = try await Task.detached(priority: .userInitiated) {
                try OCRIndexStore().photo(withIdentifier: pageID)
            }.value
            guard !Task.isCancelled else { return }
            guard let page else {
                errorMessage = "This image is no longer available in the archive."
                return
            }
            self.page = page
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
    }
}

struct ImageViewerWindow: View {
    static let windowID = "ImageViewerWindow"

    @Binding var request: ImageViewerRequest?
    var showsWindowTitle = true
    @StateObject private var model = ImageViewerWindowModel()
    @StateObject private var researchNoteModel = ResearchNoteEditorModel()
    @EnvironmentObject private var researchNotesCatalog: ResearchNotesCatalog
    @Environment(\.dismiss) private var dismiss
    @Environment(\.navigateBack) private var navigateBack
    @State private var showsResearchNote = false
    @State private var confirmsResearchNoteDeletion = false

    @ViewBuilder
    var body: some View {
        if showsWindowTitle {
            viewerContent
                .navigationTitle(toolbarTitle)
        } else {
            viewerContent
        }
    }

    private var viewerContent: some View {
        VStack(spacing: 0) {
            HStack {
                Text(toolbarTitle)
                    .font(.headline.weight(.bold))
                Spacer()
                if request?.researchID != nil {
                    Button(action: toggleResearchNote) {
                        Image(systemName: researchNoteModel.note == nil ? "square.and.pencil" : "note.text")
                            .frame(width: 30, height: 30)
                            .background(
                                researchNoteModel.note == nil ? Color.clear : Color.yellow.opacity(0.55),
                                in: Circle()
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(researchNoteModel.isLoading || researchNoteModel.isSaving)
                    .help(researchNoteButtonTitle)
                    .accessibilityLabel(researchNoteButtonTitle)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider()

            HSplitView {
                imageContent
                    .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
                if showsResearchNote {
                    researchNotePane
                        .frame(minWidth: 240, idealWidth: 340, maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .task(id: request) {
            guard let request else { return }
            showsResearchNote = request.opensResearchNote
            async let pageTask: Void = model.loadPage(withID: request.pageID)
            async let noteTask: Void = researchNoteModel.load(
                workspaceID: request.researchID,
                photoID: request.pageID
            )
            await pageTask
            await noteTask
            if let note = researchNoteModel.note {
                researchNotesCatalog.setHasNote(
                    true,
                    photoID: note.photoID,
                    in: note.workspaceID
                )
            }
        }
        .onChange(of: request) { request in
            showsResearchNote = request?.opensResearchNote ?? false
        }
        .confirmationDialog(
            "Delete this research note?",
            isPresented: $confirmsResearchNoteDeletion,
            titleVisibility: .visible
        ) {
            Button("Delete Note", role: .destructive) {
                Task {
                    let note = researchNoteModel.note
                    await researchNoteModel.deleteNote()
                    if let note, researchNoteModel.note == nil {
                        researchNotesCatalog.setHasNote(
                            false,
                            photoID: note.photoID,
                            in: note.workspaceID
                        )
                        showsResearchNote = false
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This permanently deletes the note for this image in the current research window.")
        }
    }

    @ViewBuilder
    private var imageContent: some View {
        if let page = model.page {
            PageDetailView(
                page: page,
                searchQuery: "",
                showsPageContext: false,
                showsPreviewTabs: false,
                onImageDoubleClick: {
                    if let navigateBack {
                        navigateBack()
                    } else {
                        dismiss()
                    }
                }
            )
        } else if let errorMessage = model.errorMessage {
            VStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 30))
                    .foregroundStyle(.secondary)
                Text("Could not open image")
                    .font(.headline)
                Text(errorMessage)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ProgressView("Loading image…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var researchNotePane: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Research Note", systemImage: "note.text")
                    .font(.headline)
                Spacer()
                if researchNoteModel.isSaving {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel("Saving research note")
                }
                Button(role: .destructive) {
                    confirmsResearchNoteDeletion = true
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.plain)
                .disabled(researchNoteModel.note == nil || researchNoteModel.isSaving)
                .help("Delete research note")
                .accessibilityLabel("Delete research note")
            }

            Divider()

            if researchNoteModel.isLoading || (researchNoteModel.isSaving && researchNoteModel.note == nil) {
                ProgressView(researchNoteModel.isLoading ? "Loading note…" : "Creating note…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let note = researchNoteModel.note {
                TextEditor(text: $researchNoteModel.markdown)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .overlay(alignment: .topLeading) {
                        if note.markdown.isEmpty && researchNoteModel.markdown.isEmpty {
                            Text("Write a note about this image…")
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 8)
                                .allowsHitTesting(false)
                        }
                    }
                    .onChange(of: researchNoteModel.markdown) { _ in
                        researchNoteModel.saveDraft()
                    }
            } else if let errorMessage = researchNoteModel.errorMessage {
                Text(errorMessage)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                Text("The note could not be opened.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }

            if let errorMessage = researchNoteModel.errorMessage,
               researchNoteModel.note != nil {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
    }

    private var researchNoteButtonTitle: String {
        if researchNoteModel.note == nil {
            "Add research note"
        } else {
            showsResearchNote ? "Hide research note" : "Show research note"
        }
    }

    private func toggleResearchNote() {
        guard request?.researchID != nil else { return }
        if researchNoteModel.note != nil {
            showsResearchNote.toggle()
            return
        }
        showsResearchNote = true
        Task {
            await researchNoteModel.createNote()
            if let note = researchNoteModel.note {
                researchNotesCatalog.setHasNote(
                    true,
                    photoID: note.photoID,
                    in: note.workspaceID
                )
            }
        }
    }

    private var toolbarTitle: String {
        guard let page = model.page else { return "Image" }
        let folderName = page.hierarchy.last ?? "Unfiled"
        let imageTitle = page.summaryTitle ?? page.imageName
        return "\(folderName) — \(imageTitle)"
    }
}
