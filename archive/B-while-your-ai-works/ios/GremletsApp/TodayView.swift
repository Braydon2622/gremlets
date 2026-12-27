import SwiftUI
import GremletsCore

/// The morning briefing Claude left (gremlets_brief): at the top of Home for the rest of the day.
struct TodayCard: View {
    var brief: DeskBrief

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Today", systemImage: "sun.max.fill").font(.headline).foregroundStyle(.orange)
                Spacer()
                Text(SceneState.ago(brief.at)).font(.caption).foregroundStyle(.secondary)
            }
            if !brief.headline.isEmpty { Text(brief.headline).font(.title3.weight(.semibold)) }
            if !brief.top.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(brief.top.enumerated()), id: \.offset) { i, t in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("\(i + 1)").font(.subheadline.weight(.bold)).foregroundStyle(.orange).frame(width: 16)
                            Text(t).font(.subheadline)
                        }
                    }
                }
            }
            group("Get ready", brief.prep, icon: "checklist")
            group("Could skip", brief.skip, icon: "hand.raised")
        }
        .padding(14)
        .background(LinearGradient(colors: [.orange.opacity(0.16), .yellow.opacity(0.08)], startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    @ViewBuilder private func group(_ title: String, _ items: [String], icon: String) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Label(title, systemImage: icon).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(items, id: \.self) { t in
                    HStack(alignment: .firstTextBaseline, spacing: 6) { Text("•"); Text(t) }.font(.caption)
                }
            }
        }
    }
}

/// The morning briefing, set up in one go: a schedule on your Mac that starts Claude in your home folder with this.
enum Morning {
    static let title = "Morning briefing"
    static let prompt = """
    Morning briefing. Look at my calendar for today, my unread and flagged email from the last day, and my notes and \
    task lists (use whatever calendar, email, Notion or task tools you have; skip any you don't). Don't send, accept, \
    delete or change anything. Then call the gremlets_brief tool once with: a one-line headline for my day, my top 3 \
    priorities, what I need to prepare (meetings to read up on, things to bring), and what I could say no to or skip. \
    Keep each item under 90 characters and name real people, times and meetings. If something has to happen at a \
    certain time or place today, also set a gremlets_nudge for it. Then stop.
    """
    static var pin: DeskPin { DeskPin(id: DeskPin.home, kind: .project, title: title, at: 0) }
}

struct MorningSheet: View {
    @EnvironmentObject private var model: PhoneModel
    @Environment(\.dismiss) private var dismiss
    @State private var time = Calendar.current.date(bySettingHour: 7, minute: 0, second: 0, of: Date()) ?? Date()
    @State private var weekdays = true
    @State private var prompt = Morning.prompt

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute)
                    Picker("Days", selection: $weekdays) {
                        Text("Weekdays").tag(true)
                        Text("Every day").tag(false)
                    }
                    .pickerStyle(.segmented)
                } footer: {
                    Text("Your Mac starts Claude at this time (it needs to be awake). Claude reads your calendar, email and notes with the connectors you've set up in Claude Code, then leaves your day here and on your Lock Screen.")
                }
                Section("What Claude does") {
                    TextField("", text: $prompt, axis: .vertical).lineLimit(4...14).font(.callout)
                }
            }
            .navigationTitle(Morning.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Set Up") {
                        let c = Calendar.current.dateComponents([.hour, .minute], from: time)
                        model.schedule(Morning.pin, message: prompt, hour: c.hour ?? 7, minute: c.minute ?? 0,
                                       days: weekdays ? [2, 3, 4, 5, 6] : [1, 2, 3, 4, 5, 6, 7])
                        dismiss()
                    }
                    .disabled(prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

/// In the Scheduled section until there's a morning briefing.
struct MorningOffer: View {
    @EnvironmentObject private var model: PhoneModel
    @State private var open = false

    var body: some View {
        Button { open = true } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "sun.max.fill").font(.title3).foregroundStyle(.orange).frame(width: 28)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Set up a morning briefing").font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    Text("Every morning Claude reads your calendar, email and notes and leaves your top 3, what to get ready and what to skip.")
                        .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $open) { MorningSheet().environmentObject(model) }
    }
}
