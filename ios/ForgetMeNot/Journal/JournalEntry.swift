import Foundation

/// One voice note: an audio clip plus what was said, written next to it as a small JSON file.
/// The files live in iCloud Drive (Forget Me Not › Journal › yyyy-MM) so they sync on their own
/// and can be read from a Mac for later analysis. Audio never touches the CloudKit task store —
/// clips are far bigger than its ~1MB per-record limit.
struct JournalEntry: Codable, Identifiable, Sendable, Equatable {
    enum Status: String, Codable, Sendable { case pending, done, failed }

    /// Also the file stem: `2026-12-04_153012` → `.m4a` + `.json`.
    var id: String
    /// Written with the local UTC offset, so "what time of day" survives travel.
    var createdAt: Date
    var audio: String
    var durationSeconds: Double
    var transcript: String = ""
    /// `food`, `feeling` or `note`.
    var kind: String = "note"
    var tags: [String] = []
    /// −1 (low) … 1 (good), from the on-device language tagger. A first pass only.
    var sentiment: Double?
    var status: Status = .pending
    /// Loudness over the clip, 0…1 in ~40 steps — the little waveform on each note.
    var waveform: [Double]?
}

/// File layout + reading/writing. Everything here is plain file work, safe off the main thread.
enum JournalFiles {
    static let containerId = "iCloud.com.lucianlabs.forgetmenot"

    /// iCloud Drive when signed in, otherwise this device's Documents. Can block the first
    /// time (the system sets the container up), so call it off the main thread.
    static func resolveRoot() -> (url: URL, inCloud: Bool) {
        let fm = FileManager.default
        if let container = fm.url(forUbiquityContainerIdentifier: containerId) {
            return (container.appendingPathComponent("Documents/Journal", isDirectory: true), true)
        }
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return (docs.appendingPathComponent("Journal", isDirectory: true), false)
    }

    static func newId(_ date: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd_HHmmss"
        return f.string(from: date)
    }

    static func folder(for id: String, root: URL) -> URL {
        root.appendingPathComponent(String(id.prefix(7)), isDirectory: true)
    }
    static func audioURL(_ entry: JournalEntry, root: URL) -> URL {
        folder(for: entry.id, root: root).appendingPathComponent(entry.audio)
    }
    static func sidecarURL(_ id: String, root: URL) -> URL {
        folder(for: id, root: root).appendingPathComponent("\(id).json")
    }

    static func encode(_ entry: JournalEntry) throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        enc.dateEncodingStrategy = .custom { date, encoder in
            let f = ISO8601DateFormatter()
            f.timeZone = .current
            var c = encoder.singleValueContainer()
            try c.encode(f.string(from: date))
        }
        return try enc.encode(entry)
    }

    static func decode(_ data: Data) throws -> JournalEntry {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return try dec.decode(JournalEntry.self, from: data)
    }

    static func save(_ entry: JournalEntry, root: URL) throws {
        let dir = folder(for: entry.id, root: root)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try encode(entry).write(to: sidecarURL(entry.id, root: root), options: .atomic)
    }

    /// Move a finished recording out of the temp folder into the journal, then write its note.
    static func adopt(recording tmp: URL, entry: JournalEntry, root: URL) throws {
        let dir = folder(for: entry.id, root: root)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: tmp, to: audioURL(entry, root: root))
        try save(entry, root: root)
    }

    static func delete(_ entry: JournalEntry, root: URL) {
        try? FileManager.default.removeItem(at: audioURL(entry, root: root))
        try? FileManager.default.removeItem(at: sidecarURL(entry.id, root: root))
    }

    /// Every note on disk, newest first. Notes made on another device that haven't arrived
    /// yet are asked for and show up on a later load.
    static func loadAll(root: URL) -> [JournalEntry] {
        let fm = FileManager.default
        guard let walker = fm.enumerator(at: root, includingPropertiesForKeys: nil) else { return [] }
        var out: [JournalEntry] = []
        for case let url as URL in walker {
            if url.pathExtension == "icloud" {
                // Placeholder for a file still in iCloud: `.name.json.icloud` → `name.json`.
                let real = String(url.deletingPathExtension().lastPathComponent.dropFirst())
                try? fm.startDownloadingUbiquitousItem(at: url.deletingLastPathComponent().appendingPathComponent(real))
                continue
            }
            guard url.pathExtension == "json",
                  let data = try? Data(contentsOf: url),
                  let entry = try? decode(data) else { continue }
            out.append(entry)
        }
        return out.sorted { $0.createdAt > $1.createdAt }
    }
}
