import Combine
import XCTest
@testable import Cotabby

/// The completion log keeps the last 100 requests (repeats counted, not stored twice), keeps
/// saved ones forever, and fills in what the user typed after each recorded point.
@MainActor
final class CompletionLogTests: XCTestCase {
    private var directory: URL!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func test_identicalRequestsAreCountedNotStoredTwice() async {
        let store = CompletionLogStore(directory: directory)
        store.add(record(prompt: "Hello", key: "a"), screenshot: nil)
        store.add(record(prompt: "Hello", key: "a"), screenshot: nil)
        store.add(record(prompt: "Other", key: "b"), screenshot: nil)
        XCTAssertEqual(store.records.count, 2)
        XCTAssertEqual(store.records.first { $0.dedupeKey == "a" }?.seenCount, 2)
    }

    func test_recentRecordsArePrunedButSavedOnesStay() async throws {
        let store = CompletionLogStore(directory: directory)
        let savedID = store.add(record(prompt: "keep me", key: "saved"), screenshot: nil)
        store.update(savedID) { $0.saved = true }
        for index in 0..<(CompletionLogStore.recentLimit + 5) {
            store.add(record(prompt: "p\(index)", key: "k\(index)"), screenshot: nil)
        }
        XCTAssertEqual(store.records.filter { !$0.saved }.count, CompletionLogStore.recentLimit)
        XCTAssertNotNil(store.record(withID: savedID))

        await store.flush()
        let reloaded = CompletionLogStore(directory: directory)
        XCTAssertEqual(reloaded.records.count, CompletionLogStore.recentLimit + 1)
        XCTAssertTrue(try XCTUnwrap(reloaded.record(withID: savedID)).saved)
    }

    func test_continuationWaitsForEnoughTextAndRejectsEditedText() {
        XCTAssertEqual(CompletionContinuation.after("Thanks for", in: "Thanks for the"), .waiting)
        XCTAssertEqual(CompletionContinuation.after("Thanks for", in: "Thanks for the update."), .complete(" the update."))
        XCTAssertEqual(CompletionContinuation.after("Thanks for", in: "Thanks fo"), .diverged)
    }

    func test_recorderStoresTheRequestAndWhatTheUserTypedNext() async throws {
        let store = CompletionLogStore(directory: directory)
        let defaults = IsolatedUserDefaults.make()
        let focus = PassthroughSubject<FocusSnapshot, Never>()
        let recorder = CompletionLogRecorder(
            store: store, focusPublisher: focus.eraseToAnyPublisher(), defaults: defaults, modelName: { "m.gguf" }
        )
        let typed = CotabbyTestFixtures.focusedInputSnapshot(precedingText: "See you at the")
        let request = SuggestionRequestFactory.buildRequest(
            context: FocusedInputContext(snapshot: typed, generation: 1),
            settings: CotabbyTestFixtures.settingsSnapshot(),
            configuration: .standard
        ).request
        var result = SuggestionResult(generation: 1, rawText: " office", text: " office", latency: 0.05)
        result.trace = GenerationTrace(tokens: [.init(text: " office", probability: 0.4)], stopReason: "low_certainty")

        recorder.record(request, result: result, shownText: " office", hiddenReason: nil)
        recorder.noteAccepted(" office")
        focus.send(CotabbyTestFixtures.focusSnapshot(for: CotabbyTestFixtures.focusedInputSnapshot(
            precedingText: "See you at the office tomorrow.")))

        let saved = try XCTUnwrap(store.records.first)
        XCTAssertEqual(saved.prompt, request.prompt)
        XCTAssertEqual(saved.output.shown, " office")
        XCTAssertEqual(saved.output.trace?.stopReason, "low_certainty")
        XCTAssertEqual(saved.settings.model, "m.gguf")
        XCTAssertEqual(saved.outcome.acceptedText, " office")
        XCTAssertEqual(saved.outcome.typedNext, " office tomorrow.")

        recorder.noteHidden("Overlay hidden because typing invalidated the current suggestion.")
        XCTAssertNil(try XCTUnwrap(store.records.first).outcome.hiddenBy, "an accepted suggestion did not go away unused")

        recorder.flagLatest()
        XCTAssertTrue(try XCTUnwrap(store.records.first).saved)
    }

    func test_aShownSuggestionThatGoesAwayRecordsWhyAndHowLong() throws {
        let store = CompletionLogStore(directory: directory)
        var now = Date()
        let recorder = CompletionLogRecorder(
            store: store, focusPublisher: Empty().eraseToAnyPublisher(), defaults: IsolatedUserDefaults.make(),
            clock: { now }
        )
        let typed = CotabbyTestFixtures.focusedInputSnapshot(precedingText: "See you at the")
        let request = SuggestionRequestFactory.buildRequest(
            context: FocusedInputContext(snapshot: typed, generation: 1),
            settings: CotabbyTestFixtures.settingsSnapshot(),
            configuration: .standard
        ).request
        recorder.record(request, result: SuggestionResult(generation: 1, rawText: " office", text: " office", latency: 0.05),
                        shownText: " office", hiddenReason: nil)
        now = now.addingTimeInterval(0.25)
        recorder.noteHidden("Overlay hidden because screen context was invalidated.")
        recorder.noteHidden("a later hide is not the reason")

        let outcome = try XCTUnwrap(store.records.first).outcome
        XCTAssertEqual(outcome.hiddenBy, "Overlay hidden because screen context was invalidated.")
        XCTAssertEqual(outcome.visibleMilliseconds, 250)
    }

    func test_nothingIsRecordedWhenRecordingIsOff() {
        let store = CompletionLogStore(directory: directory)
        let defaults = IsolatedUserDefaults.make()
        defaults.set(false, forKey: LlamaSuggestionEngine.recordsCompletionsKey)
        let recorder = CompletionLogRecorder(store: store, focusPublisher: Empty().eraseToAnyPublisher(), defaults: defaults)
        let typed = CotabbyTestFixtures.focusedInputSnapshot(precedingText: "See you at the")
        let request = SuggestionRequestFactory.buildRequest(
            context: FocusedInputContext(snapshot: typed, generation: 1),
            settings: CotabbyTestFixtures.settingsSnapshot(),
            configuration: .standard
        ).request
        recorder.record(request, result: SuggestionResult(generation: 1, rawText: "", text: "", latency: 0),
                        shownText: nil, hiddenReason: nil)
        XCTAssertTrue(store.records.isEmpty)
    }

    private func record(prompt: String, key: String) -> CompletionRecord {
        CompletionRecord(
            id: UUID().uuidString, dedupeKey: key, createdAt: Date(), lastSeenAt: Date(),
            applicationName: "Mail", bundleIdentifier: "com.apple.mail", windowTitle: nil, prompt: prompt,
            inputs: .init(typedText: prompt, textAfterCaret: ""),
            settings: .init(model: nil, temperature: 0.1, topK: 20, topP: 0.7, minP: 0.08, repetitionPenalty: 1, maxTokens: 10),
            output: .init(raw: "", shown: nil, hiddenReason: nil, latencyMilliseconds: 10, trace: nil)
        )
    }
}
