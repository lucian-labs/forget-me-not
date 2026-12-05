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
                        Text("Tap the microphone and say what you ate or how you feel. It shows up here, written down.")
                            .font(WL.body(13)).foregroundStyle(WL.muted)
                            .frame(maxWidth: .infinity).padding(.vertical, 40)
                    }

                    ForEach(days, id: \.day) { group in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(WL.t(group.day.formatted(.dateTime.weekday(.wide).month().day())))
                                .font(WL.header(10, .bold)).tracking(WL.trk(2)).foregroundStyle(WL.accent)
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
            MicButton().padding(.trailing, 18).padding(.bottom, 26)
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
        HStack(alignment: .top, spacing: 12) {
            Button { journal.togglePlay(entry) } label: {
                Image(systemName: journal.playingId == entry.id ? "stop.fill" : "play.fill")
                    .font(.system(size: 13, weight: .bold)).foregroundStyle(WL.accent)
                    .frame(width: 34, height: 34)
                    .wlPanel(fill: WL.bg, border: WL.border)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(journal.playingId == entry.id ? "Stop" : "Play recording")

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(entry.createdAt.formatted(date: .omitted, time: .shortened))
                        .font(WL.mono(11, .bold)).foregroundStyle(WL.text)
                    Text(WL.t(entry.kind)).font(WL.body(9, .bold)).tracking(WL.trk(1))
                        .foregroundStyle(kindColor(entry.kind))
                    Spacer(minLength: 4)
                    Text(MicButton.clock(entry.durationSeconds)).font(WL.mono(10)).foregroundStyle(WL.muted)
                }
                words(entry)
                if !entry.tags.isEmpty {
                    FlowLayout(spacing: 6) {
                        ForEach(entry.tags, id: \.self) { tag in
                            Text(tag).font(WL.body(10, .bold)).foregroundStyle(WL.muted)
                                .padding(.horizontal, 7).padding(.vertical, 3)
                                .wlStroke(WL.border)
                        }
                    }
                }
            }
        }
        .padding(12)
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
            Text(entry.transcript).font(WL.body(14)).foregroundStyle(WL.text)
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
