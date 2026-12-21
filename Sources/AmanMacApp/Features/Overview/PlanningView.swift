import AppKit
import SwiftUI

struct PlanningBrowseRoute: Equatable {
    let requestID: UUID
    let folderID: String
}

struct PlanningSearchRoute: Equatable {
    let requestID: UUID
    let folderID: String
    let folderName: String
}

struct PlanningView: View {
    @Binding var folders: [ResearchPlanFolder]
    let onBrowse: (ResearchPlanFolder) -> Void
    let onSeekAndAsk: (ResearchPlanFolder) -> Void

    @AppStorage("planningStatusFilter") private var selectedStatusRaw = ""

    private var selectedStatus: ResearchPlanStatus? {
        ResearchPlanStatus(rawValue: selectedStatusRaw)
    }

    private var selectedStatusBinding: Binding<ResearchPlanStatus?> {
        Binding(
            get: { selectedStatus },
            set: { selectedStatusRaw = $0?.rawValue ?? "" }
        )
    }

    private var visibleFolders: [ResearchPlanFolder] {
        guard let selectedStatus else { return folders }
        return folders.filter { $0.status == selectedStatus }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Your research plan")
                    .font(.largeTitle.weight(.bold))
                Text("Track research activity across folders of interest.")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }

            HStack {
                Text("Folders of interest")
                    .font(.title2.weight(.semibold))
                Spacer()
                Picker("Filter by status", selection: selectedStatusBinding) {
                    Text("All statuses").tag(nil as ResearchPlanStatus?)
                    ForEach(ResearchPlanStatus.allCases) { status in
                        Text(status.title).tag(Optional(status))
                    }
                }
                .pickerStyle(.menu)
                .accessibilityLabel("Filter folders by status")
            }

            if folders.isEmpty {
                emptyMessage(
                    "No folders added yet",
                    detail: "Add a folder of interest from Browse to start planning your research."
                )
            } else if visibleFolders.isEmpty {
                emptyMessage(
                    "No folders with this status",
                    detail: "Choose another status filter to see more folders."
                )
            } else {
                List {
                    ForEach(visibleFolders) { folder in
                        folderRow(folder)
                            .draggable(folder.id)
                            .dropDestination(for: String.self) { identifiers, _ in
                                guard let draggedID = identifiers.first else { return false }
                                return moveFolder(draggedID, before: folder.id)
                            }
                    }
                }
                .listStyle(.plain)
            }
        }
        .padding(DesignTokens.pagePadding)
        .frame(maxWidth: 1100, alignment: .leading)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func folderRow(_ folder: ResearchPlanFolder) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.tertiary)
                .help("Drag to prioritize")

            Image(systemName: "folder")
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 4) {
                Text(folder.name)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                if folder.path.count > 1 {
                    Text(folder.path.dropLast().joined(separator: " / "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    Text("Archive folder")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Menu {
                ForEach(ResearchPlanStatus.allCases) { status in
                    Button {
                        update(folder, status: status)
                    } label: {
                        Label(status.title, systemImage: status.symbol)
                    }
                }
            } label: {
                Label(folder.status.title, systemImage: folder.status.symbol)
                    .frame(minWidth: 105, alignment: .leading)
            }
            .menuStyle(.borderlessButton)
            .help("Change research status")

            HStack(spacing: 10) {
                Button {
                    onBrowse(folder)
                } label: {
                    Text("Browse ...")
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor.opacity(0.75))
                .help("Browse this folder")
                .onHover { isHovering in
                    if isHovering {
                        NSCursor.pointingHand.push()
                    } else {
                        NSCursor.pop()
                    }
                }

                Button {
                    onSeekAndAsk(folder)
                } label: {
                    Text("Seek and Ask ...")
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor.opacity(0.75))
                .help("Seek and Ask about this folder")
                .onHover { isHovering in
                    if isHovering {
                        NSCursor.pointingHand.push()
                    } else {
                        NSCursor.pop()
                    }
                }
            }

            Button(role: .destructive) {
                folders.removeAll { $0.id == folder.id }
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help("Remove from Planning")
            .accessibilityLabel("Remove \(folder.name) from Planning")
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }

    private func update(_ folder: ResearchPlanFolder, status: ResearchPlanStatus) {
        guard let index = folders.firstIndex(where: { $0.id == folder.id }) else { return }
        folders[index].status = status
    }

    private func moveFolder(_ draggedID: String, before targetID: String) -> Bool {
        guard draggedID != targetID,
              let sourceIndex = folders.firstIndex(where: { $0.id == draggedID }) else {
            return false
        }

        let movedFolder = folders.remove(at: sourceIndex)
        guard let destinationIndex = folders.firstIndex(where: { $0.id == targetID }) else {
            folders.insert(movedFolder, at: min(sourceIndex, folders.count))
            return false
        }
        folders.insert(movedFolder, at: destinationIndex)
        return true
    }

    private func emptyMessage(_ title: String, detail: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "folder.badge.plus")
                .font(.system(size: 30))
                .foregroundStyle(.secondary)
            Text(title)
                .font(.headline)
            Text(detail)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity, minHeight: 180)
    }
}
