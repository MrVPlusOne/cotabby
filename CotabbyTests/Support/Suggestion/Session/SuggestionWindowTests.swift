import XCTest
@testable import Cotabby

/// The ghost's window over a decoded suggestion (`SuggestionWindow`): whole words within the token
/// limit, always at least one, cut earlier by the certainty cutoff, never a word an open buffer may
/// still be extending, and stable as words are accepted (a shown word never disappears).
final class SuggestionWindowTests: XCTestCase {
    func test_showsTheWholeWordsThatFitTheTokenLimit() {
        let (text, tokens) = decoded([" see", " you", " at", " the", " office"])
        XCTAssertEqual(visible(text, tokens, limit: 3), " see you at")
        XCTAssertEqual(visible(text, tokens, limit: 5), " see you at the office")
    }

    /// A word split over several tokens counts every one of them, so a long word ends the window.
    func test_countsEveryTokenOfAWord() {
        let (text, tokens) = decoded([" see", " tom", "orrow", " at"])
        XCTAssertEqual(visible(text, tokens, limit: 2), " see")
        XCTAssertEqual(visible(text, tokens, limit: 3), " see tomorrow")
    }

    /// Minimum one word: a degenerate long word is shown alone rather than nothing.
    func test_alwaysShowsTheFirstWordEvenPastTheLimit() {
        let (text, tokens) = decoded([" anti", "dis", "establish", "ment", "arian", "ism", " is"])
        XCTAssertEqual(visible(text, tokens, limit: 2), " antidisestablishmentarianism")
    }

    /// Decoding that ran to its budget may have stopped inside a word, so the last word waits for
    /// a refill, even when it is the only one.
    func test_openBufferHoldsBackItsLastWord() {
        let (text, tokens) = decoded([" see", " tom"])
        XCTAssertEqual(visible(text, tokens, limit: 6, isOpen: true), " see")
        XCTAssertEqual(visible(text, tokens, limit: 6, isOpen: false), " see tom")
        let (half, halfTokens) = decoded([" tom"])
        XCTAssertEqual(visible(half, halfTokens, limit: 6, isOpen: true), "")
    }

    /// The cutoff ends the window before the word that takes the joint probability of what is
    /// shown, counted from the caret, below the floor; the first word shows regardless.
    func test_certaintyCutoffEndsTheWindowEarlier() {
        let (text, tokens) = decoded([" see", " you", " at", " noon"], probabilities: [0.4, 0.9, 0.5, 0.9])
        XCTAssertEqual(visible(text, tokens, limit: 8, floor: 0.3), " see you")
        XCTAssertEqual(visible(text, tokens, limit: 8, floor: 0.5), " see")
        XCTAssertEqual(visible(text, tokens, limit: 8, floor: 0), " see you at noon")
    }

    /// Jiayi's stability rule: accepting a word only makes room. Everything still shown after it
    /// is what was shown before, then possibly more, for every accept along the suggestion.
    func test_acceptingAWordNeverChangesTheWordsAfterIt() {
        let (text, tokens) = decoded(
            [" I", "'ll", " send", " the", " report", ",", " and", " the", " notes", " tomorrow", "."],
            probabilities: [0.9, 0.9, 0.8, 0.9, 0.7, 0.6, 0.9, 0.8, 0.5, 0.9, 0.9]
        )
        for floor in [0, 0.2] {
            var offset = 0
            var shown = visible(text, tokens, limit: 4, floor: floor)
            while !shown.isEmpty {
                let accepted = SuggestionSessionReconciler.nextAcceptanceChunk(from: shown)
                offset += accepted.count
                let next = visible(text, tokens, from: offset, limit: 4, floor: floor)
                XCTAssertTrue(next.hasPrefix(String(shown.dropFirst(accepted.count))), "floor \(floor) after \(offset)")
                shown = next
            }
            XCTAssertEqual(offset, text.count)
        }
    }

    func test_trailingPunctuationShowsAsTheLastUnit() {
        let (text, tokens) = decoded([" see", " you", "."])
        XCTAssertEqual(visible(text, tokens, limit: 6), " see you.")
    }

    // MARK: - Token spans

    /// A completion whose leading space the normalizer added still lines up with the model's
    /// tokens; the space joins the first one.
    func test_spansAlignWithTheModelTokens() {
        let spans = SuggestionToken.spans(
            for: " Hello world",
            from: [.init(text: "Hello", probability: 0.5), .init(text: " world", probability: 0.25)]
        )
        XCTAssertEqual(spans, [.init(characterCount: 6, probability: 0.5), .init(characterCount: 6, probability: 0.25)])
    }

    /// Without model tokens (other engines, cached suggestions) the count is estimated: about four
    /// characters a token, one per Chinese character, all certain.
    func test_spansWithoutModelTokensAreEstimated() {
        XCTAssertEqual(SuggestionToken.spans(for: " report", from: []).map(\.characterCount), [4, 3])
        XCTAssertEqual(SuggestionToken.spans(for: "明天见", from: []).map(\.characterCount), [1, 1, 1])
        XCTAssertEqual(SuggestionToken.spans(for: "text", from: [.init(text: "other", probability: 0.1)]).map(\.probability), [1])
    }

    // MARK: - Helpers

    private func decoded(_ pieces: [String], probabilities: [Double]? = nil) -> (String, [SuggestionToken]) {
        let tokens = pieces.enumerated().map { index, piece in
            SuggestionToken(characterCount: piece.count, probability: probabilities?[index] ?? 1)
        }
        return (pieces.joined(), tokens)
    }

    private func visible(
        _ text: String, _ tokens: [SuggestionToken], from offset: Int = 0, limit: Int, floor: Double = 0, isOpen: Bool = false
    ) -> String {
        SuggestionWindow.visibleText(
            in: text, from: offset, tokens: tokens,
            length: SuggestionLength(tokenLimit: limit, certaintyFloor: floor), isOpen: isOpen
        )
    }
}
