import Foundation

/// File overview:
/// Ends a suggestion where the model stops being sure of it. Each generated token multiplies the
/// probability of the whole continuation (under the model's raw distribution); once the next token
/// would take that joint probability below the floor, decoding stops and the ghost keeps only the
/// text before it. A long ghost is usually right at the start and wrong further on, and a wrong
/// tail is hard to accept and distracting, so the length follows the model's certainty instead of
/// a fixed word count.
///
/// `nonisolated` because the decode loop calls it off the main actor.
nonisolated enum CertaintyStopPolicy {
    /// True when adding a token with `nextLogprob` takes the continuation's joint probability below
    /// `floor`. A floor of zero or less turns the stop off.
    static func dropsBelowFloor(sumLogprob: Double, nextLogprob: Double, floor: Double) -> Bool {
        guard floor > 0 else { return false }
        return sumLogprob + nextLogprob < log(floor)
    }

    /// The text to show when decoding stops before `rejectedPiece`. If that piece would have
    /// continued the last word ("tomor" + "row"), the half word is dropped so the ghost never ends
    /// inside a word. Chinese and Japanese have no spaces to find a word start, so their text is
    /// kept as generated.
    static func keptText(_ text: String, rejectedPiece: String) -> String {
        guard let last = text.last, let next = rejectedPiece.first,
              last.isLetter || last.isNumber, next.isLetter || next.isNumber,
              !SuggestionWords.isSpaceless(last)
        else {
            return trimmingTrailingWhitespace(text)
        }
        guard let wordStart = text.lastIndex(where: \.isWhitespace) else {
            return ""
        }
        return trimmingTrailingWhitespace(String(text[..<wordStart]))
    }

    private static func trimmingTrailingWhitespace(_ text: String) -> String {
        guard let end = text.lastIndex(where: { !$0.isWhitespace }) else {
            return ""
        }
        return String(text[...end])
    }
}
