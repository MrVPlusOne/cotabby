import XCTest
@testable import Cotabby

/// Screen OCR must read the languages the user writes in; Vision reads only English by default.
final class OCRRecognitionLanguagesTests: XCTestCase {
    private let supported = ["en-US", "fr-FR", "zh-Hans", "zh-Hant", "ja-JP"]

    func test_chineseWritersGetChineseFirstAndEnglish() {
        XCTAssertEqual(
            OCRRecognitionLanguages.ordered(userLanguages: ["English", "Simplified Chinese"], supported: supported),
            ["zh-Hans", "en-US"]
        )
    }

    func test_englishOnlyKeepsVisionsDefaultAndUnsupportedLanguagesAreSkipped() {
        XCTAssertEqual(OCRRecognitionLanguages.ordered(userLanguages: ["English"], supported: supported), [])
        XCTAssertEqual(OCRRecognitionLanguages.ordered(userLanguages: ["Hindi", "French"], supported: supported), ["fr-FR", "en-US"])
    }
}
