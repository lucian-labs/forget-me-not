import SwiftUI

/// The voice-note button that floats over the bottom-right of the main list.
/// Tap to start talking, tap again to save.
struct MicButton: View {
    @Environment(JournalStore.self) private var journal

    var body: some View {
        HStack(spacing: 10) {
            if journal.isRecording, let since = journal.recordingSince {
                TimelineView(.periodic(from: since, by: 1)) { context in
                    caption(Self.clock(context.date.timeIntervalSince(since)), color: WL.red)
                }
            } else if let notice = journal.notice {
                caption(notice, color: WL.text)
            }
            Button { journal.toggleRecording() } label: {
                Image(systemName: journal.isRecording ? "stop.fill" : "mic.fill")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(journal.isRecording ? Color.white : WL.bg)
                    .frame(width: 58, height: 58)
                    .background(journal.isRecording ? WL.red : WL.accent, in: Circle())
                    .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
            }
            .buttonStyle(.plain)
            .sensoryFeedback(.impact, trigger: journal.isRecording)
            .accessibilityLabel(journal.isRecording ? "Stop and save voice note" : "Record a voice note")
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: journal.isRecording)
        .animation(.easeInOut(duration: 0.2), value: journal.notice)
    }

    private func caption(_ text: String, color: Color) -> some View {
        Text(text)
            .font(WL.body(12, .bold)).foregroundStyle(color)
            .multilineTextAlignment(.trailing)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .wlPanel(fill: WL.surface, border: WL.border)
            .transition(.opacity.combined(with: .move(edge: .trailing)))
    }

    static func clock(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
