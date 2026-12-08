import SwiftUI
import CoreLocation
import MapKit
import UserNotifications
import GremletsCore

/// Reminders for a time or a place ("when you get to a grocery store", "when you leave work"). Claude leaves them with
/// the gremlets_nudge tool (they come in the Mac's desk note); you can add your own here. Each one becomes a local
/// notification on this iPhone (UNLocationNotificationTrigger for places), so it works with the Mac asleep and your
/// location never leaves the phone.
@MainActor
final class NudgeKeeper: ObservableObject {
    static let shared = NudgeKeeper()

    /// A place you saved ("Home", "Work", "Gym").
    struct Place: Codable, Equatable, Identifiable {
        var name: String
        var lat: Double
        var lon: Double
        var id: String { name.lowercased() }
    }
    struct Spot: Codable, Equatable { var lat: Double; var lon: Double; var radius: Double }

    @Published private(set) var mac: [DeskNudge] = []
    @Published private(set) var local: [DeskNudge] = []
    @Published private(set) var places: [Place] = []
    /// Ones that have gone off (shown as "Reminded" until you tick them off).
    @Published private(set) var fired: Set<String> = []
    /// Why a place reminder can't be set (Location off, or the place wasn't found).
    @Published private(set) var problem: String?
    private var gone: Set<String> = []
    private var scheduled: [String: String] = [:]
    private var found: [String: [Spot]] = [:]
    private var foundAt: [String: Double] = [:]
    private var isDemo = false
    private let d = UserDefaults(suiteName: WidgetStore.group) ?? .standard
    private lazy var locator = Locator()

    /// iOS watches at most 20 regions for an app.
    static let maxRegions = 20

    private init() {
        func load<T: Decodable>(_ k: String, _ t: T.Type) -> T? { d.data(forKey: k).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }
        local = load("nudges.local", [DeskNudge].self) ?? []
        places = load("nudges.places", [Place].self) ?? []
        fired = load("nudges.fired", Set<String>.self) ?? []
        gone = load("nudges.gone", Set<String>.self) ?? []
        scheduled = load("nudges.scheduled", [String: String].self) ?? [:]
        found = load("nudges.found", [String: [Spot]].self) ?? [:]
        foundAt = load("nudges.foundAt", [String: Double].self) ?? [:]
    }

    private func save() {
        guard !isDemo else { return }
        func put<T: Encodable>(_ v: T, _ k: String) { d.set(try? JSONEncoder().encode(v), forKey: k) }
        put(local, "nudges.local"); put(places, "nudges.places"); put(fired, "nudges.fired"); put(gone, "nudges.gone")
        put(scheduled, "nudges.scheduled"); put(found, "nudges.found"); put(foundAt, "nudges.foundAt")
    }

    /// Everything waiting: Claude's (minus the ones ticked off here) and yours, soonest first.
    var all: [DeskNudge] {
        (mac.filter { !gone.contains($0.id) } + local).sorted { a, b in
            switch (a.at, b.at) {
            case let (x?, y?): return x < y
            case (_?, nil): return true
            case (nil, _?): return false
            default: return a.created > b.created
            }
        }
    }

    // MARK: Changes

    func take(mac nudges: [DeskNudge]) async {
        guard !isDemo else { return }
        mac = nudges
        gone = gone.intersection(Set(nudges.map(\.id)))
        save()
        await sync()
    }

    func demo(_ nudges: [DeskNudge]) {
        isDemo = true
        mac = nudges; local = []; fired = ["demo-n-mom"]; problem = nil
        places = [Place(name: "Home", lat: 0, lon: 0), Place(name: "Work", lat: 0, lon: 0)]
    }

    func endDemo() {
        isDemo = false
        mac = []; problem = nil
        let fresh = NudgeKeeper.loadAgain()
        local = fresh.local; places = fresh.places; fired = fresh.fired
    }

    private static func loadAgain() -> (local: [DeskNudge], places: [Place], fired: Set<String>) {
        let d = UserDefaults(suiteName: WidgetStore.group) ?? .standard
        func load<T: Decodable>(_ k: String, _ t: T.Type) -> T? { d.data(forKey: k).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }
        return (load("nudges.local", [DeskNudge].self) ?? [], load("nudges.places", [Place].self) ?? [], load("nudges.fired", Set<String>.self) ?? [])
    }

    func add(_ n: DeskNudge) async {
        local.insert(n, at: 0)
        if local.count > DeskNudge.keep { local.removeLast(local.count - DeskNudge.keep) }
        save()
        await sync()
    }

    /// Ticked off (here or from the notification's Done button). Claude's go from the Mac too.
    func done(_ id: String) async {
        let ids = (0..<4).map { "nudge-\(id)-\($0)" }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ids)
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ids)
        scheduled[id] = nil; fired.remove(id)
        if local.contains(where: { $0.id == id }) {
            local.removeAll { $0.id == id }
        } else if !isDemo {
            gone.insert(id)
            save()
            await PhoneSender.send(action: "unnudge", ask: id)
        } else {
            mac.removeAll { $0.id == id }
        }
        save()
    }

    // MARK: Places

    /// Saves where you are now under `name`. False if Location is off or it couldn't tell.
    func saveHere(as name: String) async -> Bool {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, let here = await locator.here() else { return false }
        places.removeAll { $0.id == n.lowercased() }
        places.append(Place(name: String(n.prefix(40)), lat: here.coordinate.latitude, lon: here.coordinate.longitude))
        // Reminders for this place are set again with its new spot.
        scheduled = scheduled.filter { id, _ in !all.contains { $0.id == id && Self.key($0.place ?? "") == Self.key(n) } }
        save()
        await sync()
        return true
    }

    func forget(_ p: Place) {
        places.removeAll { $0.id == p.id }
        save()
    }

    /// "my home", "the gym" → "home", "gym".
    static func key(_ s: String) -> String {
        var t = s.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        for p in ["my ", "the ", "a ", "an ", "any "] where t.hasPrefix(p) { t = String(t.dropFirst(p.count)) }
        return t
    }

    /// Where `place` is: a saved place, else the nearest matches on the map (up to three; one for an address).
    private func spots(for place: String) async -> [Spot] {
        let k = Self.key(place)
        if let p = places.first(where: { Self.key($0.name) == k }) { return [Spot(lat: p.lat, lon: p.lon, radius: 150)] }
        if let f = found[k], Date().timeIntervalSince1970 - (foundAt[k] ?? 0) < 86400 { return f }
        let here = await locator.here()
        let req = MKLocalSearch.Request()
        req.naturalLanguageQuery = place
        if let here { req.region = MKCoordinateRegion(center: here.coordinate, latitudinalMeters: 20000, longitudinalMeters: 20000) }
        guard let items = try? await MKLocalSearch(request: req).start().mapItems, !items.isEmpty else { return [] }
        let address = place.contains(where: \.isNumber)
        let sorted = items.compactMap { i -> (CLLocationCoordinate2D, Double)? in
            let c = i.location.coordinate
            let dist = here.map { CLLocation(latitude: c.latitude, longitude: c.longitude).distance(from: $0) } ?? 0
            return dist < 30000 ? (c, dist) : nil
        }.sorted { $0.1 < $1.1 }
        let out = sorted.prefix(address ? 1 : 3).map { Spot(lat: $0.0.latitude, lon: $0.0.longitude, radius: 120) }
        found[k] = Array(out); foundAt[k] = Date().timeIntervalSince1970
        return Array(out)
    }

    // MARK: Setting the reminders

    private static func signature(_ n: DeskNudge) -> String {
        [n.text, n.detail ?? "", n.trigger.rawValue, n.at.map { String(Int($0)) } ?? "", n.place ?? ""].joined(separator: "|")
    }

    /// Makes the phone's pending reminders match the list: new ones are set, changed ones set again, ones that went
    /// away removed. A reminder that was set and is no longer pending has gone off.
    func sync() async {
        guard !isDemo else { return }
        let center = UNUserNotificationCenter.current()
        let pendingReqs = await center.pendingNotificationRequests()
        let pending = Set(pendingReqs.compactMap { Self.nudgeID($0.identifier) })
        var regions = pendingReqs.filter { $0.trigger is UNLocationNotificationTrigger }.count
        let now = Date().timeIntervalSince1970
        let list = all
        problem = nil
        for n in list {
            let sig = Self.signature(n)
            if scheduled[n.id] == sig {
                if !pending.contains(n.id) && !fired.contains(n.id) { fired.insert(n.id) }
                continue
            }
            center.removePendingNotificationRequests(withIdentifiers: (0..<4).map { "nudge-\(n.id)-\($0)" })
            fired.remove(n.id)
            var triggers: [UNNotificationTrigger] = []
            switch n.trigger {
            case .time:
                guard let at = n.at else { continue }
                if at > now + 1 {
                    let c = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: Date(timeIntervalSince1970: at))
                    triggers = [UNCalendarNotificationTrigger(dateMatching: c, repeats: false)]
                } else if at > now - 3600 {
                    triggers = [UNTimeIntervalNotificationTrigger(timeInterval: 2, repeats: false)]   // just missed: now
                } else {
                    scheduled[n.id] = sig; fired.insert(n.id); continue
                }
            case .arrive, .leave:
                guard await locator.authorize() else {
                    problem = "Turn on Location for Gremlets (Settings → Gremlets → Location: While Using) to get reminders at places."
                    continue
                }
                let s = await spots(for: n.place ?? "")
                if s.isEmpty { problem = "Couldn't find \"\(n.place ?? "")\" on the map. Save it as a place: go there and tap Save Where I Am."; continue }
                for (k, spot) in s.enumerated() where regions < Self.maxRegions {
                    let r = CLCircularRegion(center: CLLocationCoordinate2D(latitude: spot.lat, longitude: spot.lon), radius: spot.radius,
                                             identifier: "nudge-\(n.id)-\(k)")
                    r.notifyOnEntry = n.trigger == .arrive
                    r.notifyOnExit = n.trigger == .leave
                    triggers.append(UNLocationNotificationTrigger(region: r, repeats: false))
                    regions += 1
                }
                if triggers.isEmpty { problem = "Too many place reminders: iOS watches 20 places at most. Tick some off."; continue }
            }
            let content = UNMutableNotificationContent()
            content.title = n.text
            if n.trigger != .time { content.subtitle = n.line(now: now) }
            content.body = n.detail ?? "Tap Done when it's done."
            content.sound = .default
            content.categoryIdentifier = "NUDGE"
            content.threadIdentifier = "nudges"
            content.userInfo = ["nudge": n.id]
            var ok = false
            for (k, t) in triggers.enumerated() {
                if (try? await center.add(UNNotificationRequest(identifier: "nudge-\(n.id)-\(k)", content: content, trigger: t))) != nil { ok = true }
            }
            if ok { scheduled[n.id] = sig }
        }
        // Gone from the list: their reminders go too.
        let ids = Set(list.map(\.id))
        for id in scheduled.keys where !ids.contains(id) {
            center.removePendingNotificationRequests(withIdentifiers: (0..<4).map { "nudge-\(id)-\($0)" })
            scheduled[id] = nil
        }
        fired = fired.intersection(ids)
        save()
    }

    /// "nudge-n-abc-1" → "n-abc".
    private static func nudgeID(_ identifier: String) -> String? {
        guard identifier.hasPrefix("nudge-"), let dash = identifier.lastIndex(of: "-") else { return nil }
        return String(identifier[identifier.index(identifier.startIndex, offsetBy: 6)..<dash])
    }
}

/// Location, asked for only when you set a reminder for a place.
@MainActor
final class Locator: NSObject, CLLocationManagerDelegate {
    private let m = CLLocationManager()
    private var authWaiters: [CheckedContinuation<CLAuthorizationStatus, Never>] = []
    private var fixWaiters: [CheckedContinuation<CLLocation?, Never>] = []

    override init() {
        super.init()
        m.delegate = self
        m.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    func authorize() async -> Bool {
        var s = m.authorizationStatus
        if s == .notDetermined {
            s = await withCheckedContinuation { c in
                authWaiters.append(c)
                m.requestWhenInUseAuthorization()
            }
        }
        return s == .authorizedWhenInUse || s == .authorizedAlways
    }

    func here() async -> CLLocation? {
        guard await authorize() else { return nil }
        if let l = m.location, -l.timestamp.timeIntervalSinceNow < 120 { return l }
        return await withCheckedContinuation { c in
            fixWaiters.append(c)
            m.requestLocation()
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let s = manager.authorizationStatus
        guard s != .notDetermined else { return }
        Task { @MainActor in
            let w = self.authWaiters; self.authWaiters = []
            w.forEach { $0.resume(returning: s) }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let l = locations.last
        Task { @MainActor in self.finish(l) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.finish(nil) }
    }

    private func finish(_ l: CLLocation?) {
        let w = fixWaiters; fixWaiters = []
        w.forEach { $0.resume(returning: l) }
    }
}

// MARK: - On Home

struct NudgesSection: View {
    @ObservedObject private var keeper = NudgeKeeper.shared
    @State private var adding = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Reminders").font(.headline)
                Spacer()
                Button { adding = true } label: { Image(systemName: "plus.circle.fill").font(.title3) }
                    .accessibilityLabel("Add a reminder")
            }
            if let p = keeper.problem {
                Label(p, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
            }
            if keeper.all.isEmpty {
                Text("For a time or a place: \"when I get to the store\", \"when I leave work\". Claude sets them too: just ask it to remind you.")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                ForEach(keeper.all) { NudgeRow(item: $0, fired: keeper.fired.contains($0.id)) }
            }
        }
        .sheet(isPresented: $adding) { NudgeSheet() }
    }
}

private struct NudgeRow: View {
    var item: DeskNudge
    var fired: Bool
    @State private var open = false

    private var icon: String {
        switch item.trigger { case .time: "clock"; case .arrive: "mappin.and.ellipse"; case .leave: "figure.walk.departure" }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.title3).foregroundStyle(.tint).frame(width: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.text).font(.subheadline.weight(.semibold))
                HStack(spacing: 6) {
                    Text(item.line(now: Date().timeIntervalSince1970))
                    if fired { Text("· Reminded").foregroundStyle(.green) }
                }
                .font(.caption).foregroundStyle(.secondary)
                if let d = item.detail {
                    Text(d).font(.caption).foregroundStyle(.secondary).lineLimit(open ? nil : 2)
                        .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
            Button {
                Task { await NudgeKeeper.shared.done(item.id) }
            } label: { Image(systemName: "checkmark.circle").font(.title3) }
                .buttonStyle(.borderless)
                .accessibilityLabel("Done")
        }
        .padding(12)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { withAnimation { open.toggle() } }
        .contextMenu {
            Button { Task { await NudgeKeeper.shared.done(item.id) } } label: { Label("Done", systemImage: "checkmark") }
        }
    }
}

/// A reminder of your own: what, and when or where.
struct NudgeSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var keeper = NudgeKeeper.shared
    @State private var text = ""
    @State private var detail = ""
    @State private var kind: DeskNudge.Trigger = .time
    @State private var date = Date().addingTimeInterval(3600)
    @State private var place = ""
    @State private var naming = false
    @State private var newPlace = ""
    @State private var note: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Remind me to…", text: $text)
                    TextField("Details: a list, a number to call", text: $detail, axis: .vertical).lineLimit(2...8)
                }
                Section {
                    Picker("When", selection: $kind) {
                        Text("At a time").tag(DeskNudge.Trigger.time)
                        Text("Arriving").tag(DeskNudge.Trigger.arrive)
                        Text("Leaving").tag(DeskNudge.Trigger.leave)
                    }
                    .pickerStyle(.segmented)
                    if kind == .time {
                        DatePicker("At", selection: $date, in: Date()...)
                    } else {
                        TextField("Home, work, a grocery store, an address", text: $place)
                        if !keeper.places.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack {
                                    ForEach(keeper.places) { p in
                                        Button(p.name) { place = p.name }.buttonStyle(.bordered).controlSize(.small)
                                    }
                                }
                            }
                        }
                    }
                } footer: {
                    if kind != .time {
                        Text("A kind of place, like \"a pharmacy\", counts the three nearest ones. Your location stays on this iPhone.")
                    }
                }
                Section {
                    Button { naming = true } label: { Label("Save Where I Am Now…", systemImage: "location") }
                    ForEach(keeper.places) { p in
                        Text(p.name).swipeActions { Button("Forget", role: .destructive) { keeper.forget(p) } }
                    }
                } header: { Text("Your places") } footer: {
                    if let note { Text(note) }
                }
            }
            .navigationTitle("New Reminder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty || (kind != .time && place.trimmingCharacters(in: .whitespaces).isEmpty))
                }
            }
            .alert("Name this place", isPresented: $naming) {
                TextField("Home, Work, Gym", text: $newPlace)
                Button("Save") {
                    let name = newPlace
                    newPlace = ""
                    Task {
                        let ok = await keeper.saveHere(as: name)
                        note = ok ? "Saved \(name)." : "Couldn't tell where you are. Is Location on for Gremlets?"
                        if ok && kind != .time { place = name }
                    }
                }
                Button("Cancel", role: .cancel) { newPlace = "" }
            }
        }
    }

    private func save() {
        let now = Date().timeIntervalSince1970
        let n = DeskNudge(id: "p-" + String(UInt64(now * 1000), radix: 36), text: text, detail: detail.isEmpty ? nil : detail, trigger: kind,
                          at: kind == .time ? date.timeIntervalSince1970 : nil, place: kind == .time ? nil : place, created: now)
        Task { await keeper.add(n) }
        dismiss()
    }
}
