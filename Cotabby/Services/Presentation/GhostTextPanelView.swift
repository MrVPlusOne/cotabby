import AppKit
import CoreText

/// File overview:
/// The AppKit view that paints ghost text. It draws each `GhostTextLayout.Row` with CoreText at an
/// explicit baseline instead of hosting a SwiftUI `Text`, because SwiftUI's own line box places
/// glyphs by its internal line-height rules that do not match the host's. Here the baseline is a
/// number the layout computed from the host's caret box and the renderer's metric rule, so where
/// the glyphs land is fully determined by that number.
///
/// The view never decides anything: it receives a finished layout in global screen coordinates
/// plus the panel's screen origin and subtracts the two. Keeping the fractional offset inside the
/// view (rather than rounding the panel to whole points) preserves sub-pixel placement on Retina
/// displays, where the host itself positions glyphs at half-point boundaries.
final class GhostTextPanelView: NSView {
    struct Content {
        let layout: GhostTextLayout
        let textColor: NSColor
        /// The accept key printed inside the pill, or nil to skip the pill even if space was reserved.
        let keycapLabel: String?
        /// Global Cocoa origin of the panel this view fills.
        let panelOrigin: CGPoint
        let isDarkAppearance: Bool
        /// The part of the suggestion the next Tab accepts, in the layout's UTF-16 offsets, and how
        /// it is set apart (`NextTabUnitMarking`).
        var nextUnitRange: NSRange?
        var marking: NextTabUnitMarking = .none
    }

    var content: Content? {
        didSet { needsDisplay = true }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.isOpaque = false
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("GhostTextPanelView is created in code")
    }

    override var isOpaque: Bool { false }

    /// Measures the pill for `label` so the layout can reserve exactly its width.
    static func keycapWidth(for label: String) -> CGFloat {
        let width = (label as NSString).size(withAttributes: [.font: keycapFont]).width
        return ceil(width) + keycapHorizontalPadding * 2
    }

    private static let keycapFont = NSFont.systemFont(ofSize: 10, weight: .medium)
    private static let keycapHorizontalPadding: CGFloat = 5

    override func draw(_ dirtyRect: NSRect) {
        guard let content, let context = NSGraphicsContext.current?.cgContext else {
            return
        }
        // Draw with the context exactly as AppKit hands it to any view: TextKit hosts render through
        // the same defaults (sub-pixel positioning with quantization, standard anti-aliasing), and
        // the pixel-alignment tests showed that overriding the quantization moved glyphs half a
        // device pixel off the host's.

        let origin = content.panelOrigin
        let attributes: [NSAttributedString.Key: Any] = [
            .font: content.layout.font,
            .foregroundColor: content.textColor
        ]
        for row in content.layout.rows where !row.text.isEmpty {
            let line = CTLineCreateWithAttributedString(Self.attributedRow(row, attributes: attributes, content: content))
            context.textPosition = CGPoint(x: row.penX - origin.x, y: row.baselineY - origin.y)
            CTLineDraw(line, context)
            if content.marking == .underline, let local = Self.localUnitRange(in: row, content: content) {
                drawUnderline(line, local: local, row: row, origin: origin, content: content)
            }
        }

        if let keycapLabel = content.keycapLabel, let keycapFrame = content.layout.keycapFrame {
            drawKeycap(label: keycapLabel, in: keycapFrame.offsetBy(dx: -origin.x, dy: -origin.y), dark: content.isDarkAppearance)
        }
    }

    /// One row's text with the next Tab's unit set apart as `content.marking` says.
    static func attributedRow(
        _ row: GhostTextLayout.Row, attributes: [NSAttributedString.Key: Any], content: Content
    ) -> NSAttributedString {
        let text = NSMutableAttributedString(string: row.text, attributes: attributes)
        guard content.marking != .none, content.nextUnitRange != nil else { return text }
        let local = localUnitRange(in: row, content: content)
        let color = content.textColor
        switch content.marking {
        case .none:
            break
        case .dimTail:
            text.addAttribute(.foregroundColor, value: color.withAlphaComponent(color.alphaComponent * 0.45),
                              range: NSRange(location: 0, length: text.length))
            if let local { text.addAttribute(.foregroundColor, value: color, range: local) }
        case .underline:
            break // drawn by `drawUnderline`: CoreText's own underline sits too low for a ghost
        case .accent:
            if let local {
                text.addAttribute(.foregroundColor,
                                  value: NSColor.controlAccentColor.withAlphaComponent(max(color.alphaComponent, 0.85)), range: local)
            }
        }
        return text
    }

    /// The part of `row` (in its own UTF-16 offsets) the next Tab accepts, if any.
    static func localUnitRange(in row: GhostTextLayout.Row, content: Content) -> NSRange? {
        guard let unit = content.nextUnitRange else { return nil }
        let overlap = NSIntersectionRange(unit, row.utf16Range)
        guard overlap.length > 0 else { return nil }
        return NSRange(location: overlap.location - row.utf16Range.location, length: overlap.length)
    }

    /// A hairline under the next Tab's unit, just below the baseline, in the ghost color, leaving
    /// out leading spaces so it starts under the word.
    private func drawUnderline(_ line: CTLine, local: NSRange, row: GhostTextLayout.Row, origin: CGPoint, content: Content) {
        let leadingSpaces = (row.text as NSString).substring(with: local).prefix { $0 == " " }.utf16.count
        let start = CTLineGetOffsetForStringIndex(line, local.location + leadingSpaces, nil)
        let end = CTLineGetOffsetForStringIndex(line, NSMaxRange(local), nil)
        guard end > start else { return }
        let lineY = row.baselineY - origin.y + content.layout.font.underlinePosition * 0.6
        let path = NSBezierPath()
        path.move(to: CGPoint(x: row.penX - origin.x + start, y: lineY))
        path.line(to: CGPoint(x: row.penX - origin.x + end, y: lineY))
        path.lineWidth = max(1, content.layout.font.underlineThickness * 0.8)
        content.textColor.setStroke()
        path.stroke()
    }

    /// The accept-key pill, in the colors the card's SwiftUI `GhostKeycap` uses (`GhostTextPalette`),
    /// so the hint looks the same in either display mode.
    private func drawKeycap(label: String, in rect: CGRect, dark: Bool) {
        let background = GhostTextPalette.keycapBackground(dark: dark)
        let border = GhostTextPalette.keycapBorder(dark: dark)
        let text = GhostTextPalette.automaticText(dark: dark)
        let path = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
        background.setFill()
        path.fill()
        border.setStroke()
        path.lineWidth = 1
        path.stroke()
        let attributed = NSAttributedString(string: label, attributes: [.font: Self.keycapFont, .foregroundColor: text])
        let size = attributed.size()
        attributed.draw(at: CGPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2))
    }
}
