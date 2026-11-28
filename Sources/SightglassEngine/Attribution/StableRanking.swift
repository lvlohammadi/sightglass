/// Keeps a list from reshuffling on every sample. A new ranking is adopted
/// only after it has been seen `patience` times in a row; rows that appear or
/// disappear are handled at once.
public struct StableRanking<Key: Hashable & Sendable>: Sendable {
    public let patience: Int
    private var displayed: [Key] = []
    private var pending: [Key] = []
    private var streak = 0

    public init(patience: Int = 3) {
        self.patience = max(1, patience)
    }

    public mutating func order(_ ranked: [Key]) -> [Key] {
        let rankedSet = Set(ranked)
        var candidate = displayed.filter { rankedSet.contains($0) }
        let known = Set(candidate)
        for (rank, key) in ranked.enumerated() where !known.contains(key) {
            candidate.insert(key, at: min(rank, candidate.count))
        }

        if candidate == ranked {
            pending = []; streak = 0
            displayed = ranked
            return displayed
        }
        if pending == ranked { streak += 1 } else { pending = ranked; streak = 1 }
        if streak >= patience {
            pending = []; streak = 0
            displayed = ranked
        } else {
            displayed = candidate
        }
        return displayed
    }
}
