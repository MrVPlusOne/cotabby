import ApplicationServices
import Foundation

/// File overview:
/// Reads the text a window exposes through Accessibility, as an alternative to OCR of its
/// screenshot. Each text element becomes one line with its frame converted into the capture's
/// Vision space (unit square, origin bottom-left), so the same column and nearest-last ordering
/// (`VisualContextExcerptSelector`) applies to it unchanged.
///
/// - Text on screen is read first. Text scrolled out of view still belongs to the conversation,
///   so the rest of the window is read next, nearest subtrees first, until the budget runs out;
///   its boxes lie outside the unit square, so the selector ranks it by distance like any line.
/// - Text covered by something in front of it (a popover over a chat, another app's window) is
///   kept but marked `isBehind`: a hit test at its centre lands on something else. It is placed
///   before the visible text, so the layer the user is typing in ends the excerpt.
///
/// Currently run beside OCR for comparison only (see `ScreenshotContextGenerator`); the prompt
/// still uses OCR.
nonisolated enum WindowAccessibilityText {
    /// One read of a window.
    struct Reading: Sendable {
        let lines: [OCRTextHygiene.OCRLine]
        let onScreenCount: Int
        let coveredCount: Int
        let offScreenCount: Int
        let milliseconds: Int
        /// True when the node or time budget ran out before the whole window was read.
        let truncated: Bool
    }

    /// While prototyping, the comparison runs unless this default is set to true.
    static let comparisonDisabledKey = "cotabbyAccessibilityTextComparisonDisabled"

    /// Reads the focused window of `processIdentifier`. `captureRect` is the captured rectangle and
    /// `focusPoint` the caret, both in global top-left display points, the space Accessibility
    /// frames use.
    static func read(
        processIdentifier: pid_t,
        captureRect: CGRect,
        focusPoint: CGPoint,
        maxNodes: Int = 6000,
        budgetSeconds: TimeInterval = 0.8
    ) -> Reading {
        let start = Date()
        guard let window = AXHelper.focusedWindow(forApplicationPID: processIdentifier), captureRect.width > 0 else {
            return Reading(lines: [], onScreenCount: 0, coveredCount: 0, offScreenCount: 0, milliseconds: 0, truncated: false)
        }
        var walk = Walk(
            focused: AXHelper.focusedElement(forApplicationPID: processIdentifier),
            maxNodes: maxNodes,
            deadline: start.addingTimeInterval(budgetSeconds)
        )
        // On screen first; subtrees entirely off screen wait, then go nearest to the caret first.
        let offScreenRoots = walk.visit(window) { !$0.intersects(captureRect) }
        let onScreen = walk.found
        walk.found = []
        for root in offScreenRoots.sorted(by: { distance($0.frame, to: focusPoint) < distance($1.frame, to: focusPoint) }) {
            guard !walk.truncated else { break }
            _ = walk.visit(root.element) { _ in false }
        }

        var lines: [OCRTextHygiene.OCRLine] = []
        var covered = 0
        for item in onScreen {
            let visible = item.frame.intersection(captureRect)
            let behind = !isUncovered(item.element, at: CGPoint(x: visible.midX, y: visible.midY))
            if behind { covered += 1 }
            lines.append(.init(
                text: item.text, confidence: 1, boundingBox: visionRect(visible, in: captureRect), isBehind: behind
            ))
        }
        lines += walk.found.map { .init(text: $0.text, confidence: 1, boundingBox: visionRect($0.frame, in: captureRect)) }
        return Reading(
            lines: lines,
            onScreenCount: onScreen.count,
            coveredCount: covered,
            offScreenCount: walk.found.count,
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

        /// Walks `root`, skipping the focused field (its text is the user's draft). Subtrees whose
        /// frame `defer` accepts are not entered; they are returned for a later walk.
        mutating func visit(
            _ root: AXUIElement,
            deferring shouldDefer: (CGRect) -> Bool
        ) -> [(element: AXUIElement, frame: CGRect)] {
            var deferred: [(element: AXUIElement, frame: CGRect)] = []
            var stack = [root]
            while let element = stack.popLast() {
                visited += 1
                guard visited <= maxNodes, Date() < deadline else {
                    truncated = true
                    break
                }
                if let focused, CFEqual(element, focused) { continue }
                let node = Node(element)
                if let frame = node.frame, shouldDefer(frame) {
                    deferred.append((element, frame))
                    continue
                }
                if let text = node.text, let frame = node.frame {
                    // A text element's children repeat its text (Chromium's inline text boxes).
                    found.append(TextElement(text: text, frame: frame, element: element))
                    continue
                }
                stack.append(contentsOf: node.children.reversed())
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
            kAXRoleAttribute, kAXValueAttribute, kAXTitleAttribute, kAXPositionAttribute, kAXSizeAttribute,
            kAXChildrenAttribute
        ] as CFArray

        /// Roles whose value is text on screen, and roles whose title is (when they have no
        /// children carrying it).
        private static let valueRoles: Set<String> = [kAXStaticTextRole, kAXTextAreaRole, kAXTextFieldRole, "AXTextView"]
        private static let titleRoles: Set<String> = [kAXButtonRole, "AXLink", kAXRadioButtonRole, kAXMenuButtonRole, kAXCheckBoxRole]

        init(_ element: AXUIElement) {
            var values: CFArray?
            AXUIElementCopyMultipleAttributeValues(element, Self.attributes, [], &values)
            let list = (values as? [AnyObject]) ?? []
            func value(_ index: Int) -> AnyObject? { index < list.count ? list[index] : nil }
            let role = value(0) as? String ?? ""
            children = (value(5) as? [AnyObject])?.compactMap { item -> AXUIElement? in
                CFGetTypeID(item) == AXUIElementGetTypeID() ? unsafeBitCast(item, to: AXUIElement.self) : nil
            } ?? []
            frame = Self.frame(position: value(3), size: value(4))
            let raw: String?
            if Self.valueRoles.contains(role) {
                raw = value(1) as? String
            } else if Self.titleRoles.contains(role), children.isEmpty {
                raw = value(2) as? String
            } else {
                raw = nil
            }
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
