import XCTest
@testable import Cotabby

/// The window over a long caret prefix must hold its start while the user types, or every keystroke
/// rebuilds the cached prompt. These tests type into a long text one character at a time.
final class StableTextWindowTests: XCTestCase {
    private let document = (0..<60).map { "Line \($0) of the meeting notes, with a few more words.\n" }.joined()

    func test_shortTextIsKeptWhole() {
        XCTAssertEqual(StableTextWindow.suffix("Hello there", keepingAtMost: 100, chunk: 20), "Hello there")
    }

    func test_startHoldsStillWhileTyping() {
        var text = document
        var starts = Set<Int>()
        for character in "Typing a new sentence at the end, one key at a time, for a while." {
            text.append(character)
            starts.insert(text.distance(from: text.startIndex, to: StableTextWindow.start(of: text, keepingAtMost: 1000, chunk: 200)))
        }
        // 66 keystrokes cross at most one 200-character grid step.
        XCTAssertLessThanOrEqual(starts.count, 2)
    }

    func test_windowFitsTheCapAndStartsAfterALineBreak() {
        let kept = StableTextWindow.suffix(document, keepingAtMost: 1000, chunk: 200)
        XCTAssertLessThanOrEqual(kept.count, 1000)
        XCTAssertGreaterThanOrEqual(kept.count, 1000 - 2 * 200)
        XCTAssertTrue(kept.hasPrefix("Line "), "starts at the beginning of a line")
        XCTAssertTrue(document.hasSuffix(kept))
    }

    func test_chineseTextStartsAfterASentenceEnd() {
        let text = String(repeating: "今天的会议讨论了下个季度的计划。", count: 40)
        let kept = StableTextWindow.suffix(text, keepingAtMost: 300, chunk: 80)
        XCTAssertTrue(kept.hasPrefix("今天"))
        XCTAssertLessThanOrEqual(kept.count, 300)
    }

    func test_prefixEndsAtALineBreakAndHoldsWhileTheCapShrinks() {
        var ends = Set<Int>()
        for cap in stride(from: 900, to: 840, by: -1) {
            let kept = StableTextWindow.prefix(document, keepingAtMost: cap, chunk: 200)
            XCTAssertLessThanOrEqual(kept.count, cap)
            XCTAssertTrue(kept.hasSuffix("\n"))
            ends.insert(kept.count)
        }
        XCTAssertEqual(ends.count, 1, "a slowly shrinking budget must not move the cut")
    }

    func test_fineGridsCutExactly() {
        XCTAssertEqual(StableTextWindow.suffix("alpha beta gamma", keepingAtMost: 10, chunk: 2), "beta gamma")
        XCTAssertEqual(StableTextWindow.prefix("alpha beta gamma", keepingAtMost: 8, chunk: 2), "alpha be")
    }
}
