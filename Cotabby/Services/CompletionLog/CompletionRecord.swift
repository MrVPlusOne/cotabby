import Foundation

/// File overview:
/// One logged completion request: what the model was given (the exact prompt and the inputs it was
/// built from), what it did (token by token), what the user saw, and what the user did next.
/// Stored as one JSON file per record by `CompletionLogStore`.
nonisolated struct CompletionRecord: Codable, Equatable, Identifiable, Sendable {
    /// The pieces the prompt was built from, so the viewer can show where each one landed.
    nonisolated struct Inputs: Codable, Equatable, Sendable {
        var typedText: String
        var textAfterCaret: String
        var screenText: String?
        var languageInstruction: String?
        /// "6 tokens"; older records hold the retired word-count preset ("2-4").
        var lengthPreset: String?
    }

    nonisolated struct Settings: Codable, Equatable, Sendable {
        var model: String?
        var temperature: Double
        var topK: Int
        var topP: Double
        var minP: Double
        var repetitionPenalty: Double
        var maxTokens: Int
    }

    nonisolated struct Output: Codable, Equatable, Sendable {
        var raw: String
        /// What the ghost showed; nil when nothing was shown.
        var shown: String?
        /// Why nothing (or less) was shown: the normalizer's suppression, or the overlay's reason.
        var hiddenReason: String?
        var latencyMilliseconds: Int
        /// When the first complete word was decoded, for streamed local requests.
        var firstWordMilliseconds: Int?
        var trace: GenerationTrace?
    }

    nonisolated struct Outcome: Codable, Equatable, Sendable {
        /// Text the user took from the suggestion with Tab.
        var acceptedText = ""
        /// What the user typed from this point on, once there was enough of it to compare.
        var typedNext: String?
        /// Why a shown suggestion went away before anything was accepted (the user typing past it,
        /// a dismissal, a focus or screen change), and how long it had been on screen.
        var hiddenBy: String?
        var visibleMilliseconds: Int?
        /// Background refills of this suggestion's buffer, how many could not continue it (should
        /// be none), and how many had to read its tokens again instead of resuming in place.
        var refills: Int?
        var droppedRefills: Int?
        var rereadRefills: Int?
    }

    /// Where the focused field sat in the screen capture, in Vision's unit space (origin bottom-left),
    /// so the screen text can be read and selected again from the stored image.
    nonisolated struct ScreenGeometry: Codable, Equatable, Sendable {
        var focusBounds: CGRect?
        var composerBounds: CGRect?
        var fieldBounds: CGRect?
    }

    /// A rerun of the recorded prompt from the viewer, with other settings or an edited prompt.
    nonisolated struct Replay: Codable, Equatable, Identifiable, Sendable {
        var id = UUID().uuidString
        var createdAt: Date
        var model: String?
        var certaintyFloor: Double
        /// Nil in replays from before the token limit.
        var tokenLimit: Int?
        var maxTokens: Int
        /// The prompt when it was edited; nil when the recorded prompt was used.
        var editedPrompt: String?
        var raw: String
        var shown: String
        var latencyMilliseconds: Int
        var trace: GenerationTrace?
    }

    var id: String
    /// Same prompt, model and settings: a repeat of one request is counted, not stored again.
    var dedupeKey: String
    var createdAt: Date
    var lastSeenAt: Date
    var seenCount = 1
    var applicationName: String
    var bundleIdentifier: String
    var windowTitle: String?
    var prompt: String
    var inputs: Inputs
    var settings: Settings
    var output: Output
    var outcome = Outcome()
    /// File name of the screen capture in the log's `images` folder.
    var screenshotFile: String?
    var screenGeometry: ScreenGeometry?
    /// Saved records are kept permanently, as a hand-picked evaluation set.
    var saved = false
    var savedAt: Date?
    /// When the record left the recent window and joined the automatically kept evaluation set;
    /// nil while it is recent. Only records that know what the user typed next are kept, each
    /// with its screen capture.
    var keptAt: Date?
    var comment = ""
    var replays: [Replay] = []

    /// The log folder the record lives in; saving takes precedence over being kept.
    enum Folder: String { case recent, kept, saved }

    var folder: Folder {
        saved ? .saved : keptAt != nil ? .kept : .recent
    }

    /// Whether what was shown is what the user went on to write.
    enum Judgment: Equatable {
        /// No suggestion was on screen.
        case nothingShown
        /// Shown, but the user has not typed enough after it yet (or moved on before they had).
        case unknown
        /// The whole suggestion, word for word, is how the user's text went on: they accepted it,
        /// or typed it themselves.
        case correct
        case incorrect
    }

    /// Judged on the whole suggestion, not only its first word: it is correct when the text the
    /// user accepted or typed next starts with exactly what was shown (leading spaces aside) and
    /// the word does not run on ("I" is not right when they typed "I'm").
    var judgment: Judgment {
        guard let shown = output.shown, !shown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .nothingShown
        }
        if Self.text(outcome.acceptedText, startsWith: shown) { return .correct }
        guard let typed = outcome.typedNext else { return .unknown }
        return Self.text(typed, startsWith: shown) ? .correct : .incorrect
    }

    private static func text(_ text: String, startsWith shown: String) -> Bool {
        let shown = shown.drop(while: \.isWhitespace)
        let text = text.drop(while: \.isWhitespace)
        guard !shown.isEmpty, text.hasPrefix(shown) else { return false }
        let next = text.dropFirst(shown.count).first
        let endsInWord = shown.last.map { $0.isLetter || $0.isNumber } ?? false
        return !(endsInWord && next.map { $0.isLetter || $0.isNumber || "'’".contains($0) } == true)
    }

    /// The token limit the suggestion was shown with; an older record's word-count preset is read
    /// as its token-limit equivalent.
    var tokenLimit: Int {
        guard let preset = inputs.lengthPreset else { return 6 }
        if preset.hasSuffix(" tokens"), let limit = Int(preset.dropLast(" tokens".count)) { return limit }
        return SuggestionLength.presetTokenLimits[preset] ?? 6
    }

    /// Markdown for pasting into a chat with an AI to analyse the completion.
    var markdown: String {
        var lines = [
            "## Completion \(id.prefix(8)): \(applicationName)\(windowTitle.map { " · \($0)" } ?? "")",
            "",
            "- Time: \(ISO8601DateFormatter().string(from: createdAt)) (seen \(seenCount)x)",
            "- Model: \(settings.model ?? "unknown"), certainty floor \(output.trace.map { "\(Int($0.certaintyFloor * 100))%" } ?? "n/a"), "
                + "length \(inputs.lengthPreset ?? "n/a"), max tokens \(settings.maxTokens)",
            "- Shown: \(output.shown.map { "`\($0)`" } ?? "nothing") \(output.hiddenReason.map { "(\($0))" } ?? "")",
            "- Stop reason: \(output.trace?.stopReason ?? "n/a"); prompt \(output.trace?.promptTokens ?? 0) tokens, "
                + "\(output.trace?.reusedPromptTokens ?? 0) reused\(output.trace?.rebuildReason.map { " (reread: \($0))" } ?? ""); "
                + "\(output.latencyMilliseconds) ms",
            "- Accepted: `\(outcome.acceptedText)`; typed next: \(outcome.typedNext.map { "`\($0)`" } ?? "unknown")"
        ]
        if let hiddenBy = outcome.hiddenBy {
            lines.append("- Went away after \(outcome.visibleMilliseconds ?? 0) ms: \(hiddenBy)")
        }
        if !comment.isEmpty { lines.append("- Comment: \(comment)") }
        if let trace = output.trace {
            let tokens = trace.tokens.map { "`\($0.text)` \(String(format: "%.0f%%", $0.probability * 100))" }
            lines.append("- Tokens: " + tokens.joined(separator: " · ")
                + (trace.rejected.map { " · stopped before `\($0.text)` \(String(format: "%.0f%%", $0.probability * 100))" } ?? ""))
        }
        lines += ["", "### Prompt", "", "````", prompt, "````"]
        for replay in replays {
            lines.append("- Replay (\(replay.model ?? "model"), floor \(Int(replay.certaintyFloor * 100))%"
                + "\(replay.editedPrompt == nil ? "" : ", edited prompt")): `\(replay.shown)`")
        }
        return lines.joined(separator: "\n")
    }
}
