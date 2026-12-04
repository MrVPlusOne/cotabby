import XCTest
@testable import Cotabby

/// Tests for the length vocabulary in `SuggestionConfiguration.swift`: the token limit's clamping,
/// decode budget and prompt cue, the retired presets' carry-over, and the derived llama prompt
/// budget that must stay in lockstep with the runtime context window.
final class SuggestionConfigurationTests: XCTestCase {
    // MARK: - SuggestionLength

    func test_suggestionLength_clampsTheTokenLimitAndTheFloor() {
        XCTAssertEqual(SuggestionLength(tokenLimit: 0).tokenLimit, 1)
        XCTAssertEqual(SuggestionLength(tokenLimit: 999).tokenLimit, SuggestionLength.tokenLimits.upperBound)
        XCTAssertEqual(SuggestionLength(tokenLimit: 6, certaintyFloor: 20).certaintyFloor, 0.95)
        XCTAssertEqual(SuggestionLength(tokenLimit: 6, certaintyFloor: .nan).certaintyFloor, 0)
    }

    /// One generation decodes what may be shown and about as much again, at least four tokens
    /// more, so accepts reveal words that are already decoded.
    func test_suggestionLength_decodesAheadOfWhatItShows() {
        XCTAssertEqual(SuggestionLength(tokenLimit: 1).decodeTokens, 5)
        XCTAssertEqual(SuggestionLength(tokenLimit: 6).decodeTokens, 12)
        XCTAssertEqual(SuggestionLength(tokenLimit: 16).decodeTokens, 32)
    }

    func test_suggestionLength_promptInstructionAndLabel() {
        XCTAssertEqual(SuggestionLength(tokenLimit: 1).promptInstruction, "Return only the next word.")
        XCTAssertEqual(SuggestionLength(tokenLimit: 8).promptInstruction, "Return only the next 6 words or fewer.")
        XCTAssertEqual(SuggestionLength(tokenLimit: 8).compactLabel, "8 tok")
    }

    // MARK: - SuggestionConfiguration

    func test_derivedLlamaPromptTokenBudget_subtractsOutputCeilingAndSafetyMarginFromContextWindow() {
        let expected = Int(LlamaRuntimeConfiguration.default.contextWindowTokens)
            - SuggestionConfiguration.llamaPromptOutputCeilingTokens
            - SuggestionConfiguration.llamaPromptSafetyMarginTokens

        XCTAssertEqual(SuggestionConfiguration.derivedLlamaPromptTokenBudget, expected)
        // The shipped configuration must use the derived value, not a stale literal.
        XCTAssertEqual(SuggestionConfiguration.standard.llamaPromptTokenBudget, expected)
    }
}
