import Foundation

/// Decides, during decoding, whether the completion accumulated so far should stop generation
/// before the token budget.
///
/// Decoding otherwise runs to the budget, which is what a suggestion needs: the ghost shows a fixed
/// number of tokens and keeps the rest ready for the words after them (`SuggestionLength`), so a
/// sentence end is no reason to stop. The one early stop is a chat-template stop marker
/// (`<|im_end|>` and friends): the normalizer truncates the visible text at the first such marker,
/// so everything generated past it is discarded work. No minimum-token guard: a marker means the
/// model believes the turn is over, no matter how early it appears.
///
/// The check inspects only the already-accumulated string (at most a few hundred characters), so it
/// adds no per-token vocabulary work in the decode loop.
nonisolated enum DecodeStopPolicy {
    static func containsScaffoldingStopMarker(_ text: String) -> Bool {
        // Cheap pre-filter: every stop marker starts with "<", so most prose never reaches the
        // per-marker scan.
        guard text.contains("<") else { return false }
        return ControlTokenMarkers.stopMarkers.contains { text.contains($0) }
    }
}
