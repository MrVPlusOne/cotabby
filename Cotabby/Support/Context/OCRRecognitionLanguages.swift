import Foundation

/// File overview:
/// The languages screen OCR reads, from the languages the user writes in (Settings > Writing).
/// Vision reads only English unless told otherwise, so Chinese on screen came out as garbage
/// ("Settings E sessions ET NiZJI T antigravity" for "Settings里的sessions是不是应该加一个antigravity").
/// Chinese, Japanese and Korean go first: their recognizers also read Latin text, while the
/// English one cannot read them.
nonisolated enum OCRRecognitionLanguages {
    /// Vision language identifiers for `userLanguages` (names or codes as Settings stores them),
    /// limited to `supported`, CJK first, always including English. Empty means "Vision's default".
    static func ordered(userLanguages: [String], supported: [String]) -> [String] {
        let codes = userLanguages.compactMap { language in
            LanguageCatalog.commonLanguages.first { $0.name == language || $0.code == language }?.code
        }
        let wanted = (codes.compactMap { visionIdentifiers[$0] }.flatMap { $0 } + ["en-US"])
            .sorted { isCJK($0) && !isCJK($1) }
        var seen = Set<String>()
        let ordered = wanted.filter { supported.contains($0) && seen.insert($0).inserted }
        return ordered == ["en-US"] ? [] : ordered
    }

    private static let visionIdentifiers: [String: [String]] = [
        "en": ["en-US"], "es": ["es-ES"], "fr": ["fr-FR"], "de": ["de-DE"], "it": ["it-IT"],
        "pt": ["pt-BR"], "ru": ["ru-RU"], "zh-Hans": ["zh-Hans"], "zh-Hant": ["zh-Hant"],
        "ja": ["ja-JP"], "ko": ["ko-KR"], "ar": ["ar-SA"]
    ]

    private static func isCJK(_ identifier: String) -> Bool {
        identifier.hasPrefix("zh") || identifier.hasPrefix("ja") || identifier.hasPrefix("ko")
    }
}
