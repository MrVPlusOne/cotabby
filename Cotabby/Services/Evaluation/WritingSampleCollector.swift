import Combine
import Foundation
import Logging

/// File overview:
/// Optional, local collection of real writing for evaluating suggestions on the user's own text.
/// When "Collect Writing Samples" is on, each finished suggestion request is held with what the
/// model saw (typed text, text after the caret, screen excerpt) and what it showed. Once the user
/// has typed on from that point (a few words, or to a sentence end), what they actually typed is
/// attached as the reference and the sample is appended to `WritingSamples/samples.jsonl` in the
/// app's Application Support folder. `scripts/writing_sample_eval.py` turns the file into phrase
/// benchmark corpora and a sheet for an AI judge.
///
/// Nothing leaves the Mac, and nothing is recorded while the setting is off (the default).
@MainActor
final class WritingSampleCollector: SuggestionSampleCollecting {
    static let enabledDefaultsKey = "cotabbyCollectWritingSamples"

    private let defaults: UserDefaults
    private let fileURL: URL
    private let clock: () -> Date
    private let modelName: () -> String?
    private var pending: [WritingSample] = []
    private var writeChain: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()

    init(
        focusPublisher: AnyPublisher<FocusSnapshot, Never>,
        directory: URL,
        defaults: UserDefaults = .standard,
        clock: @escaping () -> Date = Date.init,
        modelName: @escaping () -> String? = { nil }
    ) {
        self.defaults = defaults
        self.modelName = modelName
        self.fileURL = directory.appendingPathComponent("samples.jsonl")
        self.clock = clock
        focusPublisher
            .sink { [weak self] snapshot in
                if let context = snapshot.context { self?.observe(context) }
            }
            .store(in: &cancellables)
    }

    var isEnabled: Bool { defaults.bool(forKey: Self.enabledDefaultsKey) }

    /// `~/Library/Application Support/<app name>/WritingSamples`.
    static func defaultDirectory(bundle: Bundle = .main) -> URL {
        BundledRuntimeLocator.userRuntimeDirectoryURL(bundle: bundle)
            .deletingLastPathComponent()
            .appendingPathComponent("WritingSamples", isDirectory: true)
    }

    func record(_ request: SuggestionRequest, shownText: String?) {
        guard isEnabled, !request.context.isSecure else { return }
        let context = request.context
        pending.removeAll { $0.fieldKey == WritingSample.fieldKey(context.elementIdentifier, context.focusChangeSequence) }
        pending.append(WritingSample(
            capturedAt: clock(),
            fieldKey: WritingSample.fieldKey(context.elementIdentifier, context.focusChangeSequence),
            applicationName: context.applicationName,
            bundleIdentifier: context.bundleIdentifier,
            windowTitle: context.windowTitle,
            precedingText: request.prefixText,
            trailingText: String(context.trailingText.prefix(request.maxSuffixCharacters)),
            screenText: request.visualContextSummary,
            shownSuggestion: shownText,
            modelName: modelName(),
            typedNext: nil
        ))
        if pending.count > 20 { pending.removeFirst(pending.count - 20) }
    }

    /// Completes samples whose field the user has typed on in, and drops ones they edited away from.
    func observe(_ context: FocusedInputSnapshot) {
        guard !pending.isEmpty else { return }
        let key = WritingSample.fieldKey(context.elementIdentifier, context.focusChangeSequence)
        let now = clock()
        var kept: [WritingSample] = []
        for var sample in pending {
            guard now.timeIntervalSince(sample.capturedAt) < 300 else { continue }
            guard sample.fieldKey == key else { kept.append(sample); continue }
            switch WritingSample.continuation(after: sample.precedingText, in: context.precedingText) {
            case .waiting:
                kept.append(sample)
            case .diverged:
                continue
            case let .complete(typed):
                sample.typedNext = typed
                append(sample)
            }
        }
        pending = kept
    }

    private func append(_ sample: WritingSample) {
        guard let line = try? WritingSample.encoder.encode(sample) else { return }
        let url = fileURL
        let previous = writeChain
        writeChain = Task.detached(priority: .utility) {
            await previous?.value
            WritingSampleFile.append(line, to: url)
        }
    }
}

/// One collected sample: what the model saw, what it showed, and what the user typed next.
struct WritingSample: Codable, Equatable {
    let capturedAt: Date
    let fieldKey: String
    let applicationName: String
    let bundleIdentifier: String
    let windowTitle: String?
    let precedingText: String
    let trailingText: String
    let screenText: String?
    let shownSuggestion: String?
    let modelName: String?
    var typedNext: String?

    enum Continuation: Equatable {
        case waiting
        case diverged
        case complete(String)
    }

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()

    static func fieldKey(_ elementIdentifier: String, _ focusChangeSequence: UInt64) -> String {
        "\(elementIdentifier)#\(focusChangeSequence)"
    }

    /// What the user typed after `original`, once there is enough of it to score a suggestion:
    /// five words, a sentence end after at least one word, or 40 characters of space-free script.
    /// Text that no longer starts with `original` means the user edited earlier text: no reference.
    static func continuation(after original: String, in live: String) -> Continuation {
        guard live.hasPrefix(original) else { return .diverged }
        let typed = String(live.dropFirst(original.count))
        let words = typed.split(whereSeparator: \.isWhitespace)
        let endsSentence = typed.contains { ".!?。！？\n".contains($0) } && !words.isEmpty
        let spacelessLength = typed.filter { SuggestionWords.isSpaceless($0) }.count
        guard words.count > 5 || endsSentence || spacelessLength >= 40 else { return .waiting }
        return .complete(typed)
    }
}

/// Appends one JSON line, creating the folder and file on first use.
nonisolated enum WritingSampleFile {
    static func append(_ line: Data, to url: URL) {
        let manager = FileManager.default
        do {
            try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !manager.fileExists(atPath: url.path) {
                manager.createFile(atPath: url.path, contents: nil)
            }
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: line + Data("\n".utf8))
        } catch {
            CotabbyLogger.app.error("Writing sample could not be saved: \(error.localizedDescription)")
        }
    }
}
