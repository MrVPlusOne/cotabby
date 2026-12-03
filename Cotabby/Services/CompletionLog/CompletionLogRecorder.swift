import AppKit
import Combine
import Foundation

/// File overview:
/// Feeds the completion log (`CompletionLogStore`) from the suggestion pipeline: one record per
/// finished request, with what the user accepted and what they typed next filled in afterwards.
/// On by default ("Record completions" in the menu); secure fields are never recorded.
@MainActor
final class CompletionLogRecorder: SuggestionCompletionLogging {
    // Deinit runs off the main actor: see `OverlayController` on the macOS 15 back-deploy abort.
    nonisolated deinit {}

    let store: CompletionLogStore
    private let defaults: UserDefaults
    private let clock: () -> Date
    private let modelName: () -> String?
    /// The latest record per field, waiting for the user's next words.
    private var pending: [String: Pending] = [:]
    private var latestID: String?
    /// When the latest record's suggestion appeared, while it is still on screen.
    private var latestShownAt: Date?
    private var cancellables = Set<AnyCancellable>()

    private struct Pending {
        let recordID: String
        let precedingText: String
        let createdAt: Date
    }

    init(
        store: CompletionLogStore,
        focusPublisher: AnyPublisher<FocusSnapshot, Never>,
        defaults: UserDefaults = .standard,
        clock: @escaping () -> Date = Date.init,
        modelName: @escaping () -> String? = { nil }
    ) {
        self.store = store
        self.defaults = defaults
        self.clock = clock
        self.modelName = modelName
        focusPublisher
            .sink { [weak self] snapshot in
                if let context = snapshot.context { self?.observe(context) }
            }
            .store(in: &cancellables)
    }

    var isEnabled: Bool { LlamaSuggestionEngine.resolvedRecordsCompletions(defaults) }

    func record(_ request: SuggestionRequest, result: SuggestionResult, shownText: String?, hiddenReason: String?) {
        guard isEnabled, !request.context.isSecure else { return }
        let context = request.context
        let fieldKey = Self.fieldKey(context.elementIdentifier, context.focusChangeSequence)
        let now = clock()
        let settings = CompletionRecord.Settings(
            model: modelName(), temperature: request.temperature, topK: request.topK, topP: request.topP,
            minP: request.minP, repetitionPenalty: request.repetitionPenalty, maxTokens: request.maxPredictionTokens
        )
        let trace = result.trace
        let dedupeKey = StableHash.hex([
            request.prompt, settings.model ?? "", "\(settings.maxTokens)", "\(settings.temperature)",
            "\(trace?.certaintyFloor ?? -1)", "\(trace?.keepsFirstWord ?? false)"
        ].joined(separator: "\u{1}"))
        let record = CompletionRecord(
            id: UUID().uuidString, dedupeKey: dedupeKey, createdAt: now, lastSeenAt: now,
            applicationName: context.applicationName, bundleIdentifier: context.bundleIdentifier,
            windowTitle: context.windowTitle, prompt: request.prompt,
            inputs: .init(
                typedText: request.prefixText,
                textAfterCaret: String(context.trailingText.prefix(request.maxSuffixCharacters)),
                screenText: request.visualContextSummary, clipboardText: request.clipboardContext,
                languageInstruction: request.languageInstruction,
                lengthPreset: request.wordRange.map { "\($0.lowWords)-\($0.highWords)" }
            ),
            settings: settings,
            output: .init(
                raw: result.rawText, shown: shownText,
                hiddenReason: shownText == nil ? (result.suppressionReason ?? hiddenReason) : nil,
                latencyMilliseconds: Int((result.latency * 1000).rounded()), trace: trace
            )
        )
        let screenshot = request.visualContextSummary == nil ? nil : ScreenCaptureMemory.shared.latest(for: fieldKey)
        let id = store.add(record, screenshot: screenshot)
        latestID = id
        latestShownAt = shownText == nil ? nil : now
        // The full field text, not the prompt's window of it: in a long field the window starts
        // mid-document, and the live text would never start with it.
        pending[fieldKey] = Pending(recordID: id, precedingText: context.precedingText, createdAt: now)
    }

    func noteAccepted(_ text: String) {
        guard let latestID else { return }
        latestShownAt = nil
        store.update(latestID) { $0.outcome.acceptedText += text }
    }

    /// The first reason the latest shown suggestion left the screen without being accepted.
    func noteHidden(_ reason: String) {
        guard let latestID, let shownAt = latestShownAt else { return }
        latestShownAt = nil
        let visible = Int(clock().timeIntervalSince(shownAt) * 1000)
        store.update(latestID) { record in
            record.outcome.hiddenBy = reason
            record.outcome.visibleMilliseconds = visible
        }
    }

    /// Marks the most recent completion as saved, from the keyboard while typing.
    func flagLatest() {
        guard let latestID else {
            NSSound.beep()
            return
        }
        store.update(latestID) { record in
            record.saved = true
            record.savedAt = clock()
            if record.comment.isEmpty { record.comment = "Flagged while typing" }
        }
        NSSound(named: "Tink")?.play()
    }

    /// Fills in what the user typed after a recorded point, or gives up when they edited around it.
    func observe(_ context: FocusedInputSnapshot) {
        let key = Self.fieldKey(context.elementIdentifier, context.focusChangeSequence)
        guard let waiting = pending[key] else { return }
        guard clock().timeIntervalSince(waiting.createdAt) < 300 else {
            pending[key] = nil
            return
        }
        switch CompletionContinuation.after(waiting.precedingText, in: context.precedingText) {
        case .waiting:
            break
        case .diverged:
            pending[key] = nil
        case let .complete(typed):
            pending[key] = nil
            store.update(waiting.recordID) { $0.outcome.typedNext = typed }
        }
    }

    nonisolated static func fieldKey(_ elementIdentifier: String, _ focusChangeSequence: UInt64) -> String {
        "\(elementIdentifier)#\(focusChangeSequence)"
    }
}

/// What the user typed after a recorded point, once there is enough of it to compare with the
/// suggestion: five words, a sentence end after at least one word, or 40 characters of space-free
/// script. Text that no longer starts with the recorded text means the user edited earlier text.
nonisolated enum CompletionContinuation: Equatable {
    case waiting
    case diverged
    case complete(String)

    static func after(_ original: String, in live: String) -> CompletionContinuation {
        guard live.hasPrefix(original) else { return .diverged }
        let typed = String(live.dropFirst(original.count))
        let words = typed.split(whereSeparator: \.isWhitespace)
        let endsSentence = typed.contains { ".!?。！？\n".contains($0) } && !words.isEmpty
        let spacelessLength = typed.filter { SuggestionWords.isSpaceless($0) }.count
        guard words.count >= 5 || endsSentence || spacelessLength >= 40 else { return .waiting }
        return .complete(typed)
    }
}

/// The latest screen capture per field, kept so the completion log can store the picture a
/// suggestion's screen text came from. Holds a few images; written from the capture pipeline.
nonisolated final class ScreenCaptureMemory: @unchecked Sendable {
    static let shared = ScreenCaptureMemory()
    private let lock = NSLock()
    private var images: [(key: String, image: CGImage)] = []

    func remember(_ image: CGImage, for fieldKey: String) {
        lock.lock()
        defer { lock.unlock() }
        images.removeAll { $0.key == fieldKey }
        images.append((fieldKey, image))
        if images.count > 3 { images.removeFirst() }
    }

    func latest(for fieldKey: String) -> CGImage? {
        lock.lock()
        defer { lock.unlock() }
        return images.last { $0.key == fieldKey }?.image
    }
}
