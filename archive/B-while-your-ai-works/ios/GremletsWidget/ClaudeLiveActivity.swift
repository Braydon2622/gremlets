import ActivityKit
import WidgetKit
import SwiftUI
import GremletsCore

/// Claude at work, on the Lock Screen and in the Dynamic Island. The Mac starts it when Claude starts working, updates
/// it on every change (its alert buzzes when Claude needs you), and ends it when everything's done (PushLink.swift).
struct ClaudeLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ClaudeActivityAttributes.self) { context in
            LockScreenClaude(live: context.state)
                .activityBackgroundTint(Color(red: 0.10, green: 0.14, blue: 0.12).opacity(0.82))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let live = context.state
            let top = live.top
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    GremletSprite(species: live.lead, doing: live.doing).frame(width: 46, height: 46)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if let top, top.state != .done {
                        SinceTimer(since: top.since).font(.title3.weight(.semibold)).frame(maxWidth: 76, alignment: .trailing)
                            .foregroundStyle(live.tint)
                    }
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(spacing: 0) {
                        Text(live.title).font(.headline).foregroundStyle(live.tint)
                        if let top { Text(top.project).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 6) {
                        ForEach(live.sessions.filter { $0.id != top?.id }.prefix(2), id: \.id) { s in
                            LiveRow(item: s, compact: true)
                        }
                        if let top, top.ask != nil {
                            if let a = top.ask { Text(a.title).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                            AskButtons(item: top)
                        } else if let top, top.state != .done {
                            ShowButton(id: top.id, label: true)
                        } else if live.doneToday > 0 {
                            Text("\(live.doneToday) done today").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            } compactLeading: {
                GremletSprite(species: live.lead, doing: live.doing).frame(width: 24, height: 24)
            } compactTrailing: {
                if live.headline == .waiting {
                    Image(systemName: "bell.fill").foregroundStyle(live.tint)
                } else if let top, top.state == .thinking {
                    SinceTimer(since: top.since).font(.caption2.weight(.semibold)).frame(maxWidth: 44)
                        .foregroundStyle(live.tint)
                } else {
                    Image(systemName: "checkmark").foregroundStyle(live.tint)
                }
            } minimal: {
                Image(systemName: live.headline == .waiting ? "bell.fill" : (live.active ? "ellipsis" : "checkmark"))
                    .foregroundStyle(live.tint)
            }
            .widgetURL(URL(string: "gremlets://open"))
            .keylineTint(live.tint)
        }
    }
}

extension LiveClaude {
    var title: String {
        if sessions.allSatisfy(\.isJob), !sessions.isEmpty {
            switch headline {
            case .waiting: return "A job failed"
            case .thinking: return "Job running"
            case .done, nil: return "Job finished"
            }
        }
        switch headline {
        case .waiting: return "Claude needs you"
        case .thinking: return "Claude is working"
        case .done, nil: return "Claude is done"
        }
    }
    var tint: Color {
        switch headline {
        case .waiting: return Color(red: 0.98, green: 0.62, blue: 0.30)
        case .thinking: return Color(red: 0.62, green: 0.72, blue: 0.98)
        case .done, nil: return Color(red: 0.52, green: 0.85, blue: 0.56)
        }
    }
    /// What the Gremlet on duty is doing (its pose).
    var doing: WidgetSnapshot.Doing {
        switch headline { case .thinking: .working; case .waiting: .playing; case .done, nil: .wandering }
    }
}

struct LiveRow: View {
    var item: LiveClaude.Item
    var compact = false
    var body: some View {
        HStack(spacing: 8) {
            if item.isJob {
                Image(systemName: item.state == .thinking ? "hammer.fill" : (item.state == .done ? "checkmark" : "xmark"))
                    .font(.system(size: 9, weight: .bold)).foregroundStyle(ClaudeBadge(state: item.state).fill(item.state)).frame(width: 10)
            } else {
                Circle().fill(ClaudeBadge(state: item.state).fill(item.state)).frame(width: 8, height: 8)
            }
            Text(item.project).font(compact ? .caption : .subheadline.weight(.semibold)).lineLimit(1)
            Text(item.isJob ? (item.state == .thinking ? "running" : (item.state == .done ? "finished" : "failed")) : item.state.word)
                .font(.caption).foregroundStyle(.secondary)
            Spacer(minLength: 4)
            if item.state != .done {
                SinceTimer(since: item.since).font(.caption.weight(.semibold)).frame(maxWidth: 56, alignment: .trailing)
            }
        }
    }
}

struct LockScreenClaude: View {
    var live: LiveClaude
    var body: some View {
        let top = live.top
        HStack(alignment: .center, spacing: 12) {
            GremletSprite(species: live.lead, doing: live.doing).frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(live.title).font(.headline).foregroundStyle(live.tint)
                    Spacer(minLength: 4)
                    if let top, top.state != .done {
                        SinceTimer(since: top.since).font(.headline).frame(maxWidth: 80, alignment: .trailing)
                    }
                }
                if let top { Text(top.project).font(.subheadline.weight(.semibold)).lineLimit(1) }
                if let top, let a = top.ask {
                    Text(a.title).font(.caption).foregroundStyle(.white.opacity(0.85)).lineLimit(2)
                    AskButtons(item: top).padding(.top, 2)
                }
                ForEach(live.sessions.filter { $0.id != top?.id }.prefix(top?.ask == nil ? 2 : 1), id: \.id) { s in
                    LiveRow(item: s, compact: true).foregroundStyle(.white.opacity(0.85))
                }
                if top?.ask == nil { HStack {
                    if live.doneToday > 0 {
                        Text("\(live.doneToday) done today").font(.caption).foregroundStyle(.white.opacity(0.7))
                    }
                    Spacer(minLength: 0)
                    if let top, top.state != .done { ShowButton(id: top.id, label: true) }
                } }
            }
        }
        .foregroundStyle(.white)
        .padding(14)
        .background {
            ZStack {
                Diorama(date: .now, mood: live.headline, ground: 0.2, cottageAt: 0.9, pixel: 3)
                LinearGradient(colors: [.black.opacity(0.62), .black.opacity(0.35), .black.opacity(0.1)],
                               startPoint: .leading, endPoint: .trailing)
            }
        }
    }
}

