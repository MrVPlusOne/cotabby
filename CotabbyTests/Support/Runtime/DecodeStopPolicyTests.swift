import XCTest
@testable import Cotabby

/// Tests for the decode-time early stop. Decoding runs to its token budget (the ghost shows a fixed
/// number of tokens and keeps the rest ready), so the only early stop is a template scaffolding
/// marker, which the normalizer would cut at anyway.
final class DecodeStopPolicyTests: XCTestCase {
    func test_everyStopMarkerStops() {
        for marker in ["<|im_end|>", "<|endoftext|>", "<|end|>", "<end_of_turn>", "<|eot_id|>"] {
            XCTAssertTrue(DecodeStopPolicy.containsScaffoldingStopMarker("Sounds good\(marker)"), marker)
        }
    }

    func test_markerMustBeCompleteInTheAccumulatedText() {
        // The marker can arrive split across token pieces; only the accumulated text matters.
        XCTAssertFalse(DecodeStopPolicy.containsScaffoldingStopMarker("Done<|im_"))
        XCTAssertTrue(DecodeStopPolicy.containsScaffoldingStopMarker("Done<|im_end|>"))
    }

    func test_angleBracketTextThatIsNotAMarkerDoesNotStop() {
        // `</s>` is deliberately not a stop marker (it is the closing HTML strikethrough tag).
        XCTAssertFalse(DecodeStopPolicy.containsScaffoldingStopMarker("<s>old</s> new"))
        XCTAssertFalse(DecodeStopPolicy.containsScaffoldingStopMarker("if a <b"))
    }

    /// A sentence end no longer stops decoding: the words after it are what the next accepts show.
    func test_sentenceEndDoesNotStop() {
        XCTAssertFalse(DecodeStopPolicy.containsScaffoldingStopMarker(" the report by Friday."))
    }
}
