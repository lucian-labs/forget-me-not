import Foundation
import FoundationModels

@available(iOS 26.0, *)
@Generable
struct GeneratedJournalTags {
    @Guide(description: "Exactly one of: food, feeling, note. Use food when the note says what was eaten or drunk, feeling when it is mostly about mood, energy or the body, otherwise note.")
    var kind: String
    @Guide(description: "Up to six short lowercase tags taken from the note: each food or drink, each mood or symptom, plus any activity or person named")
    var tags: [String]
}

/// Tags a voice note with the on-device model. Returns nil when the model isn't available
/// so the caller can fall back to the word list.
@available(iOS 26.0, *)
enum JournalModelTagger {
    static func generate(_ text: String) async -> (kind: String, tags: [String])? {
        guard case .available = SystemLanguageModel.default.availability else { return nil }
        do {
            let session = LanguageModelSession {
                "You label entries in a private spoken journal about food and mood. Only use words the note supports. Never add advice."
            }
            let made = try await session.respond(to: "Note: \(text)", generating: GeneratedJournalTags.self).content
            return (JournalTagger.clean(kind: made.kind), JournalTagger.clean(tags: made.tags))
        } catch {
            return nil
        }
    }
}
