import XCTest
@testable import Cotabby

/// The certainty stop ends a ghost before the token that makes the whole continuation less likely
/// than the floor, and never leaves half a word behind in space-delimited text.
final class CertaintyStopPolicyTests: XCTestCase {
    func test_dropsBelowFloor_comparesTheJointProbabilityWithTheFloor() {
        // log(0.5) + log(0.5) = log(0.25): above a 0.2 floor, below a 0.3 floor.
        XCTAssertFalse(CertaintyStopPolicy.dropsBelowFloor(sumLogprob: log(0.5), nextLogprob: log(0.5), floor: 0.2))
        XCTAssertTrue(CertaintyStopPolicy.dropsBelowFloor(sumLogprob: log(0.5), nextLogprob: log(0.5), floor: 0.3))
        // A floor of zero turns the stop off, however unlikely the text.
        XCTAssertFalse(CertaintyStopPolicy.dropsBelowFloor(sumLogprob: -50, nextLogprob: -50, floor: 0))
    }

    func test_keptText_dropsAHalfWordButKeepsCompleteWords() {
        XCTAssertEqual(CertaintyStopPolicy.keptText(" see you tomor", rejectedPiece: "row"), " see you")
        XCTAssertEqual(CertaintyStopPolicy.keptText(" see you", rejectedPiece: " tomorrow"), " see you")
        XCTAssertEqual(CertaintyStopPolicy.keptText(" see you", rejectedPiece: "."), " see you")
        // Completing the user's own half-typed word: when even that is unsure, show nothing.
        XCTAssertEqual(CertaintyStopPolicy.keptText("ule", rejectedPiece: "s"), "")
        XCTAssertEqual(CertaintyStopPolicy.keptText("", rejectedPiece: " for"), "")
        // Apostrophes and hyphens belong to the word they sit in.
        XCTAssertEqual(CertaintyStopPolicy.keptText(" I don'", rejectedPiece: "t"), " I")
        XCTAssertEqual(CertaintyStopPolicy.keptText(" a well", rejectedPiece: "-known"), " a")
    }

    func test_keptText_endsChineseAtASegmentedWordBoundary() {
        // A new word or punctuation after the cut keeps the text; a cut inside a word drops its half.
        XCTAssertEqual(CertaintyStopPolicy.keptText("好像没有变化", rejectedPiece: "了"), "好像没有变化")
        XCTAssertEqual(CertaintyStopPolicy.keptText("好像没有变化。", rejectedPiece: "我"), "好像没有变化。")
        XCTAssertEqual(CertaintyStopPolicy.keptText("我们明", rejectedPiece: "天"), "我们")
    }

    func test_endingText_punctuationAloneIsNotAFirstWord() {
        XCTAssertNil(CertaintyStopPolicy.endingText(
            ",", rejectedPiece: " and", sumLogprob: log(0.05), nextLogprob: log(0.5), options: options(keepsFirstWord: true)))
    }

    func test_endingText_keepsTheFirstWholeWordWhenAsked() {
        let unsure = log(0.05)
        // Nothing shown yet: with the rule, decoding goes on; without it, the ghost is empty.
        XCTAssertNil(CertaintyStopPolicy.endingText(
            "", rejectedPiece: " tomorrow", sumLogprob: 0, nextLogprob: unsure, options: options(keepsFirstWord: true)))
        XCTAssertEqual(CertaintyStopPolicy.endingText(
            "", rejectedPiece: " tomorrow", sumLogprob: 0, nextLogprob: unsure, options: options(keepsFirstWord: false)), "")
        // Half of the first word is not a word yet.
        XCTAssertNil(CertaintyStopPolicy.endingText(
            " tomor", rejectedPiece: "row", sumLogprob: unsure, nextLogprob: unsure, options: options(keepsFirstWord: true)))
        // Once a whole word is there, the stop cuts as usual.
        XCTAssertEqual(CertaintyStopPolicy.endingText(
            " tomorrow", rejectedPiece: " at", sumLogprob: unsure, nextLogprob: unsure, options: options(keepsFirstWord: true)),
            " tomorrow")
        // A sure enough token never stops.
        XCTAssertNil(CertaintyStopPolicy.endingText(
            " see", rejectedPiece: " you", sumLogprob: log(0.9), nextLogprob: log(0.9), options: options(keepsFirstWord: false)))
    }

    private func options(keepsFirstWord: Bool) -> LlamaGenerationOptions {
        var options = LlamaGenerationOptions(
            maxPredictionTokens: 8, temperature: 0.1, topK: 20, topP: 0.7, minP: 0.08, repetitionPenalty: 1.0, seed: nil
        )
        options.sequenceProbabilityFloor = 0.2
        options.keepsFirstWord = keepsFirstWord
        return options
    }
}
