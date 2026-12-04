import AppKit
import XCTest
@testable import Cotabby

/// The ghost sets apart exactly what the next Tab accepts: one acceptance unit after what the host
/// already holds, so "report" alone, then ", and" with its punctuation.
final class NextTabUnitMarkingTests: XCTestCase {
    func test_nextUnitIsTheNextAcceptanceChunkAfterTheConsumedText() {
        let text = " the report, and then"
        XCTAssertEqual(NextTabUnitMarking.nextUnitRange(in: text, consumedUTF16: 0), NSRange(location: 0, length: 4))
        XCTAssertEqual(NextTabUnitMarking.nextUnitRange(in: text, consumedUTF16: 4), NSRange(location: 4, length: 7))
        XCTAssertEqual(NextTabUnitMarking.nextUnitRange(in: text, consumedUTF16: 11), NSRange(location: 11, length: 5))
        XCTAssertNil(NextTabUnitMarking.nextUnitRange(in: text, consumedUTF16: 21))
    }

    /// A dim tail keeps the next unit in the ghost color and fades the rest; the row's own offsets
    /// are mapped from the suggestion's, so a unit on a wrapped row is found too.
    func test_dimTailFadesOnlyTheTextAfterTheNextUnit() {
        let font = NSFont.systemFont(ofSize: 13)
        let color = NSColor.gray.withAlphaComponent(0.8)
        let row = GhostTextLayout.Row(utf16Range: NSRange(location: 4, length: 17), text: " report, and then",
                                      penX: 0, baselineY: 0, width: 100)
        let content = GhostTextPanelView.Content(
            layout: GhostTextLayout(rows: [row], font: font, boxHeight: 16, baselineOffsetFromTop: 12, keycapFrame: nil,
                                    isTruncated: false, contentBounds: .zero),
            textColor: color, keycapLabel: nil, panelOrigin: .zero,
            isDarkAppearance: true, nextUnitRange: NSRange(location: 4, length: 7), marking: .dimTail
        )
        let attributed = GhostTextPanelView.attributedRow(row, attributes: [.font: font, .foregroundColor: color], content: content)
        let unitColor = attributed.attribute(.foregroundColor, at: 1, effectiveRange: nil) as? NSColor
        let tailColor = attributed.attribute(.foregroundColor, at: 10, effectiveRange: nil) as? NSColor
        XCTAssertEqual(unitColor?.alphaComponent ?? 0, 0.8, accuracy: 0.001)
        XCTAssertEqual(tailColor?.alphaComponent ?? 0, 0.36, accuracy: 0.001)
    }
}
