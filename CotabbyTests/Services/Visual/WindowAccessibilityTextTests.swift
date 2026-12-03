import XCTest
@testable import Cotabby

/// Accessibility text reaches the same selection as OCR lines: frames map into the capture's
/// Vision space (off-screen text lands outside the unit square), and text covered by a popover
/// or another window goes before the layer the user types in.
final class WindowAccessibilityTextTests: XCTestCase {
    func test_framesMapIntoTheCapturesVisionSpace() {
        let capture = CGRect(x: 100, y: 50, width: 1000, height: 500)
        // Top-left display points: 100 down from the capture's top is 0.8 up from its bottom.
        let box = WindowAccessibilityText.visionRect(CGRect(x: 600, y: 125, width: 200, height: 25), in: capture)
        XCTAssertEqual(box.minX, 0.5, accuracy: 1e-9)
        XCTAssertEqual(box.minY, 0.8, accuracy: 1e-9)
        XCTAssertEqual(box.width, 0.2, accuracy: 1e-9)
        XCTAssertEqual(box.height, 0.05, accuracy: 1e-9)
        // Scrolled above the window: above the unit square.
        XCTAssertGreaterThan(WindowAccessibilityText.visionRect(CGRect(x: 600, y: -100, width: 200, height: 25), in: capture).minY, 1)
    }

    /// WeChat exposes almost none of what it shows; OCR stays the fallback there.
    func test_tooLittleAccessibilityTextFallsBackToOCR() {
        XCTAssertFalse(WindowAccessibilityText.isUsable(accessibilityText: "嘟嘟小鱼乖要摸头", ocrText: String(repeating: "x", count: 462)))
        XCTAssertTrue(WindowAccessibilityText.isUsable(accessibilityText: String(repeating: "x", count: 300), ocrText: String(repeating: "x", count: 462)))
        // Past 1,000 characters it is enough whatever OCR found.
        XCTAssertTrue(WindowAccessibilityText.isUsable(accessibilityText: String(repeating: "x", count: 1000), ocrText: String(repeating: "x", count: 4000)))
    }

    /// A comment popover over a chat: the chat line behind it shares the field's column and the
    /// quote's row, but belongs to the layer behind, so it comes first and the quote ends the text.
    func test_coveredTextGoesBeforeTheLayerTheUserTypesIn() {
        let lines: [OCRTextHygiene.OCRLine] = [
            .init(text: "Chat line behind the popover", confidence: 1,
                  boundingBox: CGRect(x: 0.3, y: 0.4, width: 0.5, height: 0.03), isBehind: true),
            .init(text: "Quoted text in the popover", confidence: 1, boundingBox: CGRect(x: 0.42, y: 0.4, width: 0.3, height: 0.03)),
            .init(text: "Earlier chat scrolled out of view", confidence: 1, boundingBox: CGRect(x: 0.42, y: 1.3, width: 0.3, height: 0.03))
        ]
        let text = VisualContextExcerptSelector.select(
            lines: lines, fieldText: "", focusBounds: CGRect(x: 0.4, y: 0.1, width: 0.4, height: 0.1),
            composerBounds: CGRect(x: 0.4, y: 0.0, width: 0.4, height: 0.2), maxCharacters: 4000
        )
        XCTAssertEqual(text, [
            "Chat line behind the popover", "Earlier chat scrolled out of view", "Quoted text in the popover"
        ].joined(separator: "\n"))
    }
}
