import XCTest
@testable import Cotabby

/// Tests for OCR excerpt selection: the composer (caret line, field, chrome band) is dropped while
/// content beneath it survives, lines near the focused field (same column first) win the
/// character budget, geometry-free OCR favors the most recent lines, and survivors are ordered so
/// the field's column ends the excerpt (the text right above the field last), with numbers and
/// names intact.
final class VisualContextExcerptSelectorTests: XCTestCase {
    func test_preservesNamesDeadlinesAndAmountsAfterConfidenceFiltering() {
        let text = "Casey asks for 12 copies by September 25 for 450 dollars"
        XCTAssertEqual(select([.init(text: text, confidence: 0.95)], budget: 4000), text)
    }

    func test_keepsNearbyConversationBeforeDistantSidebarAndRestoresReadingOrder() {
        let lines = [
            line("The earlier message explains the project", x: 0.4, y: 0.5),
            line("The newest message asks about the deadline", x: 0.4, y: 0.3),
            line("The unrelated sidebar lists another project", x: 0, y: 0.25)
        ]
        let result = select(lines, budget: 90)
        XCTAssertEqual(result, lines.prefix(2).map(\.text).joined(separator: "\n"))
    }

    func test_dropsFieldEchoesDuplicatesAndLowConfidence() {
        let lines = [
            line("My current draft", x: 0.4, y: 0.2),
            line("Please send the project agenda", x: 0.4, y: 0.3),
            line("Please send the project agenda", x: 0.4, y: 0.4),
            OCRTextHygiene.OCRLine(text: "unreliable recognition", confidence: 0.1)
        ]
        let result = VisualContextExcerptSelector.select(
            lines: lines, fieldText: "My current draft", focusBounds: nil, maxCharacters: 4000
        )
        XCTAssertEqual(result, "Please send the project agenda")
    }

    func test_withoutGeometryPrefersRecentLinesAndHonorsBudget() {
        let lines = ["Old conversation", "New conversation"]
            .map { OCRTextHygiene.OCRLine(text: $0, confidence: 1) }
        XCTAssertEqual(VisualContextExcerptSelector.select(
            lines: lines, fieldText: "", focusBounds: nil, maxCharacters: 16
        ), "New conversation")
        XCTAssertEqual(select(lines, budget: 0), "")
    }

    func test_retainsMoreThanOldFortyLineLimitWhenBudgetAllows() {
        let lines = (0..<80).map { OCRTextHygiene.OCRLine(text: "Project agenda item \($0)", confidence: 1) }
        let result = select(lines, budget: 4000)
        XCTAssertEqual(result.components(separatedBy: "\n").count, 80)
        XCTAssertLessThanOrEqual(result.count, 4000)
    }

    /// Lines are ranked, not taken greedily in order: a newer line that does not fit is skipped
    /// and an older, shorter line may still use the remaining budget.
    func test_skipsCandidateThatDoesNotFitAndKeepsFillingWithSmallerOnes() {
        let lines = ["short a", "a much longer line of text here", "newest"]
            .map { OCRTextHygiene.OCRLine(text: $0, confidence: 1) }
        XCTAssertEqual(
            VisualContextExcerptSelector.select(lines: lines, fieldText: "", focusBounds: nil, maxCharacters: 15),
            "short a\nnewest"
        )
    }

    /// Duplicates are detected case-insensitively; the earliest copy is kept.
    func test_dedupesCaseInsensitivelyKeepingEarliest() {
        let lines = ["Hello There friend", "hello there friend", "Other line here"]
            .map { OCRTextHygiene.OCRLine(text: $0, confidence: 1) }
        XCTAssertEqual(
            VisualContextExcerptSelector.select(lines: lines, fieldText: "", focusBounds: nil, maxCharacters: 4000),
            "Hello There friend\nOther line here"
        )
    }

    /// A kept line reaches the prompt exactly as OCR read it: no character is replaced, so the
    /// model is not shown text that was never on screen.
    func test_keptLinesAreTheTextAsRead() {
        let text = "Invoice #42: $450! Run `make test` -- see <docs>/setup."
        XCTAssertEqual(select([.init(text: text, confidence: 1)], budget: 4000), text)
    }

    func test_nonPositiveBudgetReturnsEmpty() {
        let lines = [OCRTextHygiene.OCRLine(text: "Project agenda", confidence: 1)]
        XCTAssertEqual(select(lines, budget: -1), "")
    }

    func test_dropsTheComposerAndItsChromeButKeepsTheConversationAbove() {
        // Measured in ChatGPT: OCR read the draft before its last keystrokes, and the composer's
        // toolbar (attachment icon + model picker) under it; the model copied both.
        let lines = [
            line("For 2027 Metallica has announced shows", x: 0.4, y: 0.5),
            line("what is in", x: 0.4, y: 0.12),
            line("4 5.6 Sol", x: 0.4, y: 0.05),
            line("Sidebar item below the caret", x: 0, y: 0.05)
        ]
        XCTAssertEqual(
            select(lines, budget: 4000),
            "Sidebar item below the caret\nFor 2027 Metallica has announced shows"
        )
    }

    func test_composerLineIsLimitedToTheFieldsColumnAndChromeBand() {
        let focus = CGRect(x: 0.4, y: 0.1, width: 0.4, height: 0.1)
        let composer = CGRect(x: 0.4, y: 0.0, width: 0.4, height: 0.2)
        func isComposer(x: Double, y: Double) -> Bool {
            VisualContextExcerptSelector.isComposerLine(
                CGRect(x: x, y: y, width: 0.2, height: 0.03), focus: focus, composer: composer
            )
        }
        XCTAssertTrue(isComposer(x: 0.45, y: 0.12), "the caret line itself")
        XCTAssertTrue(isComposer(x: 0.45, y: 0.02), "chrome under the field")
        XCTAssertFalse(isComposer(x: 0.45, y: 0.3), "a message above the field")
        XCTAssertFalse(isComposer(x: 0, y: 0.02), "another column")
        XCTAssertFalse(VisualContextExcerptSelector.isComposerLine(
            CGRect(x: 0.45, y: 0.02, width: 0.2, height: 0.03), focus: focus, composer: nil
        ), "without composer geometry only the caret line is the composer")
    }

    func test_keepsTheConversationBelowAReplyFieldNearTheTop() {
        // YouTube comments and top-posted reply boxes sit above the thread they answer: the
        // composer's buttons go, but the conversation further down the field's column must survive.
        let lines = [
            line("Video title and channel name", x: 0.4, y: 0.95),
            line("Cancel Comment", x: 0.4, y: 0.8),
            line("Great breakdown of the 2027 tour dates", x: 0.4, y: 0.6),
            line("Does anyone know if Toronto is included", x: 0.4, y: 0.5)
        ]
        XCTAssertEqual(
            VisualContextExcerptSelector.select(
                lines: lines, fieldText: "",
                focusBounds: CGRect(x: 0.4, y: 0.85, width: 0.4, height: 0.04),
                composerBounds: CGRect(x: 0.4, y: 0.77, width: 0.4, height: 0.12),
                maxCharacters: 4000
            ),
            [lines[2], lines[3], lines[0]].map(\.text).joined(separator: "\n")
        )
    }

    /// Measured in Slack and Takode: OCR reads row by row across the window, so a sidebar's lines
    /// ended up after the message right above the field. The field's column now ends the excerpt.
    func test_theTextRightAboveTheFieldEndsTheExcerpt() {
        let lines = [
            line("Thread title", x: 0.4, y: 0.6),
            line("Sidebar channel list", x: 0, y: 0.55),
            line("The message right above the field", x: 0.4, y: 0.3),
            line("Right panel note", x: 0.85, y: 0.25)
        ]
        XCTAssertEqual(
            select(lines, budget: 4000),
            ["Sidebar channel list", "Right panel note", "Thread title", "The message right above the field"]
                .joined(separator: "\n")
        )
    }

    /// Measured in Takode: OCR read a left sidebar and a right panel row by row, so their lines
    /// alternated and a panel paragraph came out of order. Each side now reads top down.
    func test_sideColumnsReadTopDownOneSideAtATime() {
        let lines = [
            line("Panel paragraph first line", x: 0.85, y: 0.7),
            line("Sidebar first item", x: 0, y: 0.69),
            line("Panel paragraph third line", x: 0.85, y: 0.62),
            line("Panel paragraph second line", x: 0.85, y: 0.66),
            line("Sidebar second item", x: 0, y: 0.64),
            line("The message right above the field", x: 0.4, y: 0.3)
        ]
        XCTAssertEqual(
            select(lines, budget: 4000),
            [
                "Sidebar first item", "Sidebar second item",
                "Panel paragraph first line", "Panel paragraph second line", "Panel paragraph third line",
                "The message right above the field"
            ].joined(separator: "\n")
        )
    }

    /// Measured in Takode with a chat open in a side pane: the navigation sidebar and the main
    /// pane, both left of the field, were one group and alternated line by line. Each column now
    /// reads top down on its own, the farthest first, so the pane beside the field comes last.
    func test_eachColumnBesideTheFieldReadsAsABlock() {
        func line(_ text: String, x: Double, width: Double, y: Double) -> OCRTextHygiene.OCRLine {
            .init(text: text, confidence: 1, boundingBox: CGRect(x: x, y: y, width: width, height: 0.02))
        }
        let lines = [
            line("Sidebar item one", x: 0.0, width: 0.08, y: 0.70),
            line("Main pane paragraph first line", x: 0.12, width: 0.24, y: 0.69),
            line("Sidebar item two", x: 0.0, width: 0.07, y: 0.66),
            line("Main pane paragraph second line", x: 0.12, width: 0.25, y: 0.65),
            line("Main pane heading", x: 0.12, width: 0.06, y: 0.72),
            line("The message right above the field", x: 0.42, width: 0.3, y: 0.3)
        ]
        XCTAssertEqual(
            select(lines, budget: 4000),
            [
                "Sidebar item one", "Sidebar item two",
                "Main pane heading", "Main pane paragraph first line", "Main pane paragraph second line",
                "The message right above the field"
            ].joined(separator: "\n")
        )
    }

    /// Measured on a Takode comment popover: the chat text behind it showed as fragments ending at
    /// the popover's edge, a hair inside the field's span. They belong to the column on the left,
    /// not after the quoted text right above the field.
    func test_fragmentsCutOffAtThePopoverEdgeAreNotTheFieldsColumn() {
        let lines = [
            line("Quoted text first line", x: 0.42, y: 0.4),
            .init(text: "Chat text behind the popov", confidence: 1, boundingBox: CGRect(x: 0.2, y: 0.38, width: 0.21, height: 0.03)),
            line("Quoted text last line", x: 0.42, y: 0.35)
        ]
        XCTAssertEqual(
            select(lines, budget: 4000),
            ["Chat text behind the popov", "Quoted text first line", "Quoted text last line"].joined(separator: "\n")
        )
        XCTAssertFalse(VisualContextExcerptSelector.sharesColumn(
            CGRect(x: 0.2, y: 0.38, width: 0.21, height: 0.03), with: CGRect(x: 0.4, y: 0.1, width: 0.4, height: 0.1)
        ))
    }

    private func line(_ text: String, x: Double, y: Double) -> OCRTextHygiene.OCRLine {
        .init(text: text, confidence: 1, boundingBox: CGRect(x: x, y: y, width: 0.25, height: 0.03))
    }

    private func select(_ lines: [OCRTextHygiene.OCRLine], budget: Int) -> String {
        VisualContextExcerptSelector.select(
            lines: lines, fieldText: "", focusBounds: CGRect(x: 0.4, y: 0.1, width: 0.4, height: 0.1),
            composerBounds: CGRect(x: 0.4, y: 0.0, width: 0.4, height: 0.2), maxCharacters: budget
        )
    }
}
