import SwiftUI

/// The voice-note button that floats over the bottom-right of the main list.
/// Tap to start talking, tap again to save. While recording it breathes with your voice
/// and a small pill shows the time and moving bars.
struct MicButton: View {
    @Environment(JournalStore.self) private var journal

    private var level: CGFloat { CGFloat(journal.levels.last ?? 0) }

    var body: some View {
        HStack(spacing: 12) {
            if journal.isRecording, let since = journal.recordingSince {
                recordingPill(since: since)
            } else if let notice = journal.notice {
                Text(notice)
                    .font(WL.body(12, .bold)).foregroundStyle(WL.text)
                    .multilineTextAlignment(.trailing)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().stroke(WL.border.opacity(0.6), lineWidth: 1))
                    .transition(.opacity.combined(with: .move(edge: .trailing)))
            }
            button
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: journal.isRecording)
        .animation(.easeInOut(duration: 0.2), value: journal.notice)
    }

    private var button: some View {
        Button { journal.toggleRecording() } label: {
            ZStack {
                // Halo: swells with your voice while recording, a quiet ring otherwise.
                Circle()
                    .fill((journal.isRecording ? WL.red : WL.accent).opacity(journal.isRecording ? 0.22 : 0.14))
                    .frame(width: 62, height: 62)
                    .scaleEffect(journal.isRecording ? 1.15 + level * 0.55 : 1.12)
                    .animation(.easeOut(duration: 0.12), value: level)
                Circle()
                    .fill(LinearGradient(
                        colors: journal.isRecording ? [WL.red, WL.red.opacity(0.78)] : [WL.accent, WL.accent.opacity(0.78)],
                        startPoint: .top, endPoint: .bottom))
                    .frame(width: 62, height: 62)
                    .overlay(Circle().stroke(.white.opacity(0.18), lineWidth: 1))
                    .shadow(color: (journal.isRecording ? WL.red : WL.accent).opacity(0.45), radius: 12, y: 4)
                Image(systemName: journal.isRecording ? "stop.fill" : "mic.fill")
                    .font(.system(size: journal.isRecording ? 20 : 24, weight: .bold))
                    .foregroundStyle(journal.isRecording ? Color.white : WL.bg)
                    .contentTransition(.symbolEffect(.replace))
            }
            .frame(width: 76, height: 76)
        }
        .buttonStyle(PressScale())
        .sensoryFeedback(.impact, trigger: journal.isRecording)
        .accessibilityLabel(journal.isRecording ? "Stop and save voice note" : "Record a voice note")
    }

    private func recordingPill(since: Date) -> some View {
        HStack(spacing: 10) {
            Circle().fill(WL.red).frame(width: 8, height: 8)
                .phaseAnimator([1.0, 0.25]) { dot, phase in dot.opacity(phase) } animation: { _ in .easeInOut(duration: 0.7) }
            TimelineView(.periodic(from: since, by: 1)) { context in
                Text(Self.clock(context.date.timeIntervalSince(since)))
                    .font(WL.mono(13, .bold)).foregroundStyle(WL.text)
                    .monospacedDigit()
            }
            WaveformBars(levels: Self.padded(journal.levels, to: 24), color: WL.red, barWidth: 2.5, spacing: 2, height: 22)
                .animation(.easeOut(duration: 0.1), value: journal.levels)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(WL.red.opacity(0.45), lineWidth: 1))
        .transition(.opacity.combined(with: .scale(scale: 0.85, anchor: .trailing)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Recording")
    }

    /// Left-pad with silence so the bars scroll in from the right.
    private static func padded(_ levels: [Float], to count: Int) -> [Double] {
        Array(repeating: 0, count: max(0, count - levels.count)) + levels.map(Double.init)
    }

    static func clock(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

private struct PressScale: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// Rounded loudness bars. `progress` (0…1) tints the played part during playback.
struct WaveformBars: View {
    var levels: [Double]
    var progress: Double? = nil
    var color: Color
    var dim: Color? = nil
    var barWidth: CGFloat = 3
    var spacing: CGFloat = 2
    var height: CGFloat = 26

    var body: some View {
        HStack(alignment: .center, spacing: spacing) {
            ForEach(Array(levels.enumerated()), id: \.offset) { i, level in
                Capsule()
                    .fill(tint(i))
                    .frame(width: barWidth, height: max(barWidth, CGFloat(level) * height))
            }
        }
        .frame(height: height)
    }

    private func tint(_ i: Int) -> Color {
        guard let progress else { return color }
        return Double(i) / Double(max(levels.count, 1)) < progress ? color : (dim ?? color.opacity(0.3))
    }
}
