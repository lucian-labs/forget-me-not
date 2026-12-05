import Foundation
import NaturalLanguage
import Speech

/// Fires once, from whichever speech callback gets there first.
private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var fired = false
    func fire() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if fired { return false }
        fired = true
        return true
    }
}

/// Turns a finished clip into text. Stays on the device wherever the system supports it.
/// Deliberately not main-actor: the speech callbacks arrive on a background queue, and a
/// closure that inherited main-actor isolation would trap there.
enum JournalTranscriber {
    enum Failure: Error { case notAllowed, unavailable, noWords }

    static func authorize() async -> Bool {
        await withCheckedContinuation { c in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
        }
    }

    static func transcribe(_ url: URL) async -> Result<String, Failure> {
        guard await authorize() else { return .failure(.notAllowed) }
        guard let recognizer = SFSpeechRecognizer(), recognizer.isAvailable else { return .failure(.unavailable) }
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.shouldReportPartialResults = false
        request.addsPunctuation = true
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
        return await withCheckedContinuation { c in
            let once = Once()
            recognizer.recognitionTask(with: request) { result, error in
                _ = recognizer   // keep the recognizer alive until the task reports back
                if let result, result.isFinal {
                    let text = result.bestTranscription.formattedString
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if once.fire() { c.resume(returning: text.isEmpty ? .failure(.noWords) : .success(text)) }
                } else if error != nil {
                    if once.fire() { c.resume(returning: .failure(.noWords)) }
                }
            }
        }
    }
}

/// Sorts a note into food / feeling / note, pulls a few tags, and scores the mood.
enum JournalTagger {
    struct Tags: Sendable {
        var kind: String
        var tags: [String]
        var sentiment: Double?
    }

    static let kinds = ["food", "feeling", "note"]

    static func tag(_ text: String) async -> Tags {
        let mood = sentiment(text)
        if #available(iOS 26.0, *), let made = await JournalModelTagger.generate(text) {
            return Tags(kind: made.kind, tags: made.tags, sentiment: mood)
        }
        return Tags(kind: guessKind(text), tags: [], sentiment: mood)
    }

    /// −1 … 1 from Apple's on-device sentiment tagger.
    static func sentiment(_ text: String) -> Double? {
        guard !text.isEmpty else { return nil }
        let tagger = NLTagger(tagSchemes: [.sentimentScore])
        tagger.string = text
        let (tag, _) = tagger.tag(at: text.startIndex, unit: .paragraph, scheme: .sentimentScore)
        return tag.flatMap { Double($0.rawValue) }
    }

    /// Word-list fallback for devices without Apple Intelligence.
    static func guessKind(_ text: String) -> String {
        let words = Set(text.lowercased().split { !$0.isLetter }.map(String.init))
        let food: Set = ["ate", "eat", "eating", "eaten", "breakfast", "lunch", "dinner", "supper",
                         "snack", "snacked", "drank", "drink", "coffee", "meal", "food"]
        let feeling: Set = ["feel", "feeling", "felt", "mood", "tired", "anxious", "happy", "sad",
                            "stressed", "calm", "angry", "sick", "energy", "exhausted"]
        if !words.isDisjoint(with: food) { return "food" }
        if !words.isDisjoint(with: feeling) { return "feeling" }
        return "note"
    }

    static func clean(kind: String) -> String {
        let k = kind.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        return kinds.contains(k) ? k : "note"
    }

    static func clean(tags: [String]) -> [String] {
        var seen = Set<String>()
        return tags
            .map { $0.lowercased().trimmingCharacters(in: CharacterSet.alphanumerics.inverted) }
            .filter { !$0.isEmpty && $0.count <= 30 && seen.insert($0).inserted }
            .prefix(6).map { $0 }
    }
}
