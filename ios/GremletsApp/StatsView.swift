import SwiftUI
import Charts
import GremletsCore

/// "Strava for AI": what every AI you use did, today, this week and all time, on every paired computer, with a
/// Gremlet fronting it, and a card to share.
struct StatsView: View {
    @EnvironmentObject private var model: PhoneModel
    @State private var period: AIPeriod = .today

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    let s = model.ai
                    if model.demo == false && !model.hasComputer {
                        hello
                        SetupCard()
                    } else if s.isEmpty {
                        empty
                        if !s.computers.isEmpty { computers(s) }
                    } else {
                        hero(s)
                        numbers(s)
                        tools(s)
                        week(s)
                        if !s.topModels.isEmpty { models(s) }
                        computers(s)
                        Text("Counted on your computers from the AI tools' own logs and exports. Only the numbers travel, sealed: never what you wrote.")
                            .font(.footnote).foregroundStyle(.tertiary)
                    }
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Stats")
            .toolbar {
                if model.demo {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("End Demo") { model.endDemo() }.font(.subheadline.weight(.semibold))
                    }
                }
            }
            .refreshable { await model.refresh() }
            #if DEBUG
            .task { writeCardsForChecking() }
            #endif
        }
    }

    #if DEBUG
    /// Simulator checks: `simctl launch … -GremletsWriteCards YES` saves the three share cards as PNGs in the app's
    /// Documents folder (exactly what the share sheet gets).
    @MainActor private func writeCardsForChecking() {
        guard UserDefaults.standard.bool(forKey: "GremletsWriteCards"), !model.ai.isEmpty,
              let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        for p in AIPeriod.allCases {
            let card = AIShareCard(summary: model.ai, period: p, species: model.state.leadSpecies, mood: GremletMood(state: model.state))
            if let png = card.uiImage()?.pngData() {
                try? png.write(to: docs.appendingPathComponent("share-\(p.rawValue.lowercased().replacingOccurrences(of: " ", with: "-")).png"))
            }
        }
    }
    #endif

    // MARK: The card and the share button

    private func hero(_ s: AISummary) -> some View {
        VStack(spacing: 12) {
            Picker("Period", selection: $period) {
                ForEach(AIPeriod.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            let card = AIShareCard(summary: s, period: period, species: model.state.leadSpecies, mood: GremletMood(state: model.state))
            card
                .scaleEffect(cardScale, anchor: .top)
                .frame(height: 450 * cardScale, alignment: .top)
                .frame(maxWidth: .infinity)
                .shadow(color: .black.opacity(0.22), radius: 12, y: 6)
            if let image = card.image() {
                ShareLink(item: image, preview: SharePreview("My AI stats · \(period.rawValue)", image: image)) {
                    Label("Share", systemImage: "square.and.arrow.up").font(.headline).frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(flexInk)
            }
        }
    }

    private var cardScale: CGFloat { min(1, (UIScreen.main.bounds.width - 32) / 360) }

    // MARK: Today vs lifetime

    private func numbers(_ s: AISummary) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            header("Today and all time", icon: "bolt.fill", tint: flexWarm)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    Text("").gridColumnAlignment(.leading)
                    Text("Today").font(.caption.weight(.heavy)).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
                    Text("Lifetime").font(.caption.weight(.heavy)).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
                }
                row("Tokens", flexNumber(s.today.tokens), flexNumber(s.lifetime.tokens))
                row("AI working", flexDuration(s.today.workingSeconds), flexDuration(s.lifetime.workingSeconds))
                row("You on it", flexDuration(s.today.activeSeconds), flexDuration(s.lifetime.activeSeconds))
                row("Prompts", "\(s.today.prompts)", flexNumber(s.lifetime.prompts))
                row("Words you wrote", flexNumber(s.today.wordsWritten), flexNumber(s.lifetime.wordsWritten))
                row("Words back", flexNumber(s.today.wordsBack), flexNumber(s.lifetime.wordsBack))
                row("From cache", flexNumber(s.today.cachedTokens), flexNumber(s.lifetime.cachedTokens))
            }
            HStack(spacing: 10) {
                pill("\(s.streak)", "day streak", icon: "flame.fill", tint: flexWarm)
                pill("\(s.activeDays)", "active days", icon: "calendar", tint: flexCool)
                if let f = s.firstDay { pill(since(f), "counting since", icon: "leaf.fill", tint: AISource.codex.tint) }
            }
        }
        .card()
    }

    private func row(_ label: String, _ today: String, _ life: String) -> some View {
        GridRow {
            Text(label).font(.subheadline)
            Text(today).font(.subheadline.weight(.heavy)).monospacedDigit()
            Text(life).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(.secondary)
        }
    }

    private func pill(_ value: String, _ label: String, icon: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Label(value, systemImage: icon).font(.system(.headline, design: .rounded).weight(.heavy)).foregroundStyle(tint).lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label).font(.caption2.weight(.semibold)).textCase(.uppercase).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func since(_ day: String) -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        guard let d = f.date(from: day) else { return day }
        return d.formatted(.dateTime.year())
    }

    // MARK: Per tool

    private func tools(_ s: AISummary) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            header("By tool", icon: "square.stack.3d.up.fill", tint: AISource.chatgpt.tint)
            ToolStrip(summary: s, period: .lifetime).foregroundStyle(.primary)
            ForEach(s.tools) { t in
                HStack(spacing: 12) {
                    Image(systemName: t.source.symbol).font(.body.weight(.semibold)).foregroundStyle(t.source.tint)
                        .frame(width: 34, height: 34).background(t.source.tint.opacity(0.15), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(t.source.name).font(.subheadline.weight(.semibold))
                        Text("\(flexNumber(t.lifetime.prompts)) prompts · \(flexDuration(t.lifetime.workingSeconds)) working")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(flexNumber(t.lifetime.tokens)).font(.system(.headline, design: .rounded).weight(.heavy)).monospacedDigit()
                        Text(t.today.tokens > 0 ? "+\(flexNumber(t.today.tokens)) today" : "lifetime tokens")
                            .font(.caption2.weight(.semibold)).foregroundStyle(t.today.tokens > 0 ? AnyShapeStyle(flexWarm) : AnyShapeStyle(.secondary))
                    }
                }
            }
        }
        .card()
    }

    // MARK: The week

    private struct DayBar: Identifiable { var id: Int; var day: Date; var tokens: Int; var minutes: Int }

    private func week(_ s: AISummary) -> some View {
        let bars: [DayBar] = (0..<7).map { i in
            DayBar(id: i, day: Calendar.current.date(byAdding: .day, value: i - 6, to: .now)!,
                   tokens: s.weekTokens[i], minutes: s.weekWorkingMinutes[i])
        }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                header("Last 7 days", icon: "chart.bar.fill", tint: flexCool)
                Spacer()
                Text("\(flexNumber(s.weekTokenTotal)) tokens · \(flexDuration(s.weekWorkingSeconds))")
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            Chart(bars) { b in
                BarMark(x: .value("Day", b.day, unit: .day), y: .value("Tokens", b.tokens))
                    .foregroundStyle(b.id == 6 ? flexWarm : flexCool)
                    .cornerRadius(4)
                    .annotation(position: .top, alignment: .center) {
                        if b.tokens > 0 { Text(flexNumber(b.tokens)).font(.system(size: 9, weight: .heavy)).foregroundStyle(.secondary) }
                    }
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .day)) { _ in AxisValueLabel(format: .dateTime.weekday(.narrow), centered: true) }
            }
            .chartYAxis(.hidden)
            .chartYScale(domain: 0...Double(max(1, s.weekTokens.max() ?? 1)) * 1.22)   // room for the labels on top
            .frame(height: 140)
            HStack(spacing: 0) {
                ForEach(bars) { b in
                    Text(b.minutes > 0 ? "\(b.minutes)m" : "–").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            Text("Minutes the AIs worked each day").font(.caption2).foregroundStyle(.tertiary)
        }
        .card()
    }

    // MARK: Models

    private func models(_ s: AISummary) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            header("Top models", icon: "cpu", tint: AISource.ollama.tint)
            let top = max(1, s.topModels.first?.tokens ?? 1)
            ForEach(Array(s.topModels.enumerated()), id: \.offset) { i, m in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("\(i + 1)").font(.caption.weight(.heavy)).foregroundStyle(.secondary).frame(width: 14)
                        Text(m.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Spacer()
                        Text(flexNumber(m.tokens)).font(.subheadline.weight(.heavy)).monospacedDigit()
                    }
                    GeometryReader { g in
                        Capsule().fill(AISource.ollama.tint.opacity(0.7))
                            .frame(width: max(6, g.size.width * CGFloat(m.tokens) / CGFloat(top)))
                    }
                    .frame(height: 5)
                    .padding(.leading, 22)
                }
            }
        }
        .card()
    }

    // MARK: Computers

    private func computers(_ s: AISummary) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                header("Computers", icon: "desktopcomputer", tint: AISource.codex.tint)
                Spacer()
                if s.computers.count > 1 {
                    Text("Shared work today: \(flexNumber(s.sharedTokensToday))").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
            }
            ForEach(s.computers, id: \.id) { c in ComputerRow(c: c) }
            if let p = model.pairing { AddComputerButton(code: p.code) }
        }
        .card()
    }

    // MARK: Nothing yet

    private var hello: some View {
        HStack(alignment: .bottom, spacing: 12) {
            GremletSprite(species: model.state.leadSpecies, doing: .wandering).frame(width: 64, height: 64)
            VStack(alignment: .leading, spacing: 4) {
                Text("Strava for your AI").font(.title2.weight(.heavy))
                Text("Tokens, time and streaks for every AI you use, on every computer.").font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private var empty: some View {
        let s0 = model.ai
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .bottom, spacing: 12) {
                GremletSprite(species: model.state.leadSpecies, doing: .wandering).frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Strava for your AI").font(.title2.weight(.heavy))
                    Text("Tokens, time and streaks for every AI you use, on every computer.").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Text(model.pairing == nil
                 ? "Pair with your Mac on the Claude tab. Gremlets on the Mac counts Claude Code, Codex, Gemini CLI and local models (Ollama, LM Studio) as you use them, and can import your ChatGPT, Claude.ai, Grok and Google Gemini history."
                 : (s0.computers.isEmpty
                    ? "Connected. Waiting for the first count from your computer: Gremlets has to be running there, and its first look through your AI logs takes up to half a minute."
                    : "Your computer is connected. No AI use counted yet: use Claude Code, Codex, Gemini CLI or a local model there and it shows up here, or import a ChatGPT, Claude.ai, Grok or Gemini history in Gremlets on the computer."))
                .font(.subheadline).foregroundStyle(.secondary)
            if model.pairing == nil {
                Button { model.startDemo() } label: {
                    Label("Try the Demo", systemImage: "play.circle.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(flexInk)
            }
        }
        .card()
    }

    private func header(_ title: String, icon: String, tint: Color) -> some View {
        Label(title, systemImage: icon).font(.headline).foregroundStyle(tint)
    }
}

/// One computer: how hot it's running, its load, and its AI work today.
struct ComputerRow: View {
    var c: ComputerStat
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: c.model.lowercased().contains("windows") ? "pc" : (c.batteryPercent != nil ? "laptopcomputer" : "desktopcomputer"))
                    .font(.title3).frame(width: 32)
                VStack(alignment: .leading, spacing: 1) {
                    Text(c.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text("Seen \(SceneState.ago(c.at.timeIntervalSince1970))").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                HStack(spacing: 4) {
                    Image(systemName: "thermometer.medium")
                    Text(c.heat + (c.batteryC.map { " · \(Int($0.rounded()))°" } ?? ""))
                }
                .font(.caption.weight(.heavy))
                .foregroundStyle(c.heatTint)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(c.heatTint.opacity(0.15), in: Capsule())
            }
            HStack(spacing: 0) {
                meter("CPU", c.cpu)
                meter("Memory", c.memory)
                if let b = c.batteryPercent { cell("\(b)%\(c.charging == true ? " ⚡︎" : "")", "battery") }
                cell(c.uptimeHours >= 48 ? "\(Int(c.uptimeHours / 24)) d" : "\(Int(c.uptimeHours)) h", "uptime")
            }
            HStack {
                Label("\(flexNumber(c.aiTokensToday)) tokens today", systemImage: "bolt.fill")
                Spacer()
                Text(flexDuration(Double(c.aiWorkingMinutesToday) * 60) + " working")
            }
            .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
        }
        .padding(12)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func meter(_ label: String, _ v: Double) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("\(Int((v * 100).rounded()))%").font(.system(.subheadline, design: .rounded).weight(.heavy)).monospacedDigit()
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    Capsule().fill(v > 0.85 ? Color.orange : flexCool).frame(width: g.size.width * min(1, max(0.03, v)))
                }
            }
            .frame(height: 4)
            Text(label).font(.caption2.weight(.semibold)).textCase(.uppercase).foregroundStyle(.secondary)
        }
        .padding(.trailing, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func cell(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value).font(.system(.subheadline, design: .rounded).weight(.heavy))
            Spacer(minLength: 4).frame(height: 4)
            Text(label).font(.caption2.weight(.semibold)).textCase(.uppercase).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private extension View {
    func card() -> some View {
        padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.primary.opacity(0.06)))
    }
}

/// Adds another computer to this iPhone's network: a Mac or a Windows PC. The pairing code is the key; copy it (or
/// send it to yourself), then paste it into Gremlets on the computer. It then posts its own AI stats, sealed, on the
/// same channel, and shows up under Computers and on the Claude tab.
struct AddComputerButton: View {
    var code: String
    @State private var copied = false
    @State private var help = false
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Menu {
                Button { UIPasteboard.general.string = code; copied = true; help = true } label: { Label("Copy Code", systemImage: "doc.on.doc") }
                ShareLink(item: "Gremlets code: \(code)") { Label("Send Code…", systemImage: "square.and.arrow.up") }
                Button { help.toggle() } label: { Label("How It Works", systemImage: "questionmark.circle") }
            } label: {
                Label("Add a Computer", systemImage: "plus.circle.fill").font(.subheadline.weight(.semibold))
            }
            if copied {
                Label("Code copied", systemImage: "checkmark.circle.fill").font(.caption.weight(.semibold)).foregroundStyle(.green)
            }
            if help {
                VStack(alignment: .leading, spacing: 6) {
                    step("desktopcomputer", "**Mac:** click the Gremlets icon in the menu bar → **Connect iPhone…**. Universal Clipboard puts the code on your Mac by itself.")
                    step("pc", "**Windows PC:** send the code to yourself, copy it on the PC, then right-click the Gremlets tray icon → **AI Stats and iPhone → Connect iPhone…**.")
                    step("lock.fill", "The code is your key. Only send it to yourself.")
                }
                .font(.caption).foregroundStyle(.secondary)
            } else if !copied {
                Text("A Mac or a Windows PC. Copy the code, then paste it into Gremlets on that computer.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.top, 4)
    }

    private func step(_ icon: String, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: icon).frame(width: 16)
            Text(text)
        }
    }
}
