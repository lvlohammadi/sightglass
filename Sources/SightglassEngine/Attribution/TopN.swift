public enum TopN {
    /// The first `count` owners as given, and the rest summed into one "Other" row.
    public static func top(_ owners: [OwnerUsage], count: Int) -> (top: [OwnerUsage], other: OwnerUsage?) {
        guard owners.count > count, count >= 0 else { return (owners, nil) }
        let rest = owners[count...]
        var other = OwnerUsage.empty(owner: Owner(id: OwnerID(kind: .other, key: "other"), name: "Other"))
        other.cpu = sum(rest.map(\.cpu))
        other.energyWatts = sum(rest.map(\.energyWatts))
        other.diskReadBytesPerSecond = sum(rest.map(\.diskReadBytesPerSecond))
        other.diskWriteBytesPerSecond = sum(rest.map(\.diskWriteBytesPerSecond))
        other.wakeupsPerSecond = sum(rest.map(\.wakeupsPerSecond))
        other.networkBytesPerSecond = sum(rest.map(\.networkBytesPerSecond))
        for r in rest {
            other.memoryBytes += r.memoryBytes
            other.processCount += r.processCount
            other.threadCount += r.threadCount
            other.cpuTimeSeconds += r.cpuTimeSeconds
        }
        other.topProcessName = "\(rest.count) owners"
        return (Array(owners[..<count]), other)
    }

    /// Sum of the available readings. Unavailable when none is available, and estimated when
    /// any part is estimated or missing: a sum with a missing part is not a measurement.
    static func sum(_ readings: [Reading<Double>]) -> Reading<Double> {
        var total = 0.0, any = false, estimated = false, reason = "No data"
        for r in readings {
            switch r {
            case .measured(let v): total += v; any = true
            case .estimated(let v): total += v; any = true; estimated = true
            case .unavailable(let why): reason = why; estimated = true
            }
        }
        if !any { return .unavailable(reason) }
        return estimated ? .estimated(total) : .measured(total)
    }
}
