import XCTest
@testable import Cotabby

/// Requests in one field keep the screen text they started with, so a changing page does not make
/// each request reread the prompt; only a refresh at a pause in typing, or another field, changes it.
final class ScreenTextPinTests: XCTestCase {
    private let field = FocusedInputIdentity(elementIdentifier: "composer", focusChangeSequence: 1)

    func test_screenTextStaysPinnedInTheFieldUntilARefreshAtAPause() {
        var pin = ScreenTextPin()
        XCTAssertEqual(pin.text(for: field, live: "first"), "first")
        pin.noteInput(at: 1)
        XCTAssertEqual(pin.text(for: field, live: "second"), "first", "a newer reading does not change requests")
        XCTAssertFalse(pin.refresh(for: field, live: "second", at: 1.5), "no refresh while typing")
        XCTAssertEqual(pin.text(for: field, live: "second"), "first", "nor after a pause on its own")
        XCTAssertTrue(pin.refresh(for: field, live: "second", at: 3.5), "a pause refreshes the pin")
        XCTAssertEqual(pin.text(for: field, live: "third"), "second")
        XCTAssertFalse(pin.refresh(for: field, live: "second", at: 4), "an unchanged reading is no refresh")
    }

    /// An expired or missing reading keeps the pinned text in the field instead of dropping the
    /// screen section from the prompt (which made the next request reread everything after it).
    func test_noReadingKeepsThePinInTheSameField() {
        var pin = ScreenTextPin()
        _ = pin.text(for: field, live: "first")
        XCTAssertEqual(pin.text(for: field, live: nil), "first")
        XCTAssertFalse(pin.refresh(for: field, live: nil, at: 10))
    }

    func test_anotherFieldTakesItsOwnReading() {
        var pin = ScreenTextPin()
        _ = pin.text(for: field, live: "first")
        let other = FocusedInputIdentity(elementIdentifier: "composer", focusChangeSequence: 2)
        XCTAssertEqual(pin.text(for: other, live: "other"), "other")
        let third = FocusedInputIdentity(elementIdentifier: "composer", focusChangeSequence: 3)
        XCTAssertNil(pin.text(for: third, live: nil))
        pin.clear()
        XCTAssertNil(pin.pinnedText(for: other))
    }
}
