import ApplicationServices
import Foundation

/// File overview:
/// Reads the text a window exposes through Accessibility, as an alternative to OCR of its
/// screenshot. Each text element becomes one line with its frame converted into the capture's
/// Vision space (unit square, origin bottom-left), so the same column and nearest-last ordering
/// (`VisualContextExcerptSelector`) applies to it unchanged.
///
/// - Visible text is read first: the part of an element inside every frame around it (a pane
///   that scrolls clips its content to its own frame) and inside the capture. Text scrolled out
///   of view, off screen or out of its pane, still belongs to the conversation, so the rest of
///   the window is read next, nearest to the caret first, until the budget runs out; its boxes
///   lie outside the visible area, so the selector ranks it by distance like any line.
/// - Near the field, text covered by something in front of it (a comment popover over a chat)
///   is found with a hit test at its centre. It is kept but marked `isBehind`, so it goes before
///   the layer the user types in. Hit tests run only there: one per element cost most of a read.
/// - Only text values count; button and link names are often icons' hidden labels.
///
/// Currently run beside OCR for comparison only (see `ScreenshotContextGenerator`); the prompt
/// still uses OCR.
nonisolated enum WindowAccessibilityText {
    /// One read of a window.
    struct Reading: Sendable {
        let lines: [OCRTextHygiene.OCRLine]
        let visibleCount: Int
        let coveredCount: Int
        /// Text out of view: off screen, or scrolled out of its pane.
        let outOfViewCount: Int
        let milliseconds: Int
        /// True when the node or time budget ran out before the whole window was read.
        let truncated: Bool
    }

    /// While prototyping, the comparison runs unless this default is set to true.
    static let comparisonDisabledKey = "cotabbyAccessibilityTextComparisonDisabled"

    /// Whether Accessibility found enough text to stand in for OCR of the same capture. Some apps
    /// (WeChat) expose almost none of what they show; OCR stays the fallback there.
    static func isUsable(accessibilityText: String, ocrText: String) -> Bool {
        accessibilityText.count >= min(1000, ocrText.count / 2)
    }

    /// Reads the focused window of `processIdentifier`. `captureRect` is the captured rectangle in
    /// global top-left display points, the space Accessibility frames use; `focusBounds` is the
    /// field in the capture's Vision space.
    static func read(
        processIdentifier: pid_t,
        captureRect: CGRect,
        focusBounds: CGRect,
        maxNodes: Int = 6000,
        budgetSeconds: TimeInterval = 0.8
    ) -> Reading {
        let start = Date()
        guard let window = AXHelper.focusedWindow(forApplicationPID: processIdentifier), captureRect.width > 0 else {
            return Reading(lines: [], visibleCount: 0, coveredCount: 0, outOfViewCount: 0, milliseconds: 0, truncated: false)
        }
        let focusPoint = CGPoint(
            x: captureRect.minX + focusBounds.midX * captureRect.width,
            y: captureRect.minY + (1 - focusBounds.midY) * captureRect.height
        )
        var walk = Walk(
            focused: AXHelper.focusedElement(forApplicationPID: processIdentifier),
            maxNodes: maxNodes,
            deadline: start.addingTimeInterval(budgetSeconds)
        )
        let outOfViewRoots = walk.visit(window, clip: captureRect)
        let visible = walk.found
        walk.found = []
        for root in outOfViewRoots.sorted(by: { distance($0.frame, to: focusPoint) < distance($1.frame, to: focusPoint) }) {
            guard !walk.truncated else { break }
            _ = walk.visit(root.element, clip: nil)
        }

        var lines: [OCRTextHygiene.OCRLine] = []
        var covered = 0
        for item in visible {
            guard let shown = item.visibleFrame else {
                lines.append(.init(text: item.text, confidence: 1, boundingBox: visionRect(item.frame, in: captureRect)))
                continue
            }
            let box = visionRect(shown, in: captureRect)
            let nearField = VisualContextExcerptSelector.sharesColumn(box, with: focusBounds)
                && abs(box.midY - focusBounds.midY) < 0.3
            let behind = nearField && !isUncovered(item.element, at: CGPoint(x: shown.midX, y: shown.midY))
            if behind { covered += 1 }
            lines.append(.init(text: item.text, confidence: 1, boundingBox: box, isBehind: behind))
        }
        lines += walk.found.map { .init(text: $0.text, confidence: 1, boundingBox: visionRect($0.frame, in: captureRect)) }
        let visibleCount = visible.filter { $0.visibleFrame != nil }.count
        return Reading(
            lines: lines,
            visibleCount: visibleCount,
            coveredCount: covered,
            outOfViewCount: visible.count - visibleCount + walk.found.count,
            milliseconds: Int(Date().timeIntervalSince(start) * 1000),
            truncated: walk.truncated
        )
    }

    private static func distance(_ frame: CGRect, to point: CGPoint) -> CGFloat {
        let dx = max(0, frame.minX - point.x, point.x - frame.maxX)
        let dy = max(0, frame.minY - point.y, point.y - frame.maxY)
        return hypot(dx, dy)
    }

    private struct TextElement {
        let text: String
        let frame: CGRect
        /// The part inside every frame around it and the capture; nil when none is.
        let visibleFrame: CGRect?
        let element: AXUIElement
    }

    /// A budgeted depth-first walk in reading order that collects text elements.
    private struct Walk {
        let focused: AXUIElement?
        let maxNodes: Int
        let deadline: Date
        var visited = 0
        var truncated = false
        var found: [TextElement] = []

        /// Walks `root`, skipping the focused field (its text is the user's draft). With a `clip`,
        /// each node's frame narrows it for the node's subtree, and subtrees entirely outside it are
        /// not entered but returned for a later walk without one.
        mutating func visit(_ root: AXUIElement, clip rootClip: CGRect?) -> [(element: AXUIElement, frame: CGRect)] {
            var deferred: [(element: AXUIElement, frame: CGRect)] = []
            var stack: [(element: AXUIElement, clip: CGRect?)] = [(root, rootClip)]
            while let item = stack.popLast() {
                let (element, clip) = item
                visited += 1
                guard visited <= maxNodes, Date() < deadline else {
                    truncated = true
                    break
                }
                if let focused, CFEqual(element, focused) { continue }
                let node = Node(element)
                let inside = node.frame.flatMap { frame in clip.map { frame.intersection($0) } }
                if let frame = node.frame, let inside, inside.isNull || inside.isEmpty, node.text == nil {
                    deferred.append((element, frame))
                    continue
                }
                if let text = node.text, let frame = node.frame {
                    // A text element's children repeat its text (Chromium's inline text boxes).
                    let visibleFrame = inside.flatMap { $0.isNull || $0.isEmpty ? nil : $0 }
                    found.append(TextElement(text: text, frame: frame, visibleFrame: clip == nil ? nil : visibleFrame,
                                             element: element))
                    continue
                }
                let childClip = clip.map { clip in node.frame.map { clip.intersection($0) } ?? clip }
                stack.append(contentsOf: node.children.reversed().map { ($0, childClip) })
            }
            return deferred
        }
    }

    /// `frame` (top-left display points) as a fraction of `captureRect` with Vision's bottom-left
    /// origin, the space OCR boxes and the field bounds use.
    static func visionRect(_ frame: CGRect, in captureRect: CGRect) -> CGRect {
        CGRect(
            x: (frame.minX - captureRect.minX) / captureRect.width,
            y: 1 - (frame.maxY - captureRect.minY) / captureRect.height,
            width: frame.width / captureRect.width,
            height: frame.height / captureRect.height
        )
    }

    /// Whether the topmost element at `point` is `element`, inside it, or a container of it.
    private static func isUncovered(_ element: AXUIElement, at point: CGPoint) -> Bool {
        guard let hit = AXHelper.element(atAccessibilityPoint: point) else { return true }
        if isSameOrAncestor(element, of: hit, levels: 4) { return true }
        return isSameOrAncestor(hit, of: element, levels: 3)
    }

    private static func isSameOrAncestor(_ candidate: AXUIElement, of element: AXUIElement, levels: Int) -> Bool {
        var current: AXUIElement? = element
        for _ in 0...levels {
            guard let node = current else { return false }
            if CFEqual(node, candidate) { return true }
            current = AXHelper.parentElement(of: node)
        }
        return false
    }

    /// The attributes one node needs, fetched in a single round trip.
    private struct Node {
        let text: String?
        let frame: CGRect?
        let children: [AXUIElement]

        private static let attributes = [
            kAXRoleAttribute, kAXValueAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXChildrenAttribute
        ] as CFArray

        /// Roles whose value is text on screen.
        private static let valueRoles: Set<String> = [kAXStaticTextRole, kAXTextAreaRole, kAXTextFieldRole, "AXTextView"]

        init(_ element: AXUIElement) {
            var values: CFArray?
            AXUIElementCopyMultipleAttributeValues(element, Self.attributes, [], &values)
            let list = (values as? [AnyObject]) ?? []
            func value(_ index: Int) -> AnyObject? { index < list.count ? list[index] : nil }
            let role = value(0) as? String ?? ""
            children = (value(4) as? [AnyObject])?.compactMap { item -> AXUIElement? in
                CFGetTypeID(item) == AXUIElementGetTypeID() ? unsafeBitCast(item, to: AXUIElement.self) : nil
            } ?? []
            frame = Self.frame(position: value(2), size: value(3))
            let raw = Self.valueRoles.contains(role) ? value(1) as? String : nil
            let cleaned = raw?.split(whereSeparator: \.isNewline).joined(separator: " ")
                .trimmingCharacters(in: .whitespaces)
            text = cleaned?.isEmpty == false ? cleaned : nil
        }

        private static func frame(position: AnyObject?, size: AnyObject?) -> CGRect? {
            guard let position, let size,
                  CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
            var point = CGPoint.zero
            var extent = CGSize.zero
            // The type ids were checked above; a missing attribute arrives as an AXValue holding an
            // error, which `AXValueGetValue` rejects.
            guard AXValueGetValue(unsafeBitCast(position, to: AXValue.self), .cgPoint, &point),
                  AXValueGetValue(unsafeBitCast(size, to: AXValue.self), .cgSize, &extent),
                  extent.width > 0, extent.height > 0 else { return nil }
            return CGRect(origin: point, size: extent)
        }
    }
}
