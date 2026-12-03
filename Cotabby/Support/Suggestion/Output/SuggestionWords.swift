import Foundation

/// File overview:
/// The words of a suggestion, as the length rules count them. Space-delimited text splits on
/// whitespace. A run of Chinese or Japanese has no spaces, so it splits with ICU word breaking, the
/// same segmentation one Tab accepts (`SuggestionSessionReconciler.nextAcceptanceChunk`). Without
/// this a Chinese suggestion is always one "word", so the word-count preset can neither stop
/// decoding at a sentence end nor trim the ghost, and Chinese suggestions ran on into the next
/// sentence.
///
/// `nonisolated` because the decode loop (`DecodeStopPolicy`) calls it off the main actor.
nonisolated enum SuggestionWords {
    /// Word ranges in order. Punctuation between two segmented words belongs to the word before
    /// it, so a clause boundary such as `，` or `。` ends a word just as `,` does in English.
    /// Punctuation leading the text belongs to the first word (", and" is one word), so a comma
    /// the model puts first neither counts as a word nor completes one.
    static func ranges(in text: String) -> [Range<String.Index>] {
        var ranges: [Range<String.Index>] = []
        var index = text.startIndex
        while index < text.endIndex {
            if text[index].isWhitespace {
                index = text.index(after: index)
                continue
            }
            var end = index
            while end < text.endIndex, !text[end].isWhitespace {
                end = text.index(after: end)
            }
            if text[index..<end].contains(where: isSpaceless) {
                ranges += segmented(text, index..<end)
            } else {
                ranges.append(index..<end)
            }
            index = end
        }
        if ranges.count > 1, !text[ranges[0]].contains(where: { $0.isLetter || $0.isNumber }) {
            ranges[0...1] = [ranges[0].lowerBound..<ranges[1].upperBound]
        }
        return ranges
    }

    /// Whether `text` holds a whole first word: something (a space, punctuation, the next word)
    /// follows it, so decoding has moved past it and it will not grow.
    static func hasCompleteFirstWord(_ text: String) -> Bool {
        guard let first = ranges(in: text).first else { return false }
        let rest = text[first.upperBound...]
        if !rest.isEmpty { return true }
        // Segmentation attaches punctuation to the word before it: "office." is one range.
        return text[first].last.map { !$0.isLetter && !$0.isNumber } ?? false
    }

    /// Han ideographs, Hiragana and Katakana: the scripts written without spaces between words.
    static func isSpaceless(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first else {
            return false
        }
        return scalar.properties.isIdeographic || (0x3040...0x30FF).contains(scalar.value)
    }

    private static func segmented(_ text: String, _ token: Range<String.Index>) -> [Range<String.Index>] {
        var starts: [String.Index] = []
        text.enumerateSubstrings(in: token, options: [.byWords, .substringNotRequired]) { _, range, _, _ in
            starts.append(range.lowerBound)
        }
        guard !starts.isEmpty else {
            return [token]
        }
        // Each word runs to the next word's start, carrying the punctuation that follows it; the
        // first also takes any punctuation that leads the token.
        starts[0] = token.lowerBound
        return starts.indices.map { offset in
            starts[offset]..<(offset + 1 < starts.count ? starts[offset + 1] : token.upperBound)
        }
    }
}
