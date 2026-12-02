import Foundation

/// File overview:
/// Where a prompt section is cut when it no longer fits. Cutting at an exact character count moves
/// the cut on every keystroke: the caret prefix keeps its last N characters, so its start moved, and
/// the screen text before it shrank by a character each time the prefix grew. Every byte after a
/// change is decoded again, and on hybrid models (whose cache restores only near the prompt tail)
/// that meant rebuilding the whole prompt: seconds per keystroke in a long document.
///
/// Here the cut sits on a grid of `chunk` characters counted from the kept end of the text, moved to
/// the nearest line break (else sentence end, else space) inside the kept part. It is a pure function
/// of the text and the cap, so it holds still while the user types and jumps by about a chunk once
/// per chunk of change, keeping between `maxCount - 2 * chunk` and `maxCount` characters. Grids
/// finer than `minimumChunk` have nothing stable to align to and cut exactly, as before.
nonisolated enum StableTextWindow {
    static let minimumChunk = 64

    /// The last at most `maxCount` characters of `text`, starting just after a divider.
    static func suffix(_ text: String, keepingAtMost maxCount: Int, chunk: Int) -> String {
        String(text[start(of: text, keepingAtMost: maxCount, chunk: chunk)...])
    }

    /// The first at most `maxCount` characters of `text`, ending at a divider.
    static func prefix(_ text: String, keepingAtMost maxCount: Int, chunk: Int) -> String {
        let count = text.count
        guard count > maxCount else { return text }
        let keep = max(0, maxCount)
        guard chunk >= minimumChunk, keep >= chunk else { return String(text.prefix(keep)) }
        let gridEnd = text.index(text.startIndex, offsetBy: keep / chunk * chunk)
        let searchStart = text.index(gridEnd, offsetBy: -chunk)
        return String(text[..<(lastDividerEnd(in: text, from: searchStart, to: gridEnd) ?? gridEnd)])
    }

    static func start(of text: String, keepingAtMost maxCount: Int, chunk: Int) -> String.Index {
        let count = text.count
        let excess = count - max(0, maxCount)
        guard excess > 0 else { return text.startIndex }
        let aligned = (excess + chunk - 1) / max(chunk, 1) * chunk
        guard chunk >= minimumChunk, aligned < count else { return text.index(text.startIndex, offsetBy: excess) }
        let gridStart = text.index(text.startIndex, offsetBy: aligned)
        let searchEnd = text.index(gridStart, offsetBy: min(chunk, count - aligned))
        return firstDividerEnd(in: text, from: gridStart, to: searchEnd) ?? gridStart
    }

    /// Just past the first line break in `text[from..<to]`, else the first sentence end, else the
    /// first whitespace; nil when there is none.
    private static func firstDividerEnd(in text: String, from: String.Index, to end: String.Index) -> String.Index? {
        let ends = DividerEnds(in: text, from: from, to: end)
        return ends.lineBreaks.first ?? ends.sentenceEnds.first ?? ends.spaces.first
    }

    /// Just past the last line break in `text[from..<to]`, else the last sentence end, else the last
    /// whitespace; nil when there is none.
    private static func lastDividerEnd(in text: String, from: String.Index, to end: String.Index) -> String.Index? {
        let ends = DividerEnds(in: text, from: from, to: end)
        return ends.lineBreaks.last ?? ends.sentenceEnds.last ?? ends.spaces.last
    }

    /// Positions just past each divider in a range, by strength.
    private struct DividerEnds {
        var lineBreaks: [String.Index] = []
        var sentenceEnds: [String.Index] = []
        var spaces: [String.Index] = []

        init(in text: String, from: String.Index, to end: String.Index) {
            var index = from
            while index < end {
                let character = text[index]
                let next = text.index(after: index)
                if character.isNewline {
                    lineBreaks.append(next)
                } else if "。！？".contains(character) || (".!?".contains(character) && next < end && text[next].isWhitespace) {
                    sentenceEnds.append(next)
                } else if character.isWhitespace {
                    spaces.append(next)
                }
                index = next
            }
        }
    }
}
