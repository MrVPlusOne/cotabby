import AppKit
import SwiftUI

/// File overview:
/// Owns the one "Recent Completions" window, reusing it when opened again from the menu.
@MainActor
final class CompletionLogWindowCoordinator: NSObject, NSWindowDelegate {
    // Deinit runs off the main actor: see `OverlayController` on the macOS 15 back-deploy abort.
    nonisolated deinit {}

    private let store: CompletionLogStore
    private let replayer: CompletionReplayer
    private var windowController: NSWindowController?

    init(store: CompletionLogStore, replayer: CompletionReplayer) {
        self.store = store
        self.replayer = replayer
    }

    func show() {
        if let window = windowController?.window {
            if window.isMiniaturized { window.deminiaturize(nil) }
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 1100, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Recent Completions"
        window.center()
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 820, height: 520)
        window.setFrameAutosaveName("CotabbyCompletionLogWindow")
        window.delegate = self
        window.contentViewController = NSHostingController(
            rootView: CompletionLogView(store: store, replayer: replayer)
        )
        windowController = NSWindowController(window: window)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        windowController = nil
    }
}
