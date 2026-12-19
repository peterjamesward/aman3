import Foundation

struct AppWindowRegistration {
    let windowID: String
    let restoresOrphans: Bool
}

@MainActor
final class AppWindowRegistry {
    static let shared = AppWindowRegistry()

    private let defaults: UserDefaults
    private let storageKey = "mainAppWindowIDs"
    private let orphanWindowIDKey = "orphanRecoveryWindowID"
    private var windowIDs: [String]
    private var activeWindowIDs = Set<String>()
    private var didBeginRestoration = false
    private var isTerminating = false
    private var pendingOrphanWindowID: String?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.windowIDs = defaults.stringArray(forKey: storageKey) ?? []
        if defaults.data(forKey: OrphanContentCardStore.storageKey) != nil {
            let windowID = defaults.string(forKey: orphanWindowIDKey) ?? UUID().uuidString
            pendingOrphanWindowID = windowID
            defaults.set(windowID, forKey: orphanWindowIDKey)
        } else {
            defaults.removeObject(forKey: orphanWindowIDKey)
        }
    }

    func registerWindow(
        sceneID: String,
        isNewWindow: Bool = false,
        openWindow: @escaping () -> Void
    ) -> AppWindowRegistration {
        if isNewWindow {
            let beginsRestoration = !didBeginRestoration
            didBeginRestoration = true
            let windowID = newWindowID(proposed: sceneID)
            activeWindowIDs.insert(windowID)
            windowIDs.append(windowID)
            saveWindowIDs()
            if beginsRestoration {
                openMissingWindows(openWindow)
            }
            return AppWindowRegistration(windowID: windowID, restoresOrphans: false)
        }

        if !didBeginRestoration {
            didBeginRestoration = true
            if sceneID == pendingOrphanWindowID {
                activeWindowIDs.insert(sceneID)
                if !windowIDs.contains(sceneID) {
                    windowIDs.append(sceneID)
                    saveWindowIDs()
                }
                pendingOrphanWindowID = nil
                openMissingWindows(openWindow)
                return AppWindowRegistration(windowID: sceneID, restoresOrphans: true)
            }

            let normalWindowIDs = windowIDs.filter { $0 != pendingOrphanWindowID }
            if normalWindowIDs.isEmpty {
                if !windowIDs.contains(sceneID) {
                    windowIDs.append(sceneID)
                }
                activeWindowIDs.insert(sceneID)
                saveWindowIDs()
                openMissingWindows(openWindow)
                return AppWindowRegistration(windowID: sceneID, restoresOrphans: false)
            }

            let windowID = normalWindowIDs.contains(sceneID) ? sceneID : normalWindowIDs[0]
            activeWindowIDs.insert(windowID)
            openMissingWindows(openWindow)
            return AppWindowRegistration(windowID: windowID, restoresOrphans: false)
        }

        if sceneID == pendingOrphanWindowID {
            activeWindowIDs.insert(sceneID)
            return AppWindowRegistration(windowID: sceneID, restoresOrphans: true)
        }

        if windowIDs.contains(sceneID), !activeWindowIDs.contains(sceneID) {
            activeWindowIDs.insert(sceneID)
            return AppWindowRegistration(windowID: sceneID, restoresOrphans: false)
        }

        if let windowID = windowIDs.first(where: {
            $0 != pendingOrphanWindowID && !activeWindowIDs.contains($0)
        }) {
            activeWindowIDs.insert(windowID)
            return AppWindowRegistration(windowID: windowID, restoresOrphans: false)
        }

        if let orphanWindowID = pendingOrphanWindowID {
            activeWindowIDs.insert(orphanWindowID)
            if !windowIDs.contains(orphanWindowID) {
                windowIDs.append(orphanWindowID)
                saveWindowIDs()
            }
            pendingOrphanWindowID = nil
            return AppWindowRegistration(windowID: orphanWindowID, restoresOrphans: true)
        }

        activeWindowIDs.insert(sceneID)
        if !windowIDs.contains(sceneID) {
            windowIDs.append(sceneID)
            saveWindowIDs()
        }
        return AppWindowRegistration(windowID: sceneID, restoresOrphans: false)
    }

    func closeWindow(_ windowID: String) {
        guard !isTerminating else { return }
        activeWindowIDs.remove(windowID)
        windowIDs.removeAll { $0 == windowID }
        saveWindowIDs()
    }

    func markAppTerminating() {
        isTerminating = true
        windowIDs = windowIDs.filter { activeWindowIDs.contains($0) }
        saveWindowIDs()
    }

    func finishOrphanRecovery(windowID: String) {
        guard defaults.string(forKey: orphanWindowIDKey) == windowID else { return }
        defaults.removeObject(forKey: orphanWindowIDKey)
        pendingOrphanWindowID = nil
    }

    var appIsTerminating: Bool {
        isTerminating
    }

    private func openMissingWindows(_ openWindow: @escaping () -> Void) {
        Task { @MainActor in
            await Task.yield()
            let missingWindowCount = windowIDs.filter {
                $0 != pendingOrphanWindowID && !activeWindowIDs.contains($0)
            }.count
                + (pendingOrphanWindowID.map { activeWindowIDs.contains($0) ? 0 : 1 } ?? 0)
            for _ in 0..<missingWindowCount {
                openWindow()
            }
        }
    }

    private func newWindowID(proposed: String) -> String {
        var windowID = proposed
        while windowIDs.contains(windowID) || activeWindowIDs.contains(windowID) {
            windowID = UUID().uuidString
        }
        return windowID
    }

    private func saveWindowIDs() {
        defaults.set(windowIDs, forKey: storageKey)
    }
}
