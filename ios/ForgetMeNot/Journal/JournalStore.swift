import AVFoundation
import Foundation
import Observation

/// The voice journal: record a clip, save it, write down what was said, tag it.
@MainActor
@Observable
final class JournalStore {
    private(set) var entries: [JournalEntry] = []
    private(set) var isRecording = false
    private(set) var recordingSince: Date?
    private(set) var playingId: String?
    private(set) var playStarted: Date?
    private(set) var playDuration: Double = 0
    /// Live loudness while recording (0…1, most recent last) for the moving bars.
    private(set) var levels: [Float] = []
    /// Short line shown beside the mic ("Saved", "Turn on the microphone…"). Clears itself.
    private(set) var notice: String?
    /// True when notes are landing in iCloud Drive rather than only on this device.
    private(set) var inCloud = false

    private var root: URL?
    private var recorder: AVAudioRecorder?
    private var recordingId: String?
    private var player: AVAudioPlayer?
    private var working = Set<String>()
    private var noticeTask: Task<Void, Never>?
    private var playTask: Task<Void, Never>?
    private var meterTask: Task<Void, Never>?
    private var allLevels: [Float] = []

    func isWorking(_ id: String) -> Bool { working.contains(id) }

    // MARK: - loading

    private func resolveRoot() async -> URL {
        if let root { return root }
        let found = await Task.detached { JournalFiles.resolveRoot() }.value
        root = found.url
        inCloud = found.inCloud
        return found.url
    }

    /// Re-read the journal folder (picks up notes from other devices). Notes this device is
    /// still working on keep their in-memory copy.
    func load() async {
        let root = await resolveRoot()
        let disk = await Task.detached { JournalFiles.loadAll(root: root) }.value
        let mine = entries.filter { working.contains($0.id) }
        let mineIds = Set(mine.map(\.id))
        entries = (mine + disk.filter { !mineIds.contains($0.id) }).sorted { $0.createdAt > $1.createdAt }
        // Finish notes that never got written down (app closed mid-way). Wait ten minutes so
        // two devices don't both work on a note one of them only just recorded.
        let stale = Date().addingTimeInterval(-600)
        for entry in entries where entry.status == .pending && entry.createdAt < stale && !working.contains(entry.id) {
            Task { await process(entry.id) }
        }
    }

    // MARK: - recording

    func toggleRecording() {
        if isRecording { stopRecording() } else { Task { await startRecording() } }
    }

    private func startRecording() async {
        guard !isRecording else { return }
        guard await AVAudioApplication.requestRecordPermission() else {
            say("Turn on the microphone for Forget Me Not in Settings.", for: 5)
            return
        }
        stopPlayback()
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
        try? session.setActive(true)

        let id = JournalFiles.newId()
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("\(id).m4a")
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 64_000,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
        ]
        guard let rec = try? AVAudioRecorder(url: tmp, settings: settings) else {
            restorePlaybackSession()
            say("Couldn't start recording. Try again.", for: 4)
            return
        }
        rec.isMeteringEnabled = true
        guard rec.record() else {
            restorePlaybackSession()
            say("Couldn't start recording. Try again.", for: 4)
            return
        }
        recorder = rec
        recordingId = id
        recordingSince = Date()
        isRecording = true
        notice = nil
        allLevels = []
        levels = []
        meterTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(60))
                guard let self, let rec = self.recorder else { return }
                rec.updateMeters()
                // −50 dB (quiet room) … 0 dB (loud) → 0 … 1
                let level = max(0, min(1, (rec.averagePower(forChannel: 0) + 50) / 50))
                self.allLevels.append(level)
                self.levels = Array(self.allLevels.suffix(24))
            }
        }
    }

    /// Squash the whole recording's loudness into a fixed number of bars.
    private static func bars(_ samples: [Float], count: Int = 40) -> [Double] {
        guard !samples.isEmpty else { return [] }
        return (0..<count).map { i in
            let lo = i * samples.count / count
            let hi = max(lo + 1, (i + 1) * samples.count / count)
            let peak = samples[lo..<min(hi, samples.count)].max() ?? 0
            return (Double(peak) * 100).rounded() / 100
        }
    }

    private func stopRecording() {
        guard let rec = recorder, let id = recordingId, let since = recordingSince else { return }
        let duration = rec.currentTime
        let tmp = rec.url
        rec.stop()
        meterTask?.cancel()
        meterTask = nil
        let waveform = Self.bars(allLevels)
        allLevels = []
        levels = []
        recorder = nil
        recordingId = nil
        recordingSince = nil
        isRecording = false
        restorePlaybackSession()

        guard duration >= 0.7 else {
            try? FileManager.default.removeItem(at: tmp)
            say("Too short. Tap, talk, then tap again.", for: 4)
            return
        }
        var entry = JournalEntry(id: id, createdAt: since, audio: "\(id).m4a", durationSeconds: duration)
        entry.waveform = waveform
        entries.insert(entry, at: 0)
        working.insert(id)
        say("Saved. Writing it down…", for: 4)
        Task { [entry] in
            let root = await resolveRoot()
            let saved = await Task.detached {
                (try? JournalFiles.adopt(recording: tmp, entry: entry, root: root)) != nil
            }.value
            guard saved else {
                working.remove(id)
                entries.removeAll { $0.id == id }
                say("Couldn't save that note.", for: 5)
                return
            }
            await process(id)
        }
    }

    /// Alert jingles play through `.playback` + mix-with-others; put that back after the mic.
    private func restorePlaybackSession() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, options: [.mixWithOthers])
    }

    // MARK: - writing it down

    /// Transcribe + tag one note, then save the result beside its audio.
    func process(_ id: String) async {
        guard let entry = entries.first(where: { $0.id == id }) else { return }
        working.insert(id)
        defer { working.remove(id) }
        let root = await resolveRoot()
        let url = JournalFiles.audioURL(entry, root: root)
        var next = entry
        switch await JournalTranscriber.transcribe(url) {
        case .success(let text):
            let tags = await JournalTagger.tag(text)
            next.transcript = text
            next.kind = tags.kind
            next.tags = tags.tags
            next.sentiment = tags.sentiment
            next.status = .done
        case .failure(.notAllowed):
            next.status = .failed
            say("Turn on Speech Recognition for Forget Me Not in Settings.", for: 5)
        case .failure:
            next.status = .failed
        }
        if let i = entries.firstIndex(where: { $0.id == id }) { entries[i] = next }
        let toSave = next
        _ = await Task.detached { try? JournalFiles.save(toSave, root: root) }.value
    }

    func delete(_ entry: JournalEntry) {
        if playingId == entry.id { stopPlayback() }
        entries.removeAll { $0.id == entry.id }
        Task {
            let root = await resolveRoot()
            await Task.detached { JournalFiles.delete(entry, root: root) }.value
        }
    }

    // MARK: - playback

    func togglePlay(_ entry: JournalEntry) {
        if playingId == entry.id { stopPlayback(); return }
        stopPlayback()
        guard !isRecording, let root else { return }
        let url = JournalFiles.audioURL(entry, root: root)
        guard FileManager.default.fileExists(atPath: url.path), let p = try? AVAudioPlayer(contentsOf: url) else {
            try? FileManager.default.startDownloadingUbiquitousItem(at: url)
            say("Still arriving from iCloud. Try again in a moment.", for: 4)
            return
        }
        try? AVAudioSession.sharedInstance().setActive(true)
        p.play()
        player = p
        playingId = entry.id
        playStarted = Date()
        playDuration = p.duration
        let length = p.duration
        playTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(length + 0.2))
            guard !Task.isCancelled else { return }
            self?.stopPlayback()
        }
    }

    func stopPlayback() {
        playTask?.cancel()
        playTask = nil
        player?.stop()
        player = nil
        playingId = nil
        playStarted = nil
    }

    // MARK: - notices

    private func say(_ text: String, for seconds: Double) {
        notice = text
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.notice = nil
        }
    }
}
