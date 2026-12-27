import SwiftUI
import PhotosUI
import GremletsCore

// Hand-offs on the phone (the Mac runs them: Sources/Gremlets/HandOffDesk.swift). What's working, what needs you,
// a swipe deck to review what came back (right ships, left sends it back, hold to say what to change), a box to hand
// off something new (with a screenshot), and the shipping streak with each Gremlet's rarity orb.

/// The phone's side of hand-offs: proof pictures and diffs, and what you did here before the Mac's next note.
@MainActor
final class TaskPhone: ObservableObject {
    static let shared = TaskPhone()
    @Published private(set) var proofs = DeskTaskProofs()
    /// Tasks acted on here (ship, send back…), hidden from the deck until the Mac catches up.
    @Published var acted: [String: String] = [:]

    func refresh() async {
        if let p = await WidgetStore.fetchTaskProofs() { proofs = p }
    }

    func act(_ t: DeskTask, _ op: String, text: String? = nil, model: PhoneModel) {
        acted[t.id] = op
        if model.demo { model.message = "With your real Mac, this \(op == "ship" ? "ships the change" : "goes back to the Gremlet")."; return }
        Task {
            let ok = await PhoneSender.send(action: "task", ask: t.id, text: text, title: op)
            if !ok { acted[t.id] = nil; model.message = "Couldn't reach your Mac. Check the internet connection." }
            try? await Task.sleep(for: .seconds(5))
            await model.refreshDesk()
            await refresh()
        }
    }

    func image(_ b64: String?) -> UIImage? { b64.flatMap { Data(base64Encoded: $0) }.flatMap(UIImage.init(data:)) }
}

extension PhoneModel {
    var tasks: [DeskTask] { desk?.tasks ?? [] }
    var ships: DeskShips? { desk?.ships }
}

/// The section at the top of Home.
struct TasksSection: View {
    @EnvironmentObject private var model: PhoneModel
    @ObservedObject private var phone = TaskPhone.shared
    @State private var reviewing = false
    @State private var composing = false

    private var live: [DeskTask] { model.tasks.filter { phone.acted[$0.id] == nil || !$0.state.isOpen } }
    private var ready: [DeskTask] { live.filter { [.ready, .stuck, .failed].contains($0.state) && phone.acted[$0.id] == nil } }
    private var needs: [DeskTask] { live.filter { $0.state == .asking && phone.acted[$0.id] == nil } }
    private var working: [DeskTask] { live.filter { $0.state.isActive && $0.state != .asking } }
    private var queued: [DeskTask] { live.filter { $0.state == .queued } }
    private var shipped: [DeskTask] {
        let day = Date().timeIntervalSince1970 - 86_400
        return model.tasks.filter { $0.state == .shipped && ($0.shippedAt ?? 0) > day }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Your Gremlets").font(.title3.weight(.bold))
                Spacer()
                if let s = model.ships, s.streak > 0 {
                    Label("\(s.streak) day\(s.streak == 1 ? "" : "s")", systemImage: "flame.fill")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.orange)
                }
                Button { composing = true } label: { Label("Hand Off", systemImage: "plus.circle.fill").font(.subheadline.weight(.semibold)) }
                    .buttonStyle(.borderedProminent).controlSize(.small).clipShape(Capsule())
            }
            if !ready.isEmpty {
                Button { reviewing = true } label: { ReadyBanner(tasks: ready) }.buttonStyle(.plain)
            }
            ForEach(needs) { NeedsCard(task: $0) }
            ForEach(working) { WorkingCard(task: $0) }
            if !queued.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(queued) { t in
                        HStack {
                            Image(systemName: t.night == true ? "moon.stars.fill" : "hourglass").foregroundStyle(.indigo)
                            Text(t.title).font(.subheadline)
                            Spacer()
                            Text(t.night == true ? "Tonight" : "Queued").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .card()
            }
            if !shipped.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Shipped today").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(shipped) { t in
                        HStack(spacing: 10) {
                            GremletBadge(species: t.gremlet, rarity: t.rarity, size: 28)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(t.title).font(.subheadline.weight(.medium)).lineLimit(1)
                                Text(t.project).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if phone.acted[t.id] == "undo" { Text("Undoing…").font(.caption).foregroundStyle(.secondary) }
                            else { Button("Undo") { phone.act(t, "undo", model: model) }.font(.caption.weight(.semibold)).buttonStyle(.bordered).controlSize(.mini) }
                        }
                    }
                }
                .card()
            }
            if let s = model.ships, s.recap.shipped > 0 { ShipRecapCard(ships: s) }
            if model.tasks.isEmpty && model.ships == nil {
                Text("Give a Gremlet a job: it works in its own copy of the project and comes back for you to swipe right to ship.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .task { await phone.refresh() }
        .onChange(of: model.tasks.map(\.updated)) { _ in Task { await phone.refresh() } }
        .fullScreenCover(isPresented: $reviewing) { ReviewDeck(tasks: ready).environmentObject(model) }
        .sheet(isPresented: $composing) { HandOffComposer().environmentObject(model) }
    }
}

private extension View {
    func card() -> some View {
        padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

/// A Gremlet's sprite with its rarity orb.
struct GremletBadge: View {
    var species: String?
    var rarity: OrbRarity
    var size: CGFloat = 36
    var night = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if let id = species, let img = SpriteBook.frame(id, tag: "idle") {
                    Image(decorative: img, scale: 1).resizable().interpolation(.none).aspectRatio(contentMode: .fit)
                } else {
                    Image(systemName: "leaf.fill").resizable().aspectRatio(contentMode: .fit).foregroundStyle(.green).padding(size * 0.15)
                }
            }
            .frame(width: size, height: size)
            Orb(rarity: rarity, size: size * 0.34).offset(x: size * 0.08, y: -size * 0.06)
            if night { Text("🔦").font(.system(size: size * 0.3)).offset(x: -size * 0.6, y: -size * 0.05) }
        }
    }
}

/// The rarity orb: gray, green, blue, purple, orange, then pink-red.
struct Orb: View {
    var rarity: OrbRarity
    var size: CGFloat

    var body: some View {
        let (r, g, b) = rarity.rgb
        let c = Color(red: r, green: g, blue: b)
        Circle()
            .fill(RadialGradient(colors: [.white.opacity(0.95), c, c.opacity(0.8)], center: UnitPoint(x: 0.35, y: 0.3), startRadius: 0, endRadius: size * 0.7))
            .frame(width: size, height: size)
            .overlay(Circle().strokeBorder(.white.opacity(0.6), lineWidth: 0.5))
            .shadow(color: c.opacity(rarity >= .rare ? 0.9 : 0.35), radius: rarity >= .epic ? 5 : 2)
            .accessibilityLabel("\(rarity.name) orb")
    }
}

private struct ReadyBanner: View {
    var tasks: [DeskTask]

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: -10) {
                ForEach(tasks.prefix(3)) { GremletBadge(species: $0.gremlet, rarity: $0.rarity, size: 34) }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("\(Set(tasks.map { $0.race ?? $0.id }).count) ready to review").font(.headline)
                Text(tasks.first.map { $0.title } ?? "").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.subheadline.weight(.bold)).foregroundStyle(.secondary)
        }
        .padding(14)
        .background(
            LinearGradient(colors: [Color.green.opacity(0.25), Color.teal.opacity(0.18)], startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.green.opacity(0.35)))
    }
}

private struct WorkingCard: View {
    var task: DeskTask

    var body: some View {
        HStack(spacing: 12) {
            GremletBadge(species: task.gremlet, rarity: task.rarity, size: 40, night: task.night == true)
            VStack(alignment: .leading, spacing: 3) {
                Text(task.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                HStack(spacing: 6) {
                    StagePill(state: task.state)
                    Text(task.stage ?? task.project).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
            Text(SceneState.ago(task.updated)).font(.caption2).foregroundStyle(.tertiary)
        }
        .card()
    }
}

private struct StagePill: View {
    var state: HandOffState
    var body: some View {
        let c: Color = switch state {
        case .planning: .purple
        case .working: .blue
        case .testing: .teal
        case .asking: .orange
        case .ready: .green
        default: .gray
        }
        Text(state.label).font(.caption2.weight(.bold)).foregroundStyle(c)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(c.opacity(0.15), in: Capsule())
    }
}

/// A plan to OK, or a command to allow.
private struct NeedsCard: View {
    @EnvironmentObject private var model: PhoneModel
    @ObservedObject private var phone = TaskPhone.shared
    var task: DeskTask

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                GremletBadge(species: task.gremlet, rarity: task.rarity, size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(task.title).font(.subheadline.weight(.semibold))
                    Text(task.project).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                StagePill(state: .asking)
            }
            if let plan = task.plan, task.ask?.kind == .plan {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(plan.enumerated()), id: \.offset) { i, s in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("\(i + 1)").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                            Text(s).font(.subheadline)
                        }
                    }
                }
            }
            if let a = task.ask {
                Text(a.text).font(a.kind == .permission ? .system(.footnote, design: .monospaced) : .subheadline.weight(.medium))
                FlowButtons(options: a.options) { o in phone.act(task, "answer", text: o, model: model) }
            }
        }
        .padding(14)
        .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.orange.opacity(0.3)))
    }
}

private struct FlowButtons: View {
    var options: [String]
    var tap: (String) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(options.enumerated()), id: \.offset) { i, o in
                Button { tap(o) } label: { Text(o).frame(maxWidth: .infinity) }
                    .buttonStyle(.bordered)
                    .tint(i == 0 ? .accentColor : o == "Deny" ? .red : .secondary)
            }
        }
    }
}

// MARK: - Review deck

/// Swipe right to ship, left to send it back, hold to say what to change.
struct ReviewDeck: View {
    @EnvironmentObject private var model: PhoneModel
    @ObservedObject private var phone = TaskPhone.shared
    @Environment(\.dismiss) private var dismiss
    var tasks: [DeskTask]
    @State private var drag: CGSize = .zero
    @State private var telling: DeskTask?
    @State private var diff: DeskReview?

    /// One card per task, one per race.
    private var cards: [[DeskTask]] {
        var seen = Set<String>(), out: [[DeskTask]] = []
        for t in tasks where phone.acted[t.id] == nil {
            if let r = t.race {
                guard !seen.contains(r) else { continue }
                seen.insert(r)
                out.append(tasks.filter { $0.race == r }.sorted { ($0.variant ?? 0) < ($1.variant ?? 0) })
            } else { out.append([t]) }
        }
        return out
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if let top = cards.first {
                    ZStack {
                        ForEach(Array(cards.dropFirst().prefix(2).enumerated().reversed()), id: \.offset) { i, c in
                            ProofCard(tasks: c, diff: $diff).scaleEffect(1 - CGFloat(i + 1) * 0.04).offset(y: CGFloat(i + 1) * 14).opacity(0.6)
                                .allowsHitTesting(false)
                        }
                        ProofCard(tasks: top, diff: $diff)
                            .overlay(alignment: .topLeading) { stamp("SHIP", .green, drag.width > 40) }
                            .overlay(alignment: .topTrailing) { stamp("SEND BACK", .orange, drag.width < -40) }
                            .offset(x: drag.width, y: drag.height * 0.2)
                            .rotationEffect(.degrees(Double(drag.width) / 22))
                            .gesture(top.count == 1 ? DragGesture()
                                .onChanged { drag = $0.translation }
                                .onEnded { v in
                                    if v.translation.width > 120 { decide(top[0], ship: true) }
                                    else if v.translation.width < -120 { telling = top[0]; withAnimation(.spring) { drag = .zero } }
                                    else { withAnimation(.spring) { drag = .zero } }
                                } : nil)
                            .onLongPressGesture(minimumDuration: 0.5) { if top.count == 1 { telling = top[0] } }
                    }
                    .frame(maxHeight: .infinity)
                    if top.count == 1 {
                        HStack(spacing: 22) {
                            circle("arrow.uturn.left", .orange, "Send back") { telling = top[0] }
                            circle("arrow.clockwise", .blue, "Try again") { phone.act(top[0], "again", model: model) }
                            circle("checkmark", .green, "Ship it", big: true) { decide(top[0], ship: true) }
                        }
                        Text("Swipe right to ship · left to send back · hold to say what to change")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        HStack(spacing: 12) {
                            ForEach(Array(top.enumerated()), id: \.element.id) { i, t in
                                Button { phone.act(t, "ship", model: model) } label: {
                                    Label("Pick \(i == 0 ? "A" : "B")", systemImage: "trophy.fill").frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.borderedProminent).tint(i == 0 ? .blue : .purple).controlSize(.large)
                            }
                        }
                    }
                } else {
                    Spacer()
                    VStack(spacing: 10) {
                        Image(systemName: "checkmark.seal.fill").font(.system(size: 56)).foregroundStyle(.green)
                        Text("All reviewed").font(.title2.weight(.bold))
                        if let s = model.ships, s.streak > 0 { Text("🔥 \(s.streak)-day shipping streak").foregroundStyle(.secondary) }
                    }
                    Spacer()
                }
            }
            .padding()
            .navigationTitle("Review")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
            .sheet(item: $telling) { TellMoreSheet(task: $0).environmentObject(model).presentationDetents([.medium]) }
            .sheet(item: $diff) { DiffSheet(review: $0) }
        }
    }

    private func decide(_ t: DeskTask, ship: Bool) {
        withAnimation(.easeIn(duration: 0.2)) { drag = CGSize(width: 600, height: 0) }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
            phone.act(t, "ship", model: model)
            drag = .zero
        }
    }

    private func stamp(_ text: String, _ c: Color, _ on: Bool) -> some View {
        Text(text).font(.title2.weight(.black)).foregroundStyle(c)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(c, lineWidth: 3))
            .rotationEffect(.degrees(text == "SHIP" ? -14 : 14))
            .padding(24).opacity(on ? 1 : 0)
    }

    private func circle(_ icon: String, _ c: Color, _ label: String, big: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: big ? 28 : 22, weight: .bold)).foregroundStyle(.white)
                .frame(width: big ? 72 : 58, height: big ? 72 : 58)
                .background(c.gradient, in: Circle())
                .shadow(color: c.opacity(0.4), radius: 8, y: 4)
        }
        .accessibilityLabel(label)
    }
}

/// One task's proof (or a race's two sides).
private struct ProofCard: View {
    @ObservedObject private var phone = TaskPhone.shared
    var tasks: [DeskTask]
    @Binding var diff: DeskReview?

    var body: some View {
        ScrollView {
            if tasks.count == 2 {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Race: \(tasks[0].title.replacingOccurrences(of: " (A)", with: ""))").font(.title3.weight(.bold))
                    HStack(alignment: .top, spacing: 10) {
                        ForEach(Array(tasks.enumerated()), id: \.element.id) { i, t in side(t, i == 0 ? "A" : "B") }
                    }
                }
                .padding(16)
            } else if let t = tasks.first {
                single(t)
            }
        }
        .frame(maxWidth: .infinity)
        .background(.background, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(.quaternary))
        .shadow(color: .black.opacity(0.12), radius: 14, y: 6)
    }

    private func single(_ t: DeskTask) -> some View {
        let p = phone.proofs.proof(t.id)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                GremletBadge(species: t.gremlet, rarity: t.rarity, size: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(t.title).font(.title3.weight(.bold))
                    Text("\(t.project)\(t.night == true ? " · overnight 🌙" : "")").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                StagePill(state: t.state)
            }
            if let s = t.summary { Text(s).font(.body) }
            HStack(spacing: 8) {
                if let l = t.line { Text(l).font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
                if let tests = t.tests, !(t.line ?? "").contains("tests") {
                    Label("Tests \(tests)", systemImage: tests == "passed" ? "checkmark.circle.fill" : "xmark.octagon.fill")
                        .font(.caption.weight(.semibold)).foregroundStyle(tests == "passed" ? .green : .red)
                }
            }
            if let risks = t.risks, !risks.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(risks, id: \.self) { r in
                        Label(r, systemImage: "exclamationmark.triangle.fill").font(.footnote.weight(.medium)).foregroundStyle(.orange)
                    }
                }
            }
            shots(p, height: 220)
            if let r = p?.review {
                Button { diff = r } label: {
                    Label("See the change (\(r.files.count) file\(r.files.count == 1 ? "" : "s"))", systemImage: "doc.text.magnifyingglass")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(18)
    }

    private func side(_ t: DeskTask, _ label: String) -> some View {
        let p = phone.proofs.proof(t.id)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                GremletBadge(species: t.gremlet, rarity: t.rarity, size: 32)
                Text(label).font(.title.weight(.black)).foregroundStyle(label == "A" ? .blue : .purple)
            }
            if let a = phone.image(p?.after) ?? phone.image(p?.before) {
                Image(uiImage: a).resizable().aspectRatio(contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 10))
            }
            if let s = t.summary { Text(s).font(.footnote).lineLimit(6) }
            if let l = t.line { Text(l).font(.caption2.monospacedDigit()).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    @ViewBuilder private func shots(_ p: DeskTaskProofs.Proof?, height: CGFloat) -> some View {
        let before = phone.image(p?.before), after = phone.image(p?.after)
        if before != nil || after != nil {
            HStack(spacing: 8) {
                if let b = before { labeled(b, "Before", height) }
                if let a = after { labeled(a, "After", height) }
            }
        }
    }

    private func labeled(_ img: UIImage, _ label: String, _ h: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Image(uiImage: img).resizable().aspectRatio(contentMode: .fit).frame(maxHeight: h)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            Text(label).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
        }
    }
}

extension DeskReview: @retroactive Identifiable {}

private struct DiffSheet: View {
    var review: DeskReview
    var body: some View {
        NavigationStack {
            List {
                ForEach(Array(review.perFile.enumerated()), id: \.offset) { _, f in
                    Section(f.path) {
                        ScrollView(.horizontal) {
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(Array(f.lines.prefix(400).enumerated()), id: \.offset) { _, l in
                                    Text(String(l)).font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(l.hasPrefix("+") ? .green : l.hasPrefix("-") ? .red : l.hasPrefix("@@") ? .blue : .primary)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(review.line)
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

/// Send it back with what to change (the keyboard's mic works here for talking).
private struct TellMoreSheet: View {
    @EnvironmentObject private var model: PhoneModel
    @Environment(\.dismiss) private var dismiss
    var task: DeskTask
    @State private var text = ""
    @FocusState private var focus: Bool

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Text("What should \(SpriteBook.name(of: task.gremlet ?? "")) change?").font(.headline)
                TextField("Make the button bigger, keep the old colours…", text: $text, axis: .vertical)
                    .lineLimit(3...8).textFieldStyle(.roundedBorder).focused($focus)
                Text("Tip: tap the mic on the keyboard to just say it.").font(.caption).foregroundStyle(.secondary)
                Spacer()
            }
            .padding()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Send Back") { TaskPhone.shared.act(task, "more", text: text, model: model); dismiss() }
                        .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear { focus = true }
        }
    }
}

// MARK: - Hand off from the phone

struct HandOffComposer: View {
    @EnvironmentObject private var model: PhoneModel
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var project = "auto"
    @State private var when = 0
    @State private var photo: PhotosPickerItem?
    @State private var image: UIImage?
    @State private var sending = false
    @FocusState private var focus: Bool

    private var projects: [DeskPin] {
        let all = (model.desk?.pins ?? []) + (model.desk?.projects ?? [])
        var seen = Set<String>()
        return all.filter { $0.kind == .project && seen.insert($0.id).inserted }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Fix the login error, make the header blue…", text: $text, axis: .vertical)
                        .lineLimit(3...8).focused($focus)
                } footer: { Text("Tap the mic on the keyboard to say it instead.") }
                Section("Project") {
                    Picker("Project", selection: $project) {
                        Text("Work it out (last used)").tag("auto")
                        ForEach(projects) { Text($0.title).tag($0.id) }
                    }
                }
                Section("When") {
                    Picker("When", selection: $when) {
                        Text("Now").tag(0); Text("Race").tag(1); Text("Tonight").tag(2); Text("When free").tag(3)
                    }
                    .pickerStyle(.segmented)
                }
                Section("Screenshot") {
                    PhotosPicker(selection: $photo, matching: .images) {
                        Label(image == nil ? "Add a screenshot of the bug" : "Change the screenshot", systemImage: "photo.badge.plus")
                    }
                    if let image { Image(uiImage: image).resizable().aspectRatio(contentMode: .fit).frame(maxHeight: 180) }
                }
            }
            .navigationTitle("Hand Off")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(sending ? "Sending…" : "Hand Off") { send() }
                        .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty || sending)
                }
            }
            .onChange(of: photo) { item in
                Task { if let d = try? await item?.loadTransferable(type: Data.self) { image = UIImage(data: d) } }
            }
            .onAppear { focus = true }
        }
    }

    private func send() {
        let prefix = ["", "race: ", "tonight: ", "when you're free: "][when]
        let body = prefix + text.trimmingCharacters(in: .whitespacesAndNewlines)
        if model.demo { model.message = "With your real Mac, a Gremlet would start on: \(text)"; dismiss(); return }
        sending = true
        Task {
            var imageRef: String?
            if let image, let p = WidgetStore.pairing, let jpeg = Self.jpeg(image) {
                let id = String(UInt64(Date().timeIntervalSince1970 * 1000), radix: 36)
                if let sealed = try? p.seal(SharedImage(id: id, jpeg: jpeg)), await CloudStore.put(sealed, to: p.cloudName(.image)) { imageRef = "image:" + id }
            }
            let ok = await PhoneSender.send(action: "handoff", ask: project == "auto" ? nil : project, text: body, when: imageRef)
            model.message = ok ? "Handed off. A Gremlet's on it; you'll get a note when it's ready to review." : "Couldn't reach your Mac."
            sending = false
            dismiss()
        }
    }

    static func jpeg(_ img: UIImage) -> Data? {
        var size = img.size
        let maxSide: CGFloat = 1600
        if max(size.width, size.height) > maxSide { let s = maxSide / max(size.width, size.height); size = CGSize(width: size.width * s, height: size.height * s) }
        let r = UIGraphicsImageRenderer(size: size).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
        for q in [0.7, 0.5, 0.35] as [CGFloat] { if let d = r.jpegData(compressionQuality: q), d.count <= SharedImage.maxBytes { return d } }
        return nil
    }
}

// MARK: - The week's recap

private struct ShipRecapCard: View {
    var ships: DeskShips
    @State private var shareImage: Image?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            content
            if let shareImage {
                ShareLink(item: shareImage, preview: SharePreview("My Gremlets this week", image: shareImage)) {
                    Label("Share", systemImage: "square.and.arrow.up").font(.subheadline.weight(.semibold))
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LinearGradient(colors: [Color.indigo.opacity(0.22), Color.purple.opacity(0.16)], startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .task { render() }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("This week").font(.caption.weight(.bold)).foregroundStyle(.secondary).textCase(.uppercase)
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                stat("\(ships.recap.shipped)", "shipped")
                if ships.recap.races > 0 { stat("\(ships.recap.races)", "races") }
                if ships.recap.night > 0 { stat("\(ships.recap.night)", "overnight") }
                stat("\(max(ships.recap.longestStreak, ships.streak))", "day streak")
            }
            let gremlets = ships.gremlets.sorted { $0.value > $1.value }.prefix(5)
            HStack(spacing: 12) {
                ForEach(Array(gremlets), id: \.key) { id, n in
                    VStack(spacing: 2) {
                        GremletBadge(species: id, rarity: .of(ships: n), size: 36)
                        Text(OrbRarity.of(ships: n).name).font(.caption2.weight(.semibold))
                            .foregroundStyle(Color(red: OrbRarity.of(ships: n).rgb.0, green: OrbRarity.of(ships: n).rgb.1, blue: OrbRarity.of(ships: n).rgb.2))
                    }
                }
            }
        }
    }

    private func stat(_ n: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(n).font(.title.weight(.heavy)).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }

    @MainActor private func render() {
        let r = ImageRenderer(content: content.padding(20).frame(width: 360).background(Color(.systemBackground)))
        r.scale = 3
        if let ui = r.uiImage { shareImage = Image(uiImage: ui) }
    }
}
