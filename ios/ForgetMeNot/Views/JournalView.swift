import SwiftUI

/// Every voice note, newest first, grouped by day.
struct JournalView: View {
    @Environment(JournalStore.self) private var journal
    @Environment(\.dismiss) private var dismiss
    @State private var deleting: JournalEntry?

    private var days: [(day: Date, entries: [JournalEntry])] {
        let cal = Calendar.current
        return Dictionary(grouping: journal.entries) { cal.startOfDay(for: $0.createdAt) }
            .map { (day: $0.key, entries: $0.value.sorted { $0.createdAt > $1.createdAt }) }
            .sorted { $0.day > $1.day }
    }

    var body: some View {
        ZStack {
            WL.bg.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack {
                        Text(WL.t("Journal")).font(WL.header(15, .bold)).tracking(WL.trk(3)).foregroundStyle(WL.text)
                        Spacer()
                        Text("\(journal.entries.count)").font(WL.body(12, .bold)).foregroundStyle(WL.muted)
                        Button { dismiss() } label: {
                            Image(systemName: "xmark").font(.system(size: 15, weight: .bold)).foregroundStyle(WL.muted)
                        }
                        .accessibilityLabel("Close")
                    }

                    if journal.entries.isEmpty {
                        VStack(spacing: 14) {
                            Image(systemName: "waveform")
                                .font(.system(size: 34, weight: .semibold)).foregroundStyle(WL.accent)
                                .frame(width: 84, height: 84)
                                .background(WL.accent.opacity(0.13), in: Circle())
                            Text("Tap the microphone and say what you ate or how you feel. It shows up here, written down.")
                                .font(WL.body(13)).foregroundStyle(WL.muted)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 48).padding(.horizontal, 24)
                    }

                    ForEach(days, id: \.day) { group in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                Text(WL.t(dayTitle(group.day)))
                                    .font(WL.header(12, .bold)).tracking(WL.trk(2)).foregroundStyle(WL.accent)
                                Rectangle().fill(WL.line.opacity(0.6)).frame(height: 1)
                                Text("\(group.entries.count)").font(WL.mono(10)).foregroundStyle(WL.muted)
                            }
                            .padding(.bottom, 2)
                            ForEach(group.entries) { row($0) }
                        }
                    }

                    Text(journal.inCloud
                         ? "Your notes are saved in iCloud Drive, in Forget Me Not › Journal."
                         : "Your notes are saved on this device. Sign in to iCloud to keep them everywhere.")
                        .font(WL.body(10)).foregroundStyle(WL.muted)
                }
                .padding(20)
                .padding(.bottom, 90)   // room for the mic button
            }
        }
        .overlay(alignment: .bottomTrailing) {
            MicButton().padding(.trailing, 10).padding(.bottom, 16)
        }
        .preferredColorScheme(WL.isLight ? .light : .dark)
        .task { await journal.load() }
        .onDisappear { journal.stopPlayback() }
        .confirmationDialog("Delete this note?", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let deleting { journal.delete(deleting) }
                deleting = nil
            }
        } message: {
            Text("The recording and its text are removed from all your devices.")
        }
    }

    private func row(_ entry: JournalEntry) -> some View {
        let tint = kindColor(entry.kind)
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: kindIcon(entry.kind))
                .font(.system(size: 14, weight: .bold)).foregroundStyle(tint)
                .frame(width: 36, height: 36)
                .background(tint.opacity(0.16), in: Circle())
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text(entry.createdAt.formatted(date: .omitted, time: .shortened))
                        .font(WL.mono(12, .bold)).foregroundStyle(WL.text)
                    Text(WL.t(entry.kind)).font(WL.body(10, .bold)).tracking(WL.trk(1)).foregroundStyle(tint)
                    Spacer(minLength: 4)
                    if let mood = entry.sentiment, entry.status == .done {
                        Circle().fill(moodColor(mood)).frame(width: 8, height: 8)
                            .accessibilityLabel(mood > 0.25 ? "Sounds good" : mood < -0.25 ? "Sounds low" : "Sounds okay")
                    }
                }
                words(entry)
                player(entry, tint: tint)
                if !entry.tags.isEmpty {
                    FlowLayout(spacing: 6) {
                        ForEach(entry.tags, id: \.self) { tag in
                            Text(tag).font(WL.body(11, .bold)).foregroundStyle(tint)
                                .padding(.horizontal, 9).padding(.vertical, 4)
                                .background(tint.opacity(0.13), in: Capsule())
                        }
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .wlPanel(fill: WL.surface, border: WL.border)
        .contextMenu {
            if entry.status != .pending, !journal.isWorking(entry.id) {
                Button { Task { await journal.process(entry.id) } } label: {
                    Label("Write it down again", systemImage: "arrow.clockwise")
                }
            }
            Button(role: .destructive) { deleting = entry } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    /// Play button + the note's waveform, which fills in as it plays.
    private func player(_ entry: JournalEntry, tint: Color) -> some View {
        let playing = journal.playingId == entry.id
        let levels = entry.waveform.flatMap { $0.isEmpty ? nil : $0 } ?? Array(repeating: 0.22, count: 40)
        return Button { journal.togglePlay(entry) } label: {
            HStack(spacing: 10) {
                Image(systemName: playing ? "stop.fill" : "play.fill")
                    .font(.system(size: 11, weight: .bold)).foregroundStyle(WL.bg)
                    .frame(width: 28, height: 28)
                    .background(WL.accent, in: Circle())
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !playing)) { context in
                    WaveformBars(levels: levels,
                                 progress: playing ? played(at: context.date) : 0,
                                 color: WL.accent, dim: WL.muted.opacity(0.45),
                                 barWidth: 2.5, spacing: 2, height: 24)
                }
                Spacer(minLength: 4)
                Text(MicButton.clock(entry.durationSeconds)).font(WL.mono(10)).foregroundStyle(WL.muted)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(playing ? "Stop" : "Play recording")
    }

    private func played(at date: Date) -> Double {
        guard let start = journal.playStarted, journal.playDuration > 0 else { return 0 }
        return min(1, date.timeIntervalSince(start) / journal.playDuration)
    }

    private func kindIcon(_ kind: String) -> String {
        switch kind {
        case "food": "fork.knife"
        case "feeling": "heart.fill"
        default: "text.quote"
        }
    }

    private func moodColor(_ mood: Double) -> Color {
        mood > 0.25 ? WL.green : mood < -0.25 ? WL.red : WL.gold
    }

    private func dayTitle(_ day: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(day) { return "Today" }
        if cal.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.wide).month().day())
    }

    @ViewBuilder private func words(_ entry: JournalEntry) -> some View {
        if journal.isWorking(entry.id) || entry.status == .pending {
            Text("Writing it down…").font(WL.body(13)).foregroundStyle(WL.muted)
        } else if entry.status == .failed {
            HStack(spacing: 10) {
                Text("Couldn't make out the words.").font(WL.body(13)).foregroundStyle(WL.muted)
                Button("Try again") { Task { await journal.process(entry.id) } }
                    .font(WL.body(12, .bold)).foregroundStyle(WL.accent).buttonStyle(.plain)
            }
        } else {
            Text(entry.transcript).font(WL.body(15)).foregroundStyle(WL.text).lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
    }

    private func kindColor(_ kind: String) -> Color {
        switch kind {
        case "food": WL.gold
        case "feeling": WL.cyan
        default: WL.muted
        }
    }
}
