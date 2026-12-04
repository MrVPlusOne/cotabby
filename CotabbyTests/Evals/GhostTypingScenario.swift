import Foundation

/// File overview:
/// The typing scenario and checks of Cotabby's ghost end-to-end test, shared by its two drivers:
/// `GhostTypingEndToEndTests` (in process: the real coordinator and model behind a simulated field,
/// no keyboard or focus needed) and `scripts/e2e/GhostE2E.swift` (real keystrokes into a real window
/// against the installed app). Both hand the scenario a `GhostTypingSurface`; the scenario types,
/// presses Tab, watches every ghost presented, and reports what a person would have seen go wrong:
/// a ghost that settles on one word or none, words that change once shown, a Tab that inserts
/// anything but what was shown, and a buffer that runs dry without a refill.
///
/// Plain Foundation and no Cotabby types, so the keyboard driver compiles it with `swiftc` outside
/// the Xcode project.

/// One presentation of the ghost: the text shown, or nil when it was hidden.
struct GhostPresentation {
    let time: Double
    let text: String?
}

/// A field someone types into with Cotabby's ghost beside it.
@MainActor
protocol GhostTypingSurface: AnyObject {
    /// Every presentation so far, oldest first. Up to date after `refresh()`.
    var presentations: [GhostPresentation] { get }
    /// The field's text up to the caret, which stays at the end.
    var textBeforeCaret: String { get }
    /// Picks up what happened since the last call (new presentations, the host's own updates).
    func refresh()
    func press(_ character: Character) async throws
    func pressTab() async throws
}

/// Everything a run observed, and the failures found in it.
struct GhostTypingReport: Encodable {
    struct Checkpoint: Encodable {
        let label: String
        let textBeforeCaret: String
        let ghost: String?
        /// From the last key to the first ghost shown after it.
        let firstGhostMilliseconds: Double?
    }

    struct Step: Encodable {
        let kind: String
        let shownBefore: String?
        let input: String
        let shownAfter: String?
    }

    var checkpoints: [Checkpoint] = []
    var steps: [Step] = []
    var failures: [String] = []
    var aborted: String?
    var passed = false

    /// A short human-readable account: every check, then the failures.
    var summary: String {
        var lines = checkpoints.map { checkpoint in
            let latency = checkpoint.firstGhostMilliseconds.map { String(format: "%5.0f ms", $0) } ?? "        "
            return "\(checkpoint.label.padding(toLength: 26, withPad: " ", startingAt: 0)) \(latency)  "
                + "…\(checkpoint.textBeforeCaret.suffix(30).debugDescription) -> \(checkpoint.ghost?.debugDescription ?? "nil")"
        }
        let tabs = steps.filter { $0.kind == "tab" }.count
        lines.append("\(checkpoints.count) checks, \(steps.count - tabs) typed-through keys, \(tabs) Tabs")
        if let aborted { lines.append("ABORTED: \(aborted)") }
        lines += failures.map { "FAIL: \($0)" }
        lines.append(passed ? "PASSED" : "FAILED")
        return lines.joined(separator: "\n")
    }
}

/// Types the scenario into a surface and checks what the ghost shows.
@MainActor
final class GhostTypingScenario {
    /// What the field holds before the run.
    static let prefill = """
    Notes from Thursday's sync

    We agreed to ship the new onboarding flow next week. Before that, I want to double check the copy \
    on the welcome screen and make sure the analytics events fire correctly.
    """

    /// Each phrase is typed, then the ghost is checked, typed through for one word, and accepted
    /// three times with Tab; the next phrase then diverges from whatever was shown. The phrases stop
    /// mid-word and at word ends, where the one-word ghost was reported.
    static let phrases = [
        "Ok let me t",
        "I think we should move the review to next w",
        "Can you take a look at the",
        "It might be worth trying a bit diff",
        "Thanks for the quick rev",
        "The main thing I am worried about is",
        "Let me know if you have any quest",
        "We can also sch"
    ]

    private let surface: GhostTypingSurface
    private let phrases: [String]
    private let typingInterval: Double
    private var report = GhostTypingReport()
    private var lastKeyTime = 0.0

    init(surface: GhostTypingSurface, phraseLimit: Int? = nil, typingInterval: Double = 0.09) {
        self.surface = surface
        phrases = Array(Self.phrases.prefix(phraseLimit ?? Self.phrases.count))
        self.typingInterval = typingInterval
    }

    func run() async -> GhostTypingReport {
        do {
            try await warmUp()
            for (index, phrase) in phrases.enumerated() {
                try await cycle(phrase, index: index)
            }
        } catch {
            report.aborted = "\(error)"
        }
        evaluate()
        return report
    }

    private var current: String? { surface.presentations.last?.text }

    // MARK: Scenario

    /// The model may still be loading; nothing is checked until a ghost has appeared once.
    private func warmUp() async throws {
        try await type(" Also")
        let deadline = now() + 90
        while now() < deadline {
            surface.refresh()
            if current != nil { return }
            await pause(0.1)
        }
        throw GhostTypingScenarioError.noGhost
    }

    private func cycle(_ phrase: String, index: Int) async throws {
        try await type(" " + phrase)
        await checkpoint("phrase \(index + 1)")
        try await typeThroughFirstWord()
        await checkpoint("phrase \(index + 1) typed through")
        for _ in 0..<3 {
            try await acceptWithTab()
            await pause(0.35)
        }
        await checkpoint("phrase \(index + 1) after Tabs")
    }

    /// Reads the ghost once it has stopped changing and records it.
    private func checkpoint(_ label: String) async {
        let lastKey = lastKeyTime
        let ghost = await settle()
        let firstGhost = surface.presentations.first { $0.time >= lastKey && $0.text != nil }
        report.checkpoints.append(.init(
            label: label,
            textBeforeCaret: String(surface.textBeforeCaret.suffix(60)),
            ghost: ghost,
            firstGhostMilliseconds: firstGhost.map { ($0.time - lastKey) * 1000 }
        ))
    }

    /// Types the ghost's leading characters up to the end of its first word, one key at a time, and
    /// checks after each that the ghost still shows the rest of what it showed.
    private func typeThroughFirstWord() async throws {
        surface.refresh()
        guard let shown = current else { return }
        let leading = shown.prefix { $0 == " " }
        let word = shown.dropFirst(leading.count).prefix { !$0.isWhitespace }
        for character in leading + word {
            surface.refresh()
            guard let before = current, before.first == character else { return }
            let count = surface.presentations.count
            try await press(character)
            await settleAfterKey(since: count)
            let after = current
            let rest = String(before.dropFirst())
            report.steps.append(.init(kind: "type", shownBefore: before, input: String(character), shownAfter: after))
            if !rest.isEmpty, surface.presentations[count...].contains(where: { $0.text == nil }) {
                report.failures.append("Typing through \"\(character)\" hid the ghost \"\(before)\" for a moment")
            }
            if !rest.isEmpty, !(after ?? "").hasPrefix(rest) {
                report.failures.append("Typing through \"\(character)\" changed the ghost from \"\(before)\" to \"\(after ?? "<hidden>")\"")
            }
            await pause(typingInterval)
        }
    }

    /// Presses Tab and checks it inserted what the ghost showed, kept the rest of the ghost as it
    /// was, and that an emptied ghost is refilled.
    private func acceptWithTab() async throws {
        // A person presses Tab only when something is shown; with nothing shown the field would take
        // a real Tab.
        guard let before = await waitForGhost(timeout: 1) else {
            report.failures.append("No ghost to accept after \"…\(surface.textBeforeCaret.suffix(30))\"")
            return
        }
        let fieldBefore = surface.textBeforeCaret
        let count = surface.presentations.count
        try await surface.pressTab()
        lastKeyTime = now()
        await settleAfterKey(since: count)
        let inserted = surface.textBeforeCaret.hasPrefix(fieldBefore)
            ? String(surface.textBeforeCaret.dropFirst(fieldBefore.count)) : "<field rewritten>"
        var after = current
        let rest = String(before.dropFirst(inserted.count))
        if rest.isEmpty, after == nil {
            // Tab took everything shown: the refill should bring the next words shortly.
            after = await waitForGhost(timeout: 1.5)
            if after == nil { report.failures.append("No refill after Tab took the last shown words \"\(before)\"") }
        }
        report.steps.append(.init(kind: "tab", shownBefore: before, input: inserted, shownAfter: after))
        if inserted.contains("\t") {
            report.failures.append("Tab went to the field instead of accepting \"\(before)\"")
        } else if inserted.isEmpty {
            report.failures.append("Tab inserted nothing while the ghost showed \"\(before)\"")
        } else if !before.hasPrefix(inserted) {
            report.failures.append("Tab inserted \"\(inserted)\" but the ghost showed \"\(before)\"")
        } else if !rest.isEmpty, !(after ?? "").hasPrefix(rest) {
            report.failures.append("Tab changed the ghost from \"\(before)\" to \"\(after ?? "<hidden>")\"")
        }
    }

    /// A settled ghost must exist and show more than one word, unless that word ends a sentence.
    private func evaluate() {
        for checkpoint in report.checkpoints {
            let at = "\(checkpoint.label), after \"…\(checkpoint.textBeforeCaret.suffix(30))\""
            guard let ghost = checkpoint.ghost else {
                report.failures.append("No ghost at \(at)")
                continue
            }
            let words = ghost.split(whereSeparator: \.isWhitespace)
            if words.count <= 1, !ghost.hasSuffix("."), !ghost.hasSuffix("?"), !ghost.hasSuffix("!") {
                report.failures.append("One-word ghost \"\(ghost)\" at \(at)")
            }
        }
        report.passed = report.aborted == nil && report.failures.isEmpty
    }

    // MARK: Waiting on the ghost

    /// Waits until the ghost has not changed for 0.6 s while showing text, or 3 s pass.
    private func settle() async -> String? {
        let start = now()
        var seen = -1
        var changedAt = start
        while true {
            surface.refresh()
            if surface.presentations.count != seen {
                seen = surface.presentations.count
                changedAt = now()
            }
            if current != nil, now() - changedAt >= 0.6 { return current }
            if now() - start >= 3 { return current }
            await pause(0.02)
        }
    }

    /// After a key: waits for the first reaction, then until it has been quiet for 0.15 s.
    private func settleAfterKey(since count: Int) async {
        let start = now()
        var seen = count
        var changedAt = start
        while now() - start < 1 {
            surface.refresh()
            if surface.presentations.count != seen {
                seen = surface.presentations.count
                changedAt = now()
            }
            if seen > count, now() - changedAt >= 0.15 { return }
            await pause(0.02)
        }
    }

    private func waitForGhost(timeout: Double) async -> String? {
        let deadline = now() + timeout
        while now() < deadline {
            surface.refresh()
            if let current { return current }
            await pause(0.02)
        }
        return nil
    }

    // MARK: Keys

    private func type(_ text: String) async throws {
        for character in text {
            try await press(character)
            await pause(typingInterval)
        }
    }

    private func press(_ character: Character) async throws {
        try await surface.press(character)
        lastKeyTime = now()
    }

    private func now() -> Double { Date().timeIntervalSince1970 }

    private func pause(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }
}

enum GhostTypingScenarioError: Error, CustomStringConvertible {
    case noGhost

    var description: String { "No ghost appeared within 90 s of typing." }
}
