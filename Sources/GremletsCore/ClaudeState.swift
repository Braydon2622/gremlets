import Foundation

/// What a Claude Code session is doing, from its hooks (the Claude buddy, the stats and the Back Office use it).
/// (The rest of the old Terrarium note lives in archive/cut/.)
public enum TerrariumStatus {
    public enum State: String, Codable, Sendable, CaseIterable { case thinking, waiting, done }
}
