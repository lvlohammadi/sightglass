import Foundation

public enum CPUCalculator {
    static let waiting = "Waiting for a second sample"

    public static func vitals(previous: [CoreTicks]?, current: [CoreTicks], kinds: [CoreKind], load: [Double]) -> CPUVitals {
        func kind(_ i: Int) -> CoreKind { i < kinds.count ? kinds[i] : .performance }

        guard let previous, previous.count == current.count else {
            let reason = previous == nil ? waiting : "The number of cores changed"
            var v = CPUVitals.unavailable(reason)
            v.cores = current.indices.map { CoreUsage(index: $0, kind: kind($0), usage: .unavailable(reason)) }
            v.loadAverage = load
            return v
        }

        var cores: [CoreUsage] = []
        var busyAll = 0.0, userAll = 0.0, systemAll = 0.0, ticksAll = 0.0
        var sums: [CoreKind: (busy: Double, count: Int)] = [:]
        // Cores left out of this sample: a total over the others is an estimate, not a measurement.
        var skipped: Set<CoreKind> = []

        for i in current.indices {
            let a = previous[i], b = current[i]
            guard b.user >= a.user, b.system >= a.system, b.idle >= a.idle, b.nice >= a.nice else {
                cores.append(CoreUsage(index: i, kind: kind(i), usage: .unavailable(String(localized: "The counter was reset during this interval", bundle: .sightglass))))
                skipped.insert(kind(i))
                continue
            }
            let user = Double(b.user - a.user) + Double(b.nice - a.nice)
            let system = Double(b.system - a.system)
            let idle = Double(b.idle - a.idle)
            let all = user + system + idle
            guard all > 0 else {
                cores.append(CoreUsage(index: i, kind: kind(i), usage: .unavailable(String(localized: "No time passed between samples", bundle: .sightglass))))
                skipped.insert(kind(i))
                continue
            }
            let usage = (user + system) / all
            cores.append(CoreUsage(index: i, kind: kind(i), usage: .measured(usage)))
            busyAll += user + system; userAll += user; systemAll += system; ticksAll += all
            let s = sums[kind(i)] ?? (0, 0)
            sums[kind(i)] = (s.busy + usage, s.count + 1)
        }

        func average(_ k: CoreKind) -> Reading<Double> {
            guard let s = sums[k], s.count > 0 else { return .unavailable(String(localized: "No readable cores in this cluster", bundle: .sightglass)) }
            let value = s.busy / Double(s.count)
            return skipped.contains(k) ? .estimated(value) : .measured(value)
        }

        let noTicks = "No time passed between samples"
        func share(_ part: Double) -> Reading<Double> {
            guard ticksAll > 0 else { return .unavailable(noTicks) }
            return skipped.isEmpty ? .measured(part / ticksAll) : .estimated(part / ticksAll)
        }
        return CPUVitals(
            total: share(busyAll),
            user: share(userAll),
            system: share(systemAll),
            cores: cores,
            performanceAverage: average(.performance),
            efficiencyAverage: average(.efficiency),
            loadAverage: load,
            performanceFrequencyHz: .unavailable(String(localized: "Not read yet", bundle: .sightglass)),
            efficiencyFrequencyHz: .unavailable(String(localized: "Not read yet", bundle: .sightglass)))
    }
}

public enum MemoryCalculator {
    /// Composition as Activity Monitor shows it:
    /// App Memory = internal − purgeable, Cached Files = external + purgeable,
    /// Memory Used = App + Wired + Compressed.
    public static func vitals(current c: MemoryCounters, previous: MemoryCounters?, elapsedSeconds: Double) -> MemoryVitals {
        var v = vitals(current: c, previousSwapUsed: previous?.swapUsedBytes ?? nil, elapsedSeconds: elapsedSeconds)
        v.compressedOriginalBytes = .measured(c.uncompressedPagesInCompressor * c.pageSize)
        func rate(_ a: UInt64?, _ b: UInt64) -> Reading<Double> {
            CounterRate.reading(previous: a, current: b, elapsedSeconds: elapsedSeconds)
        }
        v.pageinsPerSecond = rate(previous?.pageins, c.pageins)
        v.pageoutsPerSecond = rate(previous?.pageouts, c.pageouts)
        v.swapinsPerSecond = rate(previous?.swapins, c.swapins)
        v.swapoutsPerSecond = rate(previous?.swapouts, c.swapouts)
        return v
    }

    public static func vitals(current c: MemoryCounters, previousSwapUsed: UInt64?, elapsedSeconds: Double) -> MemoryVitals {
        let page = c.pageSize
        let app = (c.internalPages > c.purgeablePages ? c.internalPages - c.purgeablePages : 0) * page
        let wired = c.wiredPages * page
        let compressed = c.compressorPages * page
        let used = app + wired + compressed
        let cached = (c.externalPages + c.purgeablePages) * page
        let free = c.freePages * page
        let accounted = used + cached + free
        let other = c.totalBytes > accounted ? c.totalBytes - accounted : 0

        let pressure: Reading<MemoryPressure> = switch c.pressureLevel {
        case 1: .measured(.normal)
        case 2: .measured(.warning)
        case 4: .measured(.critical)
        case nil: .unavailable(String(localized: "macOS did not report a memory pressure level", bundle: .sightglass))
        default: .unavailable(String(localized: "Unknown memory pressure level", bundle: .sightglass))
        }

        let growth: Reading<Double>
        if let previousSwapUsed, let swapNow = c.swapUsedBytes {
            if elapsedSeconds.isFinite, elapsedSeconds > 0 {
                growth = .measured((Double(swapNow) - Double(previousSwapUsed)) / elapsedSeconds)
            } else {
                growth = .unavailable(String(localized: "No time passed between samples", bundle: .sightglass))
            }
        } else {
            growth = .unavailable(CPUCalculator.waiting)
        }

        var vitals = MemoryVitals(
            totalBytes: c.totalBytes,
            usedBytes: .measured(used), appBytes: .measured(app), wiredBytes: .measured(wired),
            compressedBytes: .measured(compressed), cachedBytes: .measured(cached), freeBytes: .measured(free),
            usedFraction: c.totalBytes > 0 ? .measured(Double(used) / Double(c.totalBytes)) : .unavailable(String(localized: "Total memory is unknown", bundle: .sightglass)),
            pressure: pressure,
            swapUsedBytes: c.swapUsedBytes.map { .measured($0) } ?? .unavailable(String(localized: "macOS did not report swap use", bundle: .sightglass)),
            swapTotalBytes: c.swapTotalBytes.map { .measured($0) } ?? .unavailable(String(localized: "macOS did not report swap size", bundle: .sightglass)),
            swapGrowthBytesPerSecond: growth)
        vitals.otherBytes = c.totalBytes > 0 ? .estimated(other) : .unavailable(String(localized: "Total memory is unknown", bundle: .sightglass))
        return vitals
    }
}

public enum NetworkCalculator {
    public static func vitals(previous: [InterfaceCounters]?, current: [InterfaceCounters], elapsedSeconds: Double) -> NetworkVitals {
        let before = Dictionary((previous ?? []).map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        var rates: [InterfaceRate] = []
        var down = 0.0, up = 0.0
        var measuredPhysical = 0, resetPhysical = 0

        for c in current {
            let p = before[c.name]
            let rx = CounterRate.reading(previous: p?.receivedBytes, current: c.receivedBytes, elapsedSeconds: elapsedSeconds)
            let tx = CounterRate.reading(previous: p?.sentBytes, current: c.sentBytes, elapsedSeconds: elapsedSeconds)
            rates.append(InterfaceRate(name: c.name, displayName: c.displayName, isPrimary: c.isPrimary,
                                       downBytesPerSecond: rx, upBytesPerSecond: tx,
                                       totalReceivedBytes: c.receivedBytes, totalSentBytes: c.sentBytes))
            guard c.kind == .physical else { continue }
            if let r = rx.value, let t = tx.value {
                down += r; up += t; measuredPhysical += 1
            } else if p != nil {
                resetPhysical += 1   // existed before but has no honest rate now
            }
        }

        let primary = current.first(where: \.isPrimary)
        let downReading: Reading<Double>, upReading: Reading<Double>
        if previous == nil {
            downReading = .unavailable(CPUCalculator.waiting); upReading = downReading
        } else if measuredPhysical == 0 {
            let reason = current.contains { $0.kind == .physical } ? "No interface has two samples yet" : "No network interface is active"
            downReading = .unavailable(reason); upReading = downReading
        } else if resetPhysical > 0 {
            downReading = .estimated(down); upReading = .estimated(up)
        } else {
            downReading = .measured(down); upReading = .measured(up)
        }

        return NetworkVitals(interfaces: rates, downBytesPerSecond: downReading, upBytesPerSecond: upReading,
                             primaryName: primary?.name, primaryDisplayName: primary?.displayName)
    }
}
