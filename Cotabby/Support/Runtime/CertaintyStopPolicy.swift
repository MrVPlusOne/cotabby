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
    /// The text to end on when the next token (`rejectedPiece`, with `nextLogprob`) would take the
    /// continuation below the options' floor, or nil to keep decoding. With `keepsFirstWord`, a suggestion is
    /// never cut before its first whole word: one word costs little to ignore, and an empty field
    /// says less than a single plausible guess. The model's own end-of-text stop still applies.
    static func endingText(
        _ text: String,
        rejectedPiece: String,
        sumLogprob: Double,
        nextLogprob: Double,
        options: LlamaGenerationOptions
    ) -> String? {
        guard dropsBelowFloor(sumLogprob: sumLogprob, nextLogprob: nextLogprob, floor: options.sequenceProbabilityFloor) else {
            return nil
        }
        let kept = keptText(text, rejectedPiece: rejectedPiece)
        // Punctuation alone ("," or "。") is not a word worth showing.
        if options.keepsFirstWord, !kept.contains(where: { $0.isLetter || $0.isNumber }) {
            return nil
        }
        return kept
    }

    /// True when adding a token with `nextLogprob` takes the continuation's joint probability below
    /// `floor`. A floor of zero or less turns the stop off.
    static func dropsBelowFloor(sumLogprob: Double, nextLogprob: Double, floor: Double) -> Bool {
        guard floor > 0 else { return false }
        return sumLogprob + nextLogprob < log(floor)
    }

    /// The text to show when decoding stops before `rejectedPiece`. If that piece would have
    /// continued the last word ("tomor" + "row", "明" + "天"), the half word is dropped so the ghost
    /// never ends inside a word. Chinese and Japanese have no spaces, so their word start comes from
    /// ICU segmentation of the text with the rejected piece joined on.
    static func keptText(_ text: String, rejectedPiece: String) -> String {
        guard let last = text.last, let next = rejectedPiece.first,
              isWordCharacter(last), isWordCharacter(next)
        else {
            return trimmingTrailingWhitespace(text)
        }
        if SuggestionWords.isSpaceless(last) || SuggestionWords.isSpaceless(next) {
            return trimmingTrailingWhitespace(String(text[..<segmentedWordStart(text, rejectedPiece: rejectedPiece)]))
        }
        guard let wordStart = text.lastIndex(where: \.isWhitespace) else {
            return ""
        }
        return trimmingTrailingWhitespace(String(text[..<wordStart]))
    }

    /// The start of the segmented word that `rejectedPiece` would continue, or the end of `text`
    /// when the piece starts a new word.
    private static func segmentedWordStart(_ text: String, rejectedPiece: String) -> String.Index {
        let joined = text + rejectedPiece
        let boundary = text.count
        var start = text.endIndex
        let all = joined.startIndex..<joined.endIndex
        joined.enumerateSubstrings(in: all, options: [.byWords, .substringNotRequired]) { _, range, _, stop in
            let lower = joined.distance(from: joined.startIndex, to: range.lowerBound)
            let upper = joined.distance(from: joined.startIndex, to: range.upperBound)
            if lower < boundary, upper > boundary {
                start = text.index(text.startIndex, offsetBy: lower)
                stop = true
            } else if lower >= boundary {
                stop = true
            }
        }
        return start
    }

    /// Letters, digits, and the apostrophes and hyphens inside words ("don't", "well-known").
    private static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || "'’-".contains(character)
    }

    private static func trimmingTrailingWhitespace(_ text: String) -> String {
        guard let end = text.lastIndex(where: { !$0.isWhitespace }) else {
            return ""
        }
        return String(text[...end])
    }
}
