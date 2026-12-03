import XCTest
@testable import Cotabby

/// While the user types, requests keep the screen text they started with, so a changing page does
/// not make every keystroke reread the prompt; a pause takes the newest reading.
final class ScreenTextPinTests: XCTestCase {
    private let field = FocusedInputIdentity(elementIdentifier: "composer", focusChangeSequence: 1)

    func test_screenTextStaysPinnedWhileTypingAndUpdatesAfterAPause() {
        var pin = ScreenTextPin()
        XCTAssertEqual(pin.text(for: field, live: "first", at: 0), "first")
        pin.noteInput(at: 1)
        XCTAssertEqual(pin.text(for: field, live: "second", at: 1.5), "first", "typing keeps the pinned text")
        XCTAssertFalse(pin.hasNewerText(for: field, live: "second", at: 1.5))
        XCTAssertTrue(pin.hasNewerText(for: field, live: "second", at: 3.5), "a pause makes the newer reading worth reading in")
        XCTAssertEqual(pin.text(for: field, live: "second", at: 3.5), "second")
        XCTAssertFalse(pin.hasNewerText(for: field, live: "second", at: 4))
    }

    func test_anotherFieldOrNoLiveTextIsNeverCoveredByTheOldPin() {
        var pin = ScreenTextPin()
        _ = pin.text(for: field, live: "first", at: 0)
        pin.noteInput(at: 0.5)
        let other = FocusedInputIdentity(elementIdentifier: "composer", focusChangeSequence: 2)
        XCTAssertEqual(pin.text(for: other, live: "other", at: 1), "other")
        XCTAssertNil(pin.text(for: other, live: nil, at: 1.2))
    }
}
