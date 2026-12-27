import Foundation
import GremletsCore

/// Made-up AI stats from a sample MacBook and PC: the demo's Stats tab, the widget gallery and screenshots.
/// Shaped like a real heavy week of Claude Code with some Codex, chats (ChatGPT, Claude, Gemini, Grok) and a local model.
enum AISample {
    static func notes(now: Date = .now) -> [AIStatsNote] {
        let cal = Calendar.current
        let today = AIUsageBook.dayKey(now)
        let hourNow = cal.component(.hour, from: now)

        func day(prompts: Int, input: Int, output: Int, cached: Int, working: Double, active: Double, words: Int, back: Int,
                 models: [String: Int], busyHours: [Int] = []) -> AIDay {
            var d = AIDay()
            d.prompts = prompts; d.wordsWritten = words; d.wordsBack = back; d.replies = prompts * 3
            d.inputTokens = input; d.outputTokens = output; d.cachedTokens = cached
            d.sessions = max(1, prompts / 9); d.workingSeconds = working; d.activeSeconds = active; d.models = models
            for h in busyHours where h <= hourNow { d.hours[h] = active / Double(max(1, busyHours.count)) }
            return d
        }

        let mac = ComputerStat(id: "demo-mac", name: "MacBook Pro", model: "Mac16,1", thermal: 1, batteryC: 34.5, cpu: 0.46,
                               memory: 0.71, batteryPercent: 82, charging: true, uptimeHours: 52.4,
                               aiTokensToday: 2_412_000, aiWorkingMinutesToday: 167, at: now.addingTimeInterval(-90))
        let macNote = AIStatsNote(
            computer: mac,
            tools: [
                .init(source: .claudeCode,
                      today: day(prompts: 48, input: 1_820_000, output: 412_000, cached: 18_400_000, working: 8_520, active: 13_200,
                                 words: 2_140, back: 9_870, models: ["claude-opus-5-5": 2_050_000, "claude-sonnet-5": 182_000],
                                 busyHours: [8, 9, 10, 11, 13, 14, 15, 16, 20, 21]),
                      lifetime: day(prompts: 1_604, input: 41_200_000, output: 9_850_000, cached: 512_000_000, working: 212_400,
                                    active: 341_000, words: 71_300, back: 402_000,
                                    models: ["claude-opus-5-5": 38_400_000, "claude-sonnet-5": 12_650_000])),
                .init(source: .codex,
                      today: day(prompts: 9, input: 151_000, output: 29_000, cached: 640_000, working: 1_500, active: 2_400,
                                 words: 410, back: 1_350, models: ["gpt-5.5-codex": 180_000], busyHours: [14, 15]),
                      lifetime: day(prompts: 212, input: 4_100_000, output: 880_000, cached: 21_000_000, working: 30_600,
                                    active: 48_000, words: 9_200, back: 38_400, models: ["gpt-5.5-codex": 4_980_000])),
                .init(source: .ollama,
                      today: day(prompts: 0, input: 0, output: 0, cached: 0, working: 960, active: 960, words: 0, back: 0, models: [:],
                                 busyHours: [21]),
                      lifetime: day(prompts: 0, input: 0, output: 0, cached: 0, working: 41_000, active: 41_000, words: 0, back: 0, models: [:])),
            ],
            weekTokens: [1_310_000, 2_050_000, 640_000, 1_920_000, 2_880_000, 1_470_000, 2_412_000],
            weekWorkingMinutes: [96, 154, 41, 131, 188, 102, 167],
            streak: 23, activeDays: 141, firstDay: AIUsageBook.dayKey(cal.date(byAdding: .day, value: -190, to: now)!), day: today)

        let pc = ComputerStat(id: "demo-pc", name: "Studio PC", model: "Windows 11", thermal: 0, batteryC: nil, cpu: 0.18,
                              memory: 0.44, batteryPercent: nil, charging: nil, uptimeHours: 8.1,
                              aiTokensToday: 386_000, aiWorkingMinutesToday: 34, at: now.addingTimeInterval(-11 * 60))
        let pcNote = AIStatsNote(
            computer: pc,
            tools: [
                .init(source: .claudeCode,
                      today: day(prompts: 14, input: 301_000, output: 85_000, cached: 2_900_000, working: 2_040, active: 3_300,
                                 words: 690, back: 2_410, models: ["claude-opus-5-5": 386_000], busyHours: [10, 11]),
                      lifetime: day(prompts: 388, input: 7_300_000, output: 1_900_000, cached: 88_000_000, working: 44_100,
                                    active: 70_200, words: 15_900, back: 81_000, models: ["claude-opus-5-5": 9_200_000])),
                .init(source: .chatgpt,
                      today: day(prompts: 6, input: 8_200, output: 11_900, cached: 0, working: 380, active: 1_500, words: 540, back: 4_300,
                                 models: ["gpt-5.5": 20_100], busyHours: [12]),
                      lifetime: day(prompts: 2_930, input: 3_100_000, output: 4_420_000, cached: 0, working: 98_000, active: 410_000,
                                    words: 162_000, back: 1_310_000, models: ["gpt-5.5": 5_200_000, "gpt-4o": 2_320_000])),
                .init(source: .gemini,
                      today: day(prompts: 4, input: 5_100, output: 9_800, cached: 0, working: 240, active: 900, words: 310, back: 3_100,
                                 models: [:], busyHours: [9]),
                      lifetime: day(prompts: 610, input: 720_000, output: 1_140_000, cached: 0, working: 22_000, active: 81_000,
                                    words: 31_000, back: 290_000, models: [:])),
                .init(source: .grok,
                      today: AIDay(),
                      lifetime: day(prompts: 190, input: 210_000, output: 380_000, cached: 0, working: 7_400, active: 26_000,
                                    words: 9_400, back: 96_000, models: ["grok-4": 590_000])),
                .init(source: .claudeChat,
                      today: AIDay(),
                      lifetime: day(prompts: 845, input: 1_250_000, output: 1_610_000, cached: 0, working: 31_000, active: 120_000,
                                    words: 48_000, back: 402_000, models: ["claude-opus-5-5": 2_860_000])),
            ],
            weekTokens: [210_000, 0, 520_000, 330_000, 0, 610_000, 406_100],
            weekWorkingMinutes: [21, 0, 48, 30, 0, 55, 34],
            streak: 2, activeDays: 77, firstDay: AIUsageBook.dayKey(cal.date(byAdding: .day, value: -400, to: now)!), day: today)
        return [macNote, pcNote]
    }

    static var summary: AISummary { AISummary.combine(notes()) }
}
