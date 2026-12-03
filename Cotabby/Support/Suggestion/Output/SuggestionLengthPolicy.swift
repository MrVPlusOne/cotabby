import Foundation

/// File overview:
/// Keeps every suggestion inside the user's word-count preset so consecutive ghosts read as the same
/// kind of thing: a phrase of a handful of words, not one word now and a full sentence next.
///
/// Length varied for two reasons. Decoding stopped at the first sentence end even one word in
/// ("report."), and otherwise ran to the token budget, which at the preset's upper bound could
/// spill a word or two past it. The decode side now waits for the preset's minimum before a
/// sentence end may stop it (see `DecodeStopPolicy`); this policy handles the top: text past the
/// maximum is cut at a word boundary, and when a clause boundary exists inside the window the cut
/// prefers it so the ghost ends where a reader would pause.
enum SuggestionLengthPolicy {
    /// Punctuation after which a suggestion may end early inside the window.
    private static let clauseBoundaries: Set<Character> = [
        ",", ";", ":", ".", "!", "?", "\u{2014}", "\u{2013}",
        "\u{FF0C}", "\u{3001}", "\u{FF1B}", "\u{FF1A}", "\u{3002}", "\u{FF01}", "\u{FF1F}"
    ]

    /// Returns `text` trimmed to at most `maximum` words (leading whitespace preserved). When at least
    /// `minimum` words fit before a clause boundary that lies inside the window, the text ends there.
    /// With `endsAtPunctuation` ("Next word", including the words decoded ahead) the text ends before
    /// the first punctuation after a word ("office", not "office."): that punctuation is often wrong,
    /// and the user would rather type it than accept it. Punctuation leading the first word stays
    /// (", and", "，当我"): the model is sure a comma comes next, and cutting it left nothing to show.
    /// Apostrophes and hyphens inside a word stay.
    static func trimmed(_ text: String, minimum: Int, maximum: Int, endsAtPunctuation: Bool = false) -> String {
        let kept = withinWordWindow(text, minimum: minimum, maximum: maximum)
        guard endsAtPunctuation else { return kept }
        var end = kept.startIndex
        var index = kept.startIndex
        while index < kept.endIndex {
            let character = kept[index]
            let next = kept.index(after: index)
            if character.isLetter || character.isNumber {
                end = next
            } else if !character.isWhitespace, end > kept.startIndex {
                let insideWord = "'’-".contains(character) && end == index
                    && next < kept.endIndex && (kept[next].isLetter || kept[next].isNumber)
                guard insideWord else { break }
            }
            index = next
        }
        return String(kept[..<end])
    }

    private static func withinWordWindow(_ text: String, minimum: Int, maximum: Int) -> String {
        guard maximum > 0 else { return text }
        let text = endingAtSpaceBetweenChineseCharacters(text)
        let words = SuggestionWords.ranges(in: text)
        guard words.count > maximum else {
            return text
        }
        // Prefer a clause boundary between the minimum and the maximum word, latest first.
        for index in stride(from: maximum - 1, through: max(minimum, 1) - 1, by: -1) where index < words.count {
            let end = words[index].upperBound
            if let last = text[words[index]].last, clauseBoundaries.contains(last) {
                return String(text[..<end])
            }
        }
        return String(text[..<words[maximum - 1].upperBound])
    }

    /// Chinese and Japanese prose puts no spaces between words or after its full-width punctuation.
    /// When a model writes one between two such characters ("不错的 虽然剧情", "谢谢！  优化"), it is
    /// starting a new clause where a comma belongs, or drifting into chat scaffolding, so the ghost
    /// ends before the space. A space at the very start (a fresh word boundary) is kept.
    private static func endingAtSpaceBetweenChineseCharacters(_ text: String) -> String {
        var previous: Character?
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            let next = text.index(after: index)
            let isSpace = character == " " || character == "\u{3000}"
            if isSpace, let previous, SuggestionWords.isSpaceless(previous) || isFullWidthPunctuation(previous),
               let following = text[next...].first(where: { $0 != " " && $0 != "\u{3000}" }),
               SuggestionWords.isSpaceless(following) {
                return String(text[..<index])
            }
            previous = character
            index = next
        }
        return text
    }

    /// CJK symbols and punctuation (`。`, `、`, `「`) and full-width forms (`，`, `！`, `？`).
    private static func isFullWidthPunctuation(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first else {
            return false
        }
        return (0x3000...0x303F).contains(scalar.value) || (0xFF01...0xFF0F).contains(scalar.value)
            || (0xFF1A...0xFF1F).contains(scalar.value)
    }
}
