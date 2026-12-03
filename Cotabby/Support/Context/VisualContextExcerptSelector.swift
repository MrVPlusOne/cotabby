import CoreGraphics
import Foundation

/// Pure selection policy between OCR and prompting. The screenshot generator supplies cleaned
/// lines and the focused field's normalized bounds; this helper keeps nearby conversation/document
/// text ahead of distant window chrome, then orders what it keeps so the text nearest the field
/// ends the excerpt (see `promptOrder`). It owns no tasks or history.
nonisolated enum VisualContextExcerptSelector {
    /// A ranked OCR line exists only during selection; its index restores reading order.
    private struct Candidate {
        let index: Int
        let text: String
        let score: Double
        let bounds: CGRect?
    }

    static func select(
        lines: [OCRTextHygiene.OCRLine],
        fieldText: String,
        focusBounds: CGRect?,
        composerBounds: CGRect? = nil,
        maxCharacters: Int
    ) -> String {
        guard maxCharacters > 0 else { return "" }
        var seen = Set<String>()
        let candidates = lines.enumerated().compactMap { index, line -> Candidate? in
            if let bounds = line.boundingBox, let focus = focusBounds,
               isComposerLine(bounds, focus: focus, composer: composerBounds) {
                return nil
            }
            let cleaned = OCRTextHygiene.clean(lines: [line], fieldText: fieldText, maxChars: maxCharacters)
            // Confidence/line hygiene has already removed corrupt recognition. The legacy
            // token-level OCR filter drops every number and unrecognized English word, erasing
            // deadlines, amounts and names. Preserve those facts in the richer local excerpt.
            let text = PromptContextSanitizer.sanitize(cleaned)
            guard !text.isEmpty, seen.insert(text.lowercased()).inserted else { return nil }
            let score: Double
            if let bounds = line.boundingBox, let focus = focusBounds {
                // A neighboring message in the editor's column outranks a equally close sidebar.
                score = abs(bounds.midY - focus.midY) + (sharesColumn(bounds, with: focus) ? 0 : 1)
            } else {
                // OCR arrives in reading order. Without geometry, favor the latest visible lines
                // rather than spending the entire budget on the top toolbar and oldest messages.
                score = -Double(index)
            }
            return Candidate(index: index, text: text, score: score, bounds: line.boundingBox)
        }
        var remaining = maxCharacters
        var selected: [Candidate] = []
        for candidate in candidates.sorted(by: { $0.score == $1.score ? $0.index < $1.index : $0.score < $1.score }) {
            let index = candidate.index
            let text = candidate.text
            let separator = selected.isEmpty ? 0 : 1
            guard remaining > separator else { break }
            if text.count + separator <= remaining {
                selected.append(candidate)
                remaining -= text.count + separator
            } else if selected.isEmpty {
                selected.append(Candidate(index: index, text: String(text.prefix(remaining)), score: candidate.score,
                                          bounds: candidate.bounds))
                remaining = 0
            }
        }
        return promptOrder(selected, focus: focusBounds).map(\.text).joined(separator: "\n")
    }

    /// The prompt is continued from its end, so the text nearest the field goes last. OCR reads the
    /// window row by row across every column, which put a sidebar's last line after the message
    /// right above the field, and mixed a left sidebar's lines into a right panel's paragraphs.
    /// Lines outside the field's column are gathered into the columns they sit in, and each column
    /// reads top down, farthest from the field first; then come the field's column's lines below
    /// the field, then those above it, so the excerpt ends with the line just above the field. A
    /// navigation sidebar and the pane beside it used to share one group ("left of the field") and
    /// alternate line by line, unreadable. Without geometry the reading order stands.
    private static func promptOrder(_ selected: [Candidate], focus: CGRect?) -> [Candidate] {
        guard let focus else { return selected.sorted { $0.index < $1.index } }
        let columns = otherColumns(selected.compactMap(\.bounds).filter { !sharesColumn($0, with: focus) })
            .sorted { abs($0.midX - focus.midX) > abs($1.midX - focus.midX) }
        func group(_ bounds: CGRect) -> Int {
            guard sharesColumn(bounds, with: focus) else {
                return columns.firstIndex { sharesColumn(bounds, with: $0) } ?? 0
            }
            return columns.count + (bounds.midY < focus.midY ? 0 : 1)
        }
        return selected.sorted { lhs, rhs in
            // Lines without a box keep their reading order at the start.
            guard let left = lhs.bounds, let right = rhs.bounds else {
                return lhs.bounds == nil && rhs.bounds == nil ? lhs.index < rhs.index : lhs.bounds == nil
            }
            if group(left) != group(right) { return group(left) < group(right) }
            // Vision's y grows upward, so top-down order is descending y.
            if left.midY != right.midY { return left.midY > right.midY }
            return lhs.index < rhs.index
        }
    }

    /// The horizontal spans of the columns `boxes` sit in, widest lines first so a column's body
    /// text defines it and its short lines join it. A line joins the first column it shares by
    /// `sharesColumn`, which widens to cover it; a line sharing none starts a column.
    private static func otherColumns(_ boxes: [CGRect]) -> [CGRect] {
        var columns: [CGRect] = []
        for box in boxes.sorted(by: { $0.width > $1.width }) {
            if let index = columns.firstIndex(where: { sharesColumn(box, with: $0) }) {
                let column = columns[index]
                columns[index] = CGRect(x: min(column.minX, box.minX), y: 0,
                                        width: max(column.maxX, box.maxX) - min(column.minX, box.minX), height: 1)
            } else {
                columns.append(CGRect(x: box.minX, y: 0, width: box.width, height: 1))
            }
        }
        return columns
    }

    /// Whether an OCR line is in the field's column: their horizontal overlap is at least half of
    /// the narrower of the two. Touching the field's edge is not enough. A popover editor covers
    /// the text behind it, and OCR reads that text as fragments ending at the popover's edge; with
    /// any overlap counting, those fragments joined the field's column and ended the prompt,
    /// mixed line by line into the quoted text the user was replying to.
    static func sharesColumn(_ bounds: CGRect, with focus: CGRect) -> Bool {
        let overlap = min(bounds.maxX, focus.maxX) - max(bounds.minX, focus.minX)
        return overlap >= 0.5 * min(bounds.width, focus.width)
    }

    /// Whether an OCR line belongs to the composer: the caret line, the field below it, or the
    /// field's own chrome directly beneath it, in the field's column (Vision's bottom-left space,
    /// so "below" is a smaller y). That region holds a copy of the draft read before the latest
    /// keystrokes (so the field-text strip cannot match it) and the composer's toolbar. Ranked
    /// first by proximity, it led the excerpt, and a base model continued the draft by copying what
    /// followed it on screen: "what is in USA" became "what is in USA 4 5.6 Sol", the attachment
    /// icon and model picker under ChatGPT's composer. The field's text reaches the prompt through
    /// Accessibility, so nothing is lost.
    ///
    /// The drop stops at `composer.minY` (the field's bottom edge plus a chrome band) instead of
    /// running to the bottom of the window: a reply box can sit above what it answers (YouTube
    /// comments, top-posted forum replies), and that thread is the context the user is replying to.
    /// Without composer geometry only the caret line itself is treated as the composer.
    static func isComposerLine(_ bounds: CGRect, focus: CGRect, composer: CGRect?) -> Bool {
        let sameColumn = bounds.maxX >= focus.minX && bounds.minX <= focus.maxX
        // `min` keeps the caret line dropped even when AX reports a field frame that does not
        // contain the caret (AX geometry is eventually consistent), which would invert the band.
        let composerBottom = min(composer?.minY ?? focus.minY, focus.minY)
        return sameColumn && bounds.midY <= focus.maxY && bounds.midY >= composerBottom
    }
}
