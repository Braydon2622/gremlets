import SwiftUI
import GremletsCore

/// Your week: a few goals ("Gym, 3 times"), ticked off here, with Siri, or by Claude when it sees the evidence. Your
/// Gremlet thrives when you're on pace and wilts when the week gets away from you. On Sundays Claude can leave a review.
struct GoalsSection: View {
    @EnvironmentObject private var model: PhoneModel
    @State private var editing: GoalEdit?

    private var now: Double { Date().timeIntervalSince1970 }

    var body: some View {
        if model.goalsSupported {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Goals").font(.title3.weight(.semibold))
                    Spacer()
                    if model.goals.count < DeskGoal.keep {
                        Button { editing = GoalEdit(goal: nil) } label: { Image(systemName: "plus.circle.fill").font(.title3) }
                            .accessibilityLabel("Add a goal")
                    }
                }
                if let w = model.desk?.week, w.current(now: now) { WeekCard(review: w) }
                if model.goals.isEmpty {
                    Text("Pick a few things for the week, like Gym 3 times or Call family once. Tick them off here or say \"Hey Siri, log Gym in Gremlets\". Claude can tick them off too, and your Gremlet grows with you.")
                        .font(.subheadline).foregroundStyle(.secondary)
                } else {
                    GremletHealthCard(goals: model.goals, species: model.snapshot?.gremlets.first?.species)
                    ForEach(model.goals) { g in
                        GoalRow(goal: g, edit: { editing = GoalEdit(goal: g) })
                    }
                }
                if !model.schedules.contains(where: { $0.pin == DeskPin.home && $0.title == WeeklyReview.title }), !model.goals.isEmpty,
                   model.schedulesSupported {
                    WeeklyOffer()
                }
            }
            .sheet(item: $editing) { e in GoalSheet(goal: e.goal).environmentObject(model) }
        }
    }
}

struct GoalEdit: Identifiable {
    var goal: DeskGoal?
    var id: String { goal?.id ?? "new" }
}

/// Your Gremlet, looking as well as your week is going, with the last few weeks underneath.
private struct GremletHealthCard: View {
    var goals: [DeskGoal]
    var species: String?
    @State private var bounce = false

    var body: some View {
        let now = Date().timeIntervalSince1970
        let health = DeskWeekMath.health(goals, now: now)
        let score = DeskWeekMath.score(goals, now: now)
        let past = DeskWeekMath.history(goals, now: now)
        HStack(spacing: 14) {
            ZStack(alignment: .topTrailing) {
                GremletSprite(species: species ?? "cairnling2", doing: health == .wilting ? .sleeping : .wandering)
                    .frame(width: 64, height: 64)
                    .saturation(health == .wilting ? 0.35 : 1)
                    .scaleEffect(health == .thriving ? (bounce ? 1.12 : 1.04) : (health == .wilting ? 0.9 : 1))
                    .rotationEffect(.degrees(health == .wilting ? 8 : 0), anchor: .bottom)
                    .animation(health == .thriving ? .easeInOut(duration: 0.9).repeatForever(autoreverses: true) : .default, value: bounce)
                Image(systemName: symbol(health)).font(.caption).foregroundStyle(color(health))
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(health.words).font(.headline).foregroundStyle(color(health))
                Text("\(Int((score * 100).rounded()))% of this week's goals").font(.subheadline).foregroundStyle(.secondary)
                if !past.isEmpty {
                    HStack(alignment: .bottom, spacing: 4) {
                        ForEach(Array(past.enumerated()), id: \.offset) { _, s in
                            RoundedRectangle(cornerRadius: 2).fill(.green.opacity(0.35 + 0.65 * s))
                                .frame(width: 10, height: max(3, 22 * s))
                        }
                        RoundedRectangle(cornerRadius: 2).fill(color(health)).frame(width: 10, height: max(3, 22 * score))
                    }
                    .frame(height: 22, alignment: .bottom)
                    .accessibilityLabel("Past weeks")
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(color(health).opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onAppear { bounce = true }
    }

    private func color(_ h: DeskWeekMath.Health) -> Color {
        switch h { case .thriving: .green; case .growing: .teal; case .wilting: .orange; case .resting: .secondary }
    }

    private func symbol(_ h: DeskWeekMath.Health) -> String {
        switch h { case .thriving: "camera.macro"; case .growing: "leaf.fill"; case .wilting: "cloud.drizzle.fill"; case .resting: "moon.zzz.fill" }
    }
}

private struct GoalRow: View {
    @EnvironmentObject private var model: PhoneModel
    var goal: DeskGoal
    var edit: () -> Void

    var body: some View {
        let now = Date().timeIntervalSince1970
        let p = goal.progress(now: now)
        HStack(spacing: 12) {
            ZStack {
                Circle().stroke(.secondary.opacity(0.2), lineWidth: 5)
                Circle().trim(from: 0, to: p).stroke(p >= 1 ? Color.green : .teal, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(goal.count(now: now))").font(.caption.weight(.bold))
            }
            .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(goal.title).font(.subheadline.weight(.semibold))
                Text(p >= 1 ? "Done for the week" : goal.line(now: now)).font(.caption).foregroundStyle(.secondary)
                if let n = goal.note { Text(n).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
            }
            Spacer(minLength: 0)
            Button { model.mark(goal) } label: {
                Image(systemName: "plus").font(.body.weight(.semibold)).frame(width: 36, height: 36)
                    .background(.teal.opacity(0.15), in: Circle())
            }
            .buttonStyle(.plain)
            .sensoryFeedback(.success, trigger: goal.marks.count)
            .accessibilityLabel("Tick off \(goal.title)")
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .contextMenu {
            Button { model.mark(goal) } label: { Label("Tick Off", systemImage: "plus") }
            if goal.count(now: now) > 0 { Button { model.unmark(goal) } label: { Label("Undo Last Tick", systemImage: "arrow.uturn.backward") } }
            Button { edit() } label: { Label("Edit", systemImage: "pencil") }
            Button(role: .destructive) { model.removeGoal(goal) } label: { Label("Remove", systemImage: "trash") }
        }
    }
}

/// Claude's weekly review.
private struct WeekCard: View {
    var review: DeskWeekReview

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Your week", systemImage: review.mood == .great ? "party.popper.fill" : (review.mood == .rough ? "cloud.sun.fill" : "leaf.fill"))
                    .font(.headline).foregroundStyle(.teal)
                Spacer()
                Text(SceneState.ago(review.at)).font(.caption).foregroundStyle(.secondary)
            }
            if !review.headline.isEmpty { Text(review.headline).font(.subheadline.weight(.semibold)) }
            ForEach(review.wins, id: \.self) { w in
                HStack(alignment: .firstTextBaseline, spacing: 6) { Image(systemName: "checkmark").foregroundStyle(.green); Text(w) }.font(.caption)
            }
            ForEach(review.next, id: \.self) { n in
                HStack(alignment: .firstTextBaseline, spacing: 6) { Image(systemName: "arrow.right").foregroundStyle(.teal); Text(n) }.font(.caption)
            }
        }
        .padding(12)
        .background(.teal.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct GoalSheet: View {
    @EnvironmentObject private var model: PhoneModel
    @Environment(\.dismiss) private var dismiss
    var goal: DeskGoal?
    @State private var title = ""
    @State private var per = 3
    @State private var how = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Gym, Write, Call family…", text: $title)
                    Stepper(per == 1 ? "Once a week" : "\(per) times a week", value: $per, in: 1...21)
                }
                Section {
                    TextField("A Workout event on my calendar", text: $how, axis: .vertical).lineLimit(1...4)
                } header: {
                    Text("How Claude can tell (optional)")
                } footer: {
                    Text("In the weekly review Claude looks for this (your calendar, commits, notes) and ticks the goal off for you.")
                }
            }
            .navigationTitle(goal == nil ? "New Goal" : "Edit Goal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(goal == nil ? "Add" : "Save") {
                        model.saveGoal(id: goal?.id, title: title, per: per, how: how)
                        dismiss()
                    }
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                if let g = goal { title = g.title; per = g.per; how = g.how ?? "" }
            }
        }
    }
}

/// The Sunday review, set up in one go (like the morning briefing).
enum WeeklyReview {
    static let title = "Weekly review"
    static let prompt = """
    Weekly review. Call gremlets_goals to see my goals and this week's ticks. For each goal, look for evidence it \
    happened that isn't ticked yet (my calendar, email, notes, and commits in my projects; use whatever tools you \
    have, skip any you don't) and tick it off with gremlets_goal_log, with a short note of what you saw. Don't change, \
    send or delete anything. Then call gremlets_week once: mood great if I hit most goals, okay if about half, rough \
    otherwise; a warm one-line headline; up to 4 real wins from the week (not only the goals); and up to 3 small, \
    concrete next steps for the coming week. Then stop.
    """
    static var pin: DeskPin { DeskPin(id: DeskPin.home, kind: .project, title: title, at: 0) }
}

private struct WeeklyOffer: View {
    @EnvironmentObject private var model: PhoneModel
    @State private var asking = false

    var body: some View {
        Button { asking = true } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "calendar.badge.checkmark").font(.title3).foregroundStyle(.teal).frame(width: 28)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Set up a Sunday review").font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    Text("Sunday at 6 pm Claude checks your week for proof of each goal, ticks them off and leaves your wins and next steps.")
                        .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(.teal.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .confirmationDialog("Every Sunday at 6 pm your Mac starts Claude with the weekly review (it needs to be awake).",
                            isPresented: $asking, titleVisibility: .visible) {
            Button("Set Up") { model.schedule(WeeklyReview.pin, message: WeeklyReview.prompt, hour: 18, minute: 0, days: [1]) }
        }
    }
}
