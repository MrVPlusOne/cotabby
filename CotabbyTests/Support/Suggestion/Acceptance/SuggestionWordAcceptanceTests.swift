import XCTest
@testable import Cotabby

/// Word-granularity Tab acceptance: which slice of the visible tail one accept commits, including
/// the punctuation rule (a chunk never ends with punctuation; it leads the next chunk) and ICU
/// segmentation for space-less scripts.
final class SuggestionWordAcceptanceTests: XCTestCase {
    func test_nextAcceptanceChunk_includesLeadingWhitespaceAndNextVisibleToken() {
        XCTAssertEqual(
            SuggestionSessionReconciler.nextAcceptanceChunk(from: "  world again"),
            "  world"
        )
    }

    func test_nextAcceptanceChunk_returnsSingleTokenWhenNoLeadingWhitespace() {
        XCTAssertEqual(
            SuggestionSessionReconciler.nextAcceptanceChunk(from: "world again"),
            "world"
        )
    }

    func test_nextAcceptanceChunk_bindsLeadingPunctuationToTheNextWord() {
        // A completion that opens with the sentence's closing punctuation (". I'll be in touch")
        // used to cost a Tab for the lone period; it now comes with the word after it.
        XCTAssertEqual(SuggestionSessionReconciler.nextAcceptanceChunk(from: ". I'll be in touch"), ". I'll")
        XCTAssertEqual(SuggestionSessionReconciler.nextAcceptanceChunk(from: ", and then"), ", and")
        XCTAssertEqual(SuggestionSessionReconciler.nextAcceptanceChunk(from: "!"), "!", "a lone mark is the whole tail")
        XCTAssertEqual(SuggestionSessionReconciler.nextAcceptanceChunk(from: " ... maybe"), " ... maybe")
        XCTAssertEqual(SuggestionSessionReconciler.nextAcceptanceChunk(from: ". Done."), ". Done",
                       "the chunk's own trailing period waits for the next chunk")
    }

    func test_nextAcceptanceChunk_returnsEmptyForEmptyTail() {
        XCTAssertEqual(SuggestionSessionReconciler.nextAcceptanceChunk(from: ""), "")
    }

    /// A Tab never takes punctuation the writer did not choose: it comes only with the next word
    /// (Jiayi's rule, every length mode).
    func test_nextAcceptanceChunk_neverEndsWithPunctuation() {
        XCTAssertEqual(SuggestionSessionReconciler.nextAcceptanceChunk(from: "you? Yes."), "you")
        XCTAssertEqual(SuggestionSessionReconciler.nextAcceptanceChunk(from: "? Yes."), "? Yes")
        XCTAssertEqual(SuggestionSessionReconciler.nextAcceptanceChunk(from: " office, then"), " office")
        XCTAssertEqual(SuggestionSessionReconciler.nextAcceptanceChunk(from: ", then"), ", then")
        XCTAssertEqual(SuggestionSessionReconciler.nextAcceptanceChunk(from: "\"done.\" Next"), "\"done")
        XCTAssertEqual(SuggestionSessionReconciler.nextAcceptanceChunk(from: ".\" Next"), ".\" Next")
    }

    /// Leading whitespace is scanned with `Character.isWhitespace`, so newlines ride with the next
    /// token (phrase mode cuts them separately), and a whitespace-only tail is accepted whole rather
    /// than returning an empty chunk that would stall the acceptance loop.
    func test_nextAcceptanceChunk_leadingNewlinesAndWhitespaceOnlyTails() {
        XCTAssertEqual(SuggestionSessionReconciler.nextAcceptanceChunk(from: "\n\nbody text"), "\n\nbody")
        XCTAssertEqual(SuggestionSessionReconciler.nextAcceptanceChunk(from: "  \t"), "  \t")
    }

    func test_nextAcceptanceChunk_splitsTrailingPunctuation() {
        XCTAssertEqual(
            SuggestionSessionReconciler.nextAcceptanceChunk(from: "you?"),
            "you"
        )
    }

    func test_nextAcceptanceChunk_returnsLeftoverPunctuationAsItsOwnPart() {
        // After "you" is accepted, the remaining tail is the bare punctuation, taken whole next.
        XCTAssertEqual(
            SuggestionSessionReconciler.nextAcceptanceChunk(from: "?"),
            "?"
        )
    }

    func test_nextAcceptanceChunk_splitsMultipleTrailingMarksAsOnePart() {
        XCTAssertEqual(
            SuggestionSessionReconciler.nextAcceptanceChunk(from: "you?!"),
            "you"
        )
        XCTAssertEqual(
            SuggestionSessionReconciler.nextAcceptanceChunk(from: "?!"),
            "?!"
        )
    }

    func test_nextAcceptanceChunk_preservesInternalPunctuationWhenSplitting() {
        // Apostrophes and interior dots are not trailing, so the word stays whole.
        XCTAssertEqual(
            SuggestionSessionReconciler.nextAcceptanceChunk(from: "don't"),
            "don't"
        )
        XCTAssertEqual(
            SuggestionSessionReconciler.nextAcceptanceChunk(from: "U.S.A"),
            "U.S.A"
        )
    }

    func test_nextAcceptanceChunk_splitsOnlyFinalPeriodAfterInteriorDots() {
        XCTAssertEqual(
            SuggestionSessionReconciler.nextAcceptanceChunk(from: "U.S.A."),
            "U.S.A"
        )
    }

    func test_nextAcceptanceChunk_keepsLeadingWhitespaceWhenSplittingPunctuation() {
        XCTAssertEqual(
            SuggestionSessionReconciler.nextAcceptanceChunk(from: " world!"),
            " world"
        )
    }

    func test_nextAcceptanceChunk_splittingStopsAtFirstWhitespaceBoundary() {
        // The first token has no trailing punctuation, so splitting leaves it whole and never
        // reaches the punctuation on the following word.
        XCTAssertEqual(
            SuggestionSessionReconciler.nextAcceptanceChunk(from: "hello world?"),
            "hello"
        )
    }

    // MARK: - Space-less-script word acceptance

    func test_nextAcceptanceChunk_latinAcceptanceIsUnchangedBySpacelessBranch() {
        // Regression guard: the space-less branch must never alter space-delimited acceptance.
        XCTAssertEqual(SuggestionSessionReconciler.nextAcceptanceChunk(from: "hello world"), "hello")
        XCTAssertEqual(SuggestionSessionReconciler.nextAcceptanceChunk(from: "don't stop now"), "don't")
        XCTAssertEqual(SuggestionSessionReconciler.nextAcceptanceChunk(from: "U.S.A today"), "U.S.A")
        XCTAssertEqual(SuggestionSessionReconciler.nextAcceptanceChunk(from: "1.5 times"), "1.5")
        XCTAssertEqual(SuggestionSessionReconciler.nextAcceptanceChunk(from: "café René"), "café")
        // A space-less script appearing later in the tail must not pull the first Latin token early.
        XCTAssertEqual(SuggestionSessionReconciler.nextAcceptanceChunk(from: "world 你好"), "world")
    }

    func test_nextAcceptanceChunk_segmentsSpacelessRunsBelowWholeLength() {
        // ICU word segmentation may be per-character or dictionary-based depending on the OS, so this
        // asserts the robust property (accept one segment, not the whole run) rather than a pinned word.
        for run in ["你好世界", "今日はいい天気です", "สวัสดีครับ"] {
            let chunk = SuggestionSessionReconciler.nextAcceptanceChunk(from: run)
            XCTAssertFalse(chunk.isEmpty, run)
            XCTAssertTrue(run.hasPrefix(chunk), run)
            XCTAssertLessThan(chunk.count, run.count, "a space-less run must segment, not accept whole: \(run)")
        }
    }

    func test_nextAcceptanceChunk_chineseAcceptanceStaysWithinRunBeforeSpace() {
        let chunk = SuggestionSessionReconciler.nextAcceptanceChunk(from: "你好 world")
        XCTAssertFalse(chunk.isEmpty)
        XCTAssertTrue("你好".hasPrefix(chunk), "acceptance must stay within the CJK run and not cross the space")
        XCTAssertFalse(chunk.contains(" "))
    }

    func test_nextAcceptanceChunk_keepsLeadingWhitespaceBeforeSpacelessWord() {
        let chunk = SuggestionSessionReconciler.nextAcceptanceChunk(from: " 你好世界")
        XCTAssertTrue(chunk.hasPrefix(" "), "leading whitespace is preserved before the segmented word")
        let afterSpace = String(chunk.dropFirst())
        XCTAssertFalse(afterSpace.isEmpty)
        XCTAssertTrue("你好世界".hasPrefix(afterSpace))
        XCTAssertLessThan(afterSpace.count, 4, "only the first segment is accepted, not the whole run")
    }
}
