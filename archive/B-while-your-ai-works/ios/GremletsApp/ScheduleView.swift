import SwiftUI
import GremletsCore

/// Claude on a schedule: "every weekday at 8, run the tests in Weather App and tell me what broke". Your Mac keeps
/// the list and runs each one on time (ClaudeSchedule.swift); the replies come back under Recent chats.
struct ScheduledSection: View {
    @EnvironmentObject private var model: PhoneModel
    @State private var adding = false

    var body: some View {
        let runs = model.scheduledRuns
        if model.schedulesSupported || !runs.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Scheduled tasks").font(.headline)
                    if !runs.isEmpty { Text("\(runs.count)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary) }
                    Spacer()
                    Button { adding = true } label: { Image(systemName: "plus.circle.fill").font(.title3) }
                        .accessibilityLabel("Schedule Claude")
                        .disabled(model.pins.isEmpty)
                }
                ForEach(runs) { ScheduledRunCard(run: $0) }
                if !model.schedules.contains(where: { $0.pin == DeskPin.home && $0.title == Morning.title }) { MorningOffer() }
                if model.schedules.isEmpty && runs.isEmpty {
                    Text("Have Claude do something on its own, on time: run the tests every morning, tidy up on Fridays, write a summary every evening.")
                        .font(.subheadline).foregroundStyle(.secondary)
                } else {
                    ForEach(model.schedules) { ScheduleRow(item: $0) }
                }
            }
            .sheet(isPresented: $adding) { ScheduleSheet().environmentObject(model) }
        }
    }
}

private struct ScheduleRow: View {
    @EnvironmentObject private var model: PhoneModel
    var item: DeskSchedule

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: item.once ? "clock" : "clock.arrow.circlepath").font(.title3).foregroundStyle(.tint).frame(width: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.when()).font(.subheadline.weight(.semibold))
                Text("\(item.title): \(item.message)").font(.caption).foregroundStyle(.secondary).lineLimit(2)
                if let last = item.last {
                    Label(item.lastOK == true ? "Ran \(SceneState.ago(last))" : "Didn't run \(SceneState.ago(last)) (Mac asleep or project gone)",
                          systemImage: item.lastOK == true ? "checkmark.circle" : "exclamationmark.triangle")
                        .font(.caption2).foregroundStyle(item.lastOK == true ? Color.secondary : Color.orange)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contextMenu {
            Button { model.runNow(item) } label: { Label("Run Now", systemImage: "play.fill") }
            Button(role: .destructive) { model.unschedule(item) } label: { Label("Delete", systemImage: "trash") }
        }
    }
}

/// Pick a pinned project or page, what to tell Claude, and when.
struct ScheduleSheet: View {
    @EnvironmentObject private var model: PhoneModel
    @Environment(\.dismiss) private var dismiss
    var pin: DeskPin? = nil
    @State private var chosen: String = ""
    @State private var message = ""
    @State private var time = Calendar.current.date(bySettingHour: 8, minute: 0, second: 0, of: .now) ?? .now
    @State private var repeatMode = Repeat.weekdays
    @State private var days: Set<Int> = [2, 3, 4, 5, 6]

    enum Repeat: String, CaseIterable { case once = "Once", daily = "Every day", weekdays = "Weekdays", custom = "Pick days" }

    private static let ideas = [
        "Run the tests and tell me what broke, with a fix for each.",
        "Look over yesterday's commits for bugs and anything risky.",
        "Check for outdated dependencies and update the safe ones on a new branch.",
        "Write a short summary of what changed this week.",
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section("On") {
                    Picker("Project or page", selection: $chosen) {
                        ForEach(model.pins) { p in
                            Label(p.title, systemImage: p.kind == .project ? "folder" : "doc.richtext").tag(p.id)
                        }
                    }
                }
                Section {
                    TextField("What should Claude do?", text: $message, axis: .vertical).lineLimit(3...8)
                    Menu("Ideas") {
                        ForEach(Self.ideas, id: \.self) { i in Button(i) { message = i } }
                    }
                } header: { Text("Tell Claude") }
                Section {
                    DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute)
                    Picker("Repeat", selection: $repeatMode) {
                        ForEach(Repeat.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    if repeatMode == .custom {
                        HStack(spacing: 6) {
                            ForEach(1...7, id: \.self) { d in
                                let on = days.contains(d)
                                Button(String(Calendar.current.veryShortWeekdaySymbols[d - 1])) {
                                    if on { days.remove(d) } else { days.insert(d) }
                                }
                                .frame(maxWidth: .infinity)
                                .buttonStyle(.bordered)
                                .tint(on ? .accentColor : .secondary)
                            }
                        }
                    }
                } header: { Text("When") } footer: {
                    Text("Your Mac opens a Claude Code window at this time and gives it your message, so it needs to be awake. Replies and questions come here as usual.")
                }
            }
            .navigationTitle("Schedule Claude")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Schedule") {
                        guard let p = model.pins.first(where: { $0.id == chosen }) else { return }
                        let c = Calendar.current.dateComponents([.hour, .minute], from: time)
                        model.schedule(p, message: message, hour: c.hour ?? 8, minute: c.minute ?? 0, days: chosenDays)
                        dismiss()
                    }
                    .disabled(chosen.isEmpty || message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              || (repeatMode == .custom && days.isEmpty))
                }
            }
            .onAppear { if chosen.isEmpty { chosen = pin?.id ?? model.pins.first?.id ?? "" } }
        }
    }

    private var chosenDays: [Int] {
        switch repeatMode {
        case .once: []
        case .daily: Array(1...7)
        case .weekdays: [2, 3, 4, 5, 6]
        case .custom: days.sorted()
        }
    }
}
