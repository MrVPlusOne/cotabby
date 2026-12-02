import AppKit
import Combine
import Foundation
import Logging

/// File overview:
/// The completion log on disk: `recent/` keeps the last `recentLimit` records (oldest deleted
/// first), `saved/` keeps the ones the user marked (never pruned), and `images/` holds screen
/// captures shared by the records that point at them. One JSON file per record, so marking,
/// commenting and replaying rewrite one small file. Everything stays on this Mac.
///
/// The in-memory list is the source for the viewer; file work runs off the main actor in order.
@MainActor
final class CompletionLogStore: ObservableObject {
    // Deinit runs off the main actor: see `OverlayController` on the macOS 15 back-deploy abort.
    nonisolated deinit {}

    static let recentLimit = 100

    /// Newest first.
    @Published private(set) var records: [CompletionRecord] = []

    let directory: URL
    private var writeChain: Task<Void, Never>?

    init(directory: URL) {
        self.directory = directory
        records = Self.loadRecords(in: directory)
    }

    /// `~/Library/Application Support/<app name>/CompletionLog`.
    static func defaultDirectory(bundle: Bundle = .main) -> URL {
        BundledRuntimeLocator.userRuntimeDirectoryURL(bundle: bundle)
            .deletingLastPathComponent()
            .appendingPathComponent("CompletionLog", isDirectory: true)
    }

    func record(withID id: String) -> CompletionRecord? {
        records.first { $0.id == id }
    }

    /// Adds a record, or counts a repeat of an identical recent request instead of storing it again.
    /// Returns the id of the record that now stands for this request.
    @discardableResult
    func add(_ record: CompletionRecord, screenshot: CGImage?) -> String {
        if let index = records.firstIndex(where: { $0.dedupeKey == record.dedupeKey }) {
            records[index].seenCount += 1
            records[index].lastSeenAt = record.createdAt
            let updated = records[index]
            records.remove(at: index)
            records.insert(updated, at: 0)
            persist(updated)
            return updated.id
        }
        var record = record
        if let screenshot, let png = Self.jpegData(screenshot) {
            let name = "\(StableHash.hex(png)).jpg"
            record.screenshotFile = name
            enqueue { [directory] in
                let url = directory.appendingPathComponent("images").appendingPathComponent(name)
                guard !FileManager.default.fileExists(atPath: url.path) else { return }
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? png.write(to: url)
            }
        }
        records.insert(record, at: 0)
        persist(record)
        pruneRecent()
        return record.id
    }

    func update(_ id: String, _ change: (inout CompletionRecord) -> Void) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        let wasSaved = records[index].saved
        change(&records[index])
        let record = records[index]
        if wasSaved != record.saved {
            enqueue { [directory] in
                try? FileManager.default.removeItem(at: Self.fileURL(for: record.id, saved: wasSaved, in: directory))
            }
        }
        persist(record)
        if wasSaved && !record.saved { pruneRecent() }
    }

    func delete(_ id: String) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        let record = records.remove(at: index)
        removeFiles(of: record)
    }

    /// Deletes every recent record; saved ones stay.
    func clearRecent() {
        let recent = records.filter { !$0.saved }
        records.removeAll { !$0.saved }
        recent.forEach(removeFiles)
    }

    func imageURL(for record: CompletionRecord) -> URL? {
        record.screenshotFile.map { directory.appendingPathComponent("images").appendingPathComponent($0) }
    }

    /// Waits for queued file work; tests read the files afterwards.
    func flush() async {
        await writeChain?.value
    }

    // MARK: - Private

    private func pruneRecent() {
        let recent = records.filter { !$0.saved }
        guard recent.count > Self.recentLimit else { return }
        for record in recent.dropFirst(Self.recentLimit) {
            records.removeAll { $0.id == record.id }
            removeFiles(of: record)
        }
    }

    private func removeFiles(of record: CompletionRecord) {
        let stillUsed = record.screenshotFile.map { name in records.contains { $0.screenshotFile == name } } ?? true
        enqueue { [directory] in
            try? FileManager.default.removeItem(at: Self.fileURL(for: record.id, saved: record.saved, in: directory))
            if !stillUsed, let name = record.screenshotFile {
                try? FileManager.default.removeItem(at: directory.appendingPathComponent("images").appendingPathComponent(name))
            }
        }
    }

    private func persist(_ record: CompletionRecord) {
        enqueue { [directory] in
            let url = Self.fileURL(for: record.id, saved: record.saved, in: directory)
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Self.encoder.encode(record).write(to: url, options: .atomic)
            } catch {
                CotabbyLogger.app.error("Completion log record could not be saved: \(error.localizedDescription)")
            }
        }
    }

    private func enqueue(_ work: @escaping @Sendable () -> Void) {
        let previous = writeChain
        writeChain = Task.detached(priority: .utility) {
            await previous?.value
            work()
        }
    }

    nonisolated private static func fileURL(for id: String, saved: Bool, in directory: URL) -> URL {
        directory.appendingPathComponent(saved ? "saved" : "recent").appendingPathComponent("\(id).json")
    }

    nonisolated private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()

    /// Startup read of both folders (cold path, before the log is shown or written).
    private static func loadRecords(in directory: URL) -> [CompletionRecord] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let urls = ["recent", "saved"].flatMap { folder in
            (try? FileManager.default.contentsOfDirectory(
                at: directory.appendingPathComponent(folder), includingPropertiesForKeys: nil
            )) ?? []
        }
        return urls.filter { $0.pathExtension == "json" }
            .compactMap { try? decoder.decode(CompletionRecord.self, from: Data(contentsOf: $0)) }
            .sorted { $0.lastSeenAt > $1.lastSeenAt }
    }

    /// A JPEG at most 1600 points wide: enough to read the screen, small enough to keep 100.
    private static func jpegData(_ image: CGImage) -> Data? {
        let scale = min(1, 1600 / Double(max(image.width, 1)))
        let size = NSSize(width: Double(image.width) * scale, height: Double(image.height) * scale)
        let resized = NSImage(size: size)
        resized.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .high
        NSImage(cgImage: image, size: .zero).draw(in: NSRect(origin: .zero, size: size))
        resized.unlockFocus()
        guard let tiff = resized.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff) else { return nil }
        return bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.7])
    }
}

/// FNV-1a, hex encoded: a stable key for de-duplicating requests and images across launches.
nonisolated enum StableHash {
    static func hex(_ data: Data) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in data {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01B3
        }
        return String(format: "%016llx", hash)
    }

    static func hex(_ text: String) -> String {
        hex(Data(text.utf8))
    }
}
