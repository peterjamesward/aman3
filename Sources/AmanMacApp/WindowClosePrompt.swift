import AppKit
import SwiftUI

struct WindowClosePrompt: NSViewRepresentable {
    let windowID: String
    let parkedCards: [ParkedContentCard]

    func makeCoordinator() -> Coordinator {
        Coordinator(windowID: windowID, parkedCards: parkedCards)
    }

    func makeNSView(context: Context) -> WindowHookView {
        let view = WindowHookView()
        view.onWindowChange = { [weak coordinator = context.coordinator] window in
            coordinator?.attach(to: window)
        }
        return view
    }

    func updateNSView(_ view: WindowHookView, context: Context) {
        context.coordinator.parkedCards = parkedCards
        context.coordinator.attach(to: view.window)
    }

    static func dismantleNSView(_ view: WindowHookView, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class Coordinator: NSObject, NSWindowDelegate {
        private let windowID: String
        var parkedCards: [ParkedContentCard]
        private weak var window: NSWindow?
        private var previousDelegate: NSWindowDelegate?

        init(windowID: String, parkedCards: [ParkedContentCard]) {
            self.windowID = windowID
            self.parkedCards = parkedCards
        }

        func attach(to window: NSWindow?) {
            guard let window else { return }
            if self.window === window, window.delegate === self { return }
            detach()
            self.window = window
            previousDelegate = window.delegate
            window.delegate = self
        }

        func detach() {
            if window?.delegate === self {
                window?.delegate = previousDelegate
            }
            window = nil
            previousDelegate = nil
        }

        func windowShouldClose(_ sender: NSWindow) -> Bool {
            guard previousDelegate?.windowShouldClose?(sender) ?? true else { return false }
            guard !AppWindowRegistry.shared.appIsTerminating, !parkedCards.isEmpty else { return true }

            let alert = NSAlert()
            alert.messageText = "Save parked cards before closing?"
            alert.informativeText = "\(parkedCards.count.formatted()) parked cards will be closed with this window."
            alert.addButton(withTitle: "Save to Orphans")
            alert.addButton(withTitle: "Close Without Saving")
            alert.addButton(withTitle: "Cancel")

            switch alert.runModal() {
            case .alertFirstButtonReturn:
                do {
                    try OrphanContentCardStore().save(parkedCards)
                    ContentCardParkStore().clear(windowID: windowID)
                    return true
                } catch {
                    showSaveError(error)
                    return false
                }
            case .alertSecondButtonReturn:
                ContentCardParkStore().clear(windowID: windowID)
                return true
            default:
                return false
            }
        }

        func windowWillClose(_ notification: Notification) {
            AppWindowRegistry.shared.closeWindow(windowID)
            previousDelegate?.windowWillClose?(notification)
        }

        override func responds(to selector: Selector!) -> Bool {
            super.responds(to: selector) || (previousDelegate?.responds(to: selector) ?? false)
        }

        override func forwardingTarget(for selector: Selector!) -> Any? {
            if previousDelegate?.responds(to: selector) == true {
                return previousDelegate
            }
            return super.forwardingTarget(for: selector)
        }

        private func showSaveError(_ error: Error) {
            let alert = NSAlert()
            alert.messageText = "Could not save cards to Orphans"
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle: "OK")
            alert.runModal()
        }
    }
}

final class WindowHookView: NSView {
    var onWindowChange: ((NSWindow?) -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onWindowChange?(window)
    }
}
