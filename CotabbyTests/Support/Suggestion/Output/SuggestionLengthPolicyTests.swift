import XCTest
@testable import Cotabby

final class SuggestionLengthPolicyTests: XCTestCase {
    func testTextWithinTheWindowIsUntouched() {
        XCTAssertEqual(SuggestionLengthPolicy.trimmed(" for your help.", minimum: 4, maximum: 7), " for your help.")
        XCTAssertEqual(SuggestionLengthPolicy.trimmed(" one two three four five six seven", minimum: 4, maximum: 7), " one two three four five six seven")
    }

    func testTextPastTheMaximumIsCutAtAWordBoundary() {
        XCTAssertEqual(
            SuggestionLengthPolicy.trimmed(" I've been thinking about this for a while now", minimum: 4, maximum: 7),
            " I've been thinking about this for a"
        )
    }

    func testAClauseBoundaryInsideTheWindowIsPreferred() {
        // "…later today," ends the fifth word: a natural pause inside 4...7 beats a hard cut at 7.
        XCTAssertEqual(
            SuggestionLengthPolicy.trimmed(" and I will send it later today, once the numbers are in", minimum: 4, maximum: 7),
            " and I will send it later today,"
        )
    }

    func testAClauseBoundaryBeforeTheMinimumIsIgnored() {
        XCTAssertEqual(
            SuggestionLengthPolicy.trimmed(" yes, and the rest of the report is ready now", minimum: 4, maximum: 7),
            " yes, and the rest of the report"
        )
    }

    func testLeadingWhitespaceSurvives() {
        XCTAssertEqual(SuggestionLengthPolicy.trimmed(" a b c d e f g h", minimum: 2, maximum: 4), " a b c d")
    }

    /// Chinese has no spaces, so whitespace counting saw one word and never trimmed. Words are now
    /// ICU-segmented, and a Chinese comma is a clause boundary like ",".
    func testChineseIsCountedBySegmentedWordsAndEndsAtAClauseBoundary() {
        XCTAssertEqual(
            SuggestionLengthPolicy.trimmed("好的，没问题，我明天上午就把报告发给你", minimum: 2, maximum: 4),
            "好的，没问题，"
        )
        let long = "我明天上午会把这份报告发给你然后我们下午再一起讨论一下细节"
        let trimmed = SuggestionLengthPolicy.trimmed(long, minimum: 4, maximum: 7)
        XCTAssertTrue(long.hasPrefix(trimmed))
        XCTAssertLessThan(trimmed.count, long.count)
    }

    /// "Next word" never offers punctuation: the user types it themselves.
    func testNextWordDropsThePunctuationAfterTheWord() {
        XCTAssertEqual(SuggestionLengthPolicy.trimmed(" office.", minimum: 1, maximum: 1), " office")
        XCTAssertEqual(SuggestionLengthPolicy.trimmed(" office, then", minimum: 1, maximum: 1), " office")
        XCTAssertEqual(SuggestionLengthPolicy.trimmed("ul!\"", minimum: 1, maximum: 1), "ul")
        XCTAssertEqual(SuggestionLengthPolicy.trimmed("报告。然后", minimum: 1, maximum: 1), "报告")
        // Apostrophes and hyphens inside the word stay; punctuation alone leaves nothing.
        XCTAssertEqual(SuggestionLengthPolicy.trimmed(" don't", minimum: 1, maximum: 1), " don't")
        XCTAssertEqual(SuggestionLengthPolicy.trimmed(" well-known.", minimum: 1, maximum: 1), " well-known")
        XCTAssertEqual(SuggestionLengthPolicy.trimmed(".", minimum: 1, maximum: 1), "")
        // Longer presets keep their punctuation.
        XCTAssertEqual(SuggestionLengthPolicy.trimmed(" for your help.", minimum: 2, maximum: 4), " for your help.")
    }

    func testASpaceBetweenChineseCharactersEndsTheSuggestion() {
        XCTAssertEqual(SuggestionLengthPolicy.trimmed("不错的 虽然剧情有点复杂", minimum: 4, maximum: 7), "不错的")
        XCTAssertEqual(SuggestionLengthPolicy.trimmed("你们。谢谢！  优化一下邮件内容", minimum: 4, maximum: 7), "你们。谢谢！")
        // A leading space and spaces around Latin words are ordinary.
        XCTAssertEqual(SuggestionLengthPolicy.trimmed(" 好的", minimum: 1, maximum: 4), " 好的")
        XCTAssertEqual(SuggestionLengthPolicy.trimmed("用 MLX 加速", minimum: 1, maximum: 7), "用 MLX 加速")
    }
}
