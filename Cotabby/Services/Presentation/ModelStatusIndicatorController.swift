import AppKit
import Foundation
import SwiftUI

/// File overview:
/// Owns the small mark beside the focused field that says what the model is doing: thinking, or
/// finished with nothing to suggest. A ghost is its own answer, so the mark is down while one shows,
/// and while the user types. The suggestion coordinator drives it (`SuggestionStatusIndicating`);
/// the app delegate only takes it down when the field stops being one Cotabby suggests in, and
/// applies the user's toggle.
///
/// The mark never changes on its own: thinking turns into "no suggestion" when generation ends,
/// and either stays until the user types, moves, or a ghost appears. Thinking waits a moment
/// before showing so a fast result never flashes it.
///
/// It sits at the field's edge on the caret's line rather than at the caret, so text typed while
/// the model runs never lands under it, and hosts whose reported caret is off (Obsidian,
/// Chromium) cannot misplace it.
@MainActor
final class ModelStatusIndicatorController: SuggestionStatusIndicating {
    // Deinit runs off the main actor: see `OverlayController` on the macOS 15 back-deploy abort.
    nonisolated deinit {}

    private let screenInset: CGFloat = 2
    /// Generations faster than this show their result without a thinking mark first.
    private let thinkingDelay: Duration = .milliseconds(150)

    /// The user's "Show Model Status" setting. Turning it off takes the mark down.
    var isEnabled = true {
        didSet {
            if !isEnabled { hide() }
        }
    }

    private let model = ModelStatusIndicatorModel()
    private lazy var contentView = NSHostingView(rootView: ModelStatusIndicatorView(model: model))

    private lazy var panel: NonActivatingPanel = {
        // Below the ghost text and the pickers, which use `aboveStatusBarLevel`.
        let panel = NonActivatingPanel.makeDisplayOnly(level: .statusBar)
        panel.contentView = contentView
        return panel
    }()
    private var pendingThinking: Task<Void, Never>?

    func show(_ status: GenerationStatus, in context: FocusedInputSnapshot) {
        pendingThinking?.cancel()
        pendingThinking = nil
        // A caret with no line (see `CGRect.describesCaretLine`) cannot say which line to sit beside.
        guard isEnabled, context.caretRect.describesCaretLine else {
            hide()
            return
        }
        // The field's own frame, not `inputFrameRect`: that one is widened to the parent container
        // (and a 500pt minimum) for card placement, which in WhatsApp is the whole chat bar.
        let caretRect = context.caretRect
        let fieldRect = context.elementFrameRect ?? context.inputFrameRect
        guard status == .thinking, !panel.isVisible else {
            present(status, caretRect: caretRect, fieldRect: fieldRect)
            return
        }
        pendingThinking = Task { [weak self] in
            guard let self else { return }
            do { try await Task.sleep(for: thinkingDelay) } catch { return }
            present(status, caretRect: caretRect, fieldRect: fieldRect)
        }
    }

    func hide() {
        pendingThinking?.cancel()
        pendingThinking = nil
        panel.orderOut(nil)
    }

    private func present(_ status: GenerationStatus, caretRect: CGRect, fieldRect: CGRect?) {
        model.status = status
        contentView.layoutSubtreeIfNeeded()
        let contentSize = contentView.fittingSize
        let origin = fieldEdgeIconOrigin(caretRect: caretRect, inputFrameRect: fieldRect, contentSize: contentSize)
        let frame = CGRect(origin: origin, size: contentSize).integral
        if !panel.isVisible || panel.frame != frame {
            panel.setFrame(frame, display: true)
        }
        panel.orderFrontRegardless()
    }

    /// Places Cotabby's icon just outside the text area's left edge. When the field is flush against
    /// the screen edge we fall back to the right side so the icon stays fully visible.
    private func fieldEdgeIconOrigin(
        caretRect: CGRect,
        inputFrameRect: CGRect?,
        contentSize: CGSize
    ) -> CGPoint {
        let anchorRect = if let inputFrameRect, !inputFrameRect.isEmpty {
            inputFrameRect
        } else {
            caretRect
        }

        // Horizontal placement follows the field's edge, but vertical placement follows the *caret*.
        // Centering vertically on the field only reads as "beside this input" when the field is
        // about one line tall. In a document-shaped text area it is badly wrong: Word publishes the
        // whole page as one `AXTextArea` (846pt tall), so the icon landed halfway down an empty page,
        // hundreds of points below the line being typed. The caret is always on the active line, and
        // for single-line fields it sits at the field's own centre anyway, so short inputs are
        // unaffected. The icon touches the field's outside edge, with no gap.
        let preferredLeftX = anchorRect.minX - contentSize.width
        let fallbackRightX = anchorRect.maxX
        let centeredY = caretRect.midY - (contentSize.height / 2)

        guard let screen = NSScreen.overlayScreen(for: anchorRect) else {
            return CGPoint(x: preferredLeftX, y: centeredY)
        }

        let visibleFrame = screen.visibleFrame
        let preferredX = preferredLeftX >= visibleFrame.minX + screenInset
            ? preferredLeftX
            : fallbackRightX

        let clampedX = min(
            max(preferredX, visibleFrame.minX + screenInset),
            visibleFrame.maxX - contentSize.width - screenInset
        )
        let clampedY = min(
            max(centeredY, visibleFrame.minY + screenInset),
            visibleFrame.maxY - contentSize.height - screenInset
        )

        return CGPoint(x: clampedX, y: clampedY)
    }
}
