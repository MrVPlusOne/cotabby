import AppKit
import XCTest
@testable import Cotabby

/// The completion the paste insert puts on the pasteboard carries the nspasteboard.org markers
/// clipboard managers look for, so it never lands in their history.
@MainActor
final class SuggestionInserterPasteboardTests: XCTestCase {
    func test_pasteInsertCompletionCarriesTheTransientAndConcealedMarkers() {
        let item = SuggestionInserter.completionPasteboardItem(for: "the rest of it")
        let types = item.types.map(\.rawValue)

        XCTAssertTrue(types.contains("org.nspasteboard.TransientType"))
        XCTAssertTrue(types.contains("org.nspasteboard.ConcealedType"))
        XCTAssertEqual(item.string(forType: .string), "the rest of it")
    }
}
