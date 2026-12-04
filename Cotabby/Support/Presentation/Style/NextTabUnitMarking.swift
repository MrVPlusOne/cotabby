import Foundation

/// File overview:
/// How the inline ghost sets apart the part the next Tab accepts (one acceptance unit,
/// `SuggestionSessionReconciler.nextAcceptanceChunk`) from the rest of the suggestion, so it is
/// visible why one Tab takes "report" and the next ", and" (Jiayi, Dec 4). Design candidates for
/// Jiayi to choose from; read from the `cotabbyNextUnitMarking` default until one is picked.
enum NextTabUnitMarking: String, CaseIterable, Sendable {
    /// Today's ghost: one color throughout.
    case none
    /// The next unit in the ghost color, the rest of the suggestion fainter.
    case dimTail
    /// A thin underline under the next unit.
    case underline
    /// The next unit in the system accent color.
    case accent

    static let defaultsKey = "cotabbyNextUnitMarking"

    static func resolved(_ defaults: UserDefaults = .standard) -> NextTabUnitMarking {
        defaults.string(forKey: defaultsKey).flatMap(NextTabUnitMarking.init(rawValue:)) ?? .none
    }

    /// The UTF-16 range of `fullText` the next Tab accepts, given how much of it the host already
    /// holds; nil when nothing is left.
    static func nextUnitRange(in fullText: String, consumedUTF16: Int) -> NSRange? {
        let full = fullText as NSString
        guard consumedUTF16 < full.length else { return nil }
        let unit = SuggestionSessionReconciler.nextAcceptanceChunk(from: full.substring(from: consumedUTF16))
        let length = (unit as NSString).length
        return length > 0 ? NSRange(location: consumedUTF16, length: length) : nil
    }
}
