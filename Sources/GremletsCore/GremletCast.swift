import Foundation

/// Which Gremlet stands for which bot on the iPhone's Lock Screen: one each, never the same one twice, and a bot keeps
/// its own for as long as it's around.
public struct GremletCast: Sendable {
    private var roles: [String: String] = [:]
    public init() {}

    /// `prefer`: the Gremlet actually beside that bot on the Mac. `pool`: every Gremlet there is to choose from.
    public mutating func assign(_ bots: [String], prefer: [String: String] = [:], pool: [String]) -> [String: String] {
        var out: [String: String] = [:], taken = Set<String>()
        func give(_ bot: String, _ g: String?) {
            guard out[bot] == nil, let g, pool.contains(g), taken.insert(g).inserted else { return }
            out[bot] = g
        }
        let order = Set(bots).sorted()   // (the same bots always come out the same way)
        for b in order { give(b, prefer[b]) }
        for b in order { give(b, roles[b]) }
        for b in order { give(b, pool.first { !taken.contains($0) }) }
        // More bots than Gremlets: only then does one stand for two.
        for (i, b) in order.enumerated() where out[b] == nil && !pool.isEmpty { out[b] = pool[i % pool.count] }
        roles = out
        return out
    }
}
