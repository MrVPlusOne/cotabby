import Combine
import XCTest
@testable import Cotabby

/// Collected samples pair what the model saw with what the user really typed next, so the
/// reference must be exactly the user's continuation and only taken once there is enough of it.
@MainActor
final class WritingSampleCollectorTests: XCTestCase {
    func test_continuationWaitsForEnoughTextAndRejectsEditedText() {
        XCTAssertEqual(WritingSample.continuation(after: "Thanks for", in: "Thanks for the"), .waiting)
        XCTAssertEqual(WritingSample.continuation(after: "Thanks for", in: "Thanks for the update."), .complete(" the update."))
        XCTAssertEqual(WritingSample.continuation(after: "Thanks for", in: "Thanks fo"), .diverged)
        XCTAssertEqual(
            WritingSample.continuation(after: "Thanks for", in: "Thanks for the notes on the plan today"),
            .complete(" the notes on the plan today")
        )
    }

    func test_recordedRequestIsSavedWithWhatTheUserTypedNext() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let defaults = IsolatedUserDefaults.make()
        defaults.set(true, forKey: WritingSampleCollector.enabledDefaultsKey)
        let focus = PassthroughSubject<FocusSnapshot, Never>()
        let collector = WritingSampleCollector(
            focusPublisher: focus.eraseToAnyPublisher(), directory: directory, defaults: defaults,
            modelName: { "model.gguf" }
        )
        let typed = CotabbyTestFixtures.focusedInputSnapshot(precedingText: "See you at the")
        let request = SuggestionRequestFactory.buildRequest(
            context: FocusedInputContext(snapshot: typed, generation: 1),
            settings: CotabbyTestFixtures.settingsSnapshot(),
            configuration: .standard
        ).request

        collector.record(request, shownText: " office")
        let later = CotabbyTestFixtures.focusedInputSnapshot(precedingText: "See you at the station tomorrow.")
        focus.send(CotabbyTestFixtures.focusSnapshot(for: later))

        let file = directory.appendingPathComponent("samples.jsonl")
        await waitUntil("sample never written") { FileManager.default.fileExists(atPath: file.path) }
        let line = try XCTUnwrap(String(contentsOf: file, encoding: .utf8).split(separator: "\n").first)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let sample = try decoder.decode(WritingSample.self, from: Data(line.utf8))
        XCTAssertEqual(sample.precedingText, "See you at the")
        XCTAssertEqual(sample.shownSuggestion, " office")
        XCTAssertEqual(sample.typedNext, " station tomorrow.")
        XCTAssertEqual(sample.modelName, "model.gguf")
    }

    func test_nothingIsRecordedWhileTheSettingIsOff() {
        let defaults = IsolatedUserDefaults.make()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let collector = WritingSampleCollector(
            focusPublisher: Empty().eraseToAnyPublisher(), directory: directory, defaults: defaults
        )
        let typed = CotabbyTestFixtures.focusedInputSnapshot(precedingText: "See you at the")
        let request = SuggestionRequestFactory.buildRequest(
            context: FocusedInputContext(snapshot: typed, generation: 1),
            settings: CotabbyTestFixtures.settingsSnapshot(),
            configuration: .standard
        ).request
        collector.record(request, shownText: " office")
        collector.observe(CotabbyTestFixtures.focusedInputSnapshot(precedingText: "See you at the station tomorrow."))
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }
}
