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
    }

    func test_keptText_keepsChineseAsGenerated() {
        // Chinese has no spaces to find a word start, so cutting between tokens is the best boundary.
        XCTAssertEqual(CertaintyStopPolicy.keptText("好像没有变化", rejectedPiece: "了"), "好像没有变化")
        XCTAssertEqual(CertaintyStopPolicy.keptText("好像没有变化。", rejectedPiece: "我"), "好像没有变化。")
    }
}
