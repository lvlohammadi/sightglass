import Foundation
import SightglassEngine

/// Converts the engine's snapshots into history samples.
///
/// Exactness of the conversion, per value:
/// - Per-owner counters are exact. The engine computes each owner's rate from integer
///   counter deltas over a measured window and reports that window (`elapsedSeconds`);
///   multiplying back and rounding recovers the integer delta (the error is far below half
///   a unit for any realistic delta).
/// - System counters (CPU, network, disk, power) are the engine's rates times this sample's
///   monotonic window. The engine does not publish its raw deltas or its window yet, so
///   these are as exact as the two windows agree (they are taken on the same tick).
/// - Gauges are stored as read, in integer units (bytes, millidegrees, parts per million).
extension SeriesDescriptor {
    /// Free space on the boot volume, in bytes (Finder's "available").
    static let diskAvailable = SeriesDescriptor(key: "disk.available", kind: .gauge, unit: .bytes)
    static let diskCapacity = SeriesDescriptor(key: "disk.capacity", kind: .gauge, unit: .bytes)
    /// Fastest fan, revolutions per minute.
    static let fanSpeed = SeriesDescriptor(key: "thermal.fan", kind: .gauge, unit: .level)
    /// 1 with a primary interface, 0 without.
    static let networkConnected = SeriesDescriptor(key: "network.connected", kind: .gauge, unit: .level)
    /// 1 on battery, 0 on power.
    static let onBattery = SeriesDescriptor(key: "power.onBattery", kind: .gauge, unit: .level)
}

enum SnapshotBridge {
    static func vitals(_ snapshot: Snapshot, time: Date, durationNanoseconds: Int64) -> VitalsSample {
        var values: [SeriesValue] = []
        let duration = Double(durationNanoseconds)

        func counter(_ descriptor: SeriesDescriptor, _ reading: Reading<Double>, perSecond scale: Double) {
            guard let rate = reading.value, rate.isFinite, rate >= 0 else { return }
            let amount = (rate * scale * duration / 1e9).rounded()
            guard amount < 9e18 else { return }
            values.append(SeriesValue(descriptor, Int64(amount), estimated: reading.isEstimated))
        }
        func gauge(_ descriptor: SeriesDescriptor, _ reading: Reading<UInt64>) {
            guard let value = reading.value else { return }
            values.append(SeriesValue(descriptor, Int64(clamping: value), estimated: reading.isEstimated))
        }
        func scaled(_ descriptor: SeriesDescriptor, _ reading: Reading<Double>, by scale: Double) {
            guard let value = reading.value, value.isFinite, abs(value * scale) < 9e18 else { return }
            values.append(SeriesValue(descriptor, Int64((value * scale).rounded()), estimated: reading.isEstimated))
        }
        func level<T>(_ descriptor: SeriesDescriptor, _ reading: Reading<T>, _ map: (T) -> Int64) {
            guard let value = reading.value else { return }
            values.append(SeriesValue(descriptor, map(value), estimated: reading.isEstimated))
        }

        // CPU: shares become busy core-nanoseconds over the window.
        let cores = Double(snapshot.cpu.cores.isEmpty ? snapshot.machine.coreCount : snapshot.cpu.cores.count)
        counter(.cpuTotal, snapshot.cpu.total, perSecond: cores * 1e9)
        counter(.cpuUser, snapshot.cpu.user, perSecond: cores * 1e9)
        counter(.cpuSystem, snapshot.cpu.system, perSecond: cores * 1e9)
        for core in snapshot.cpu.cores {
            counter(.core(core.index), core.usage, perSecond: 1e9)
        }

        let memory = snapshot.memory
        gauge(.memoryUsed, memory.usedBytes)
        gauge(.memoryApp, memory.appBytes)
        gauge(.memoryWired, memory.wiredBytes)
        gauge(.memoryCompressed, memory.compressedBytes)
        gauge(.memoryCached, memory.cachedBytes)
        gauge(.swapUsed, memory.swapUsedBytes)
        level(.memoryPressure, memory.pressure) { pressure in
            switch pressure { case .normal: 0; case .warning: 1; case .critical: 2 }
        }

        counter(.networkIn, snapshot.network.downBytesPerSecond, perSecond: 1)
        counter(.networkOut, snapshot.network.upBytesPerSecond, perSecond: 1)
        counter(.diskRead, snapshot.disk.readBytesPerSecond, perSecond: 1)
        counter(.diskWrite, snapshot.disk.writeBytesPerSecond, perSecond: 1)

        scaled(.gpuUtilization, snapshot.gpu.utilization, by: 1e6)
        gauge(.gpuMemory, snapshot.gpu.memoryInUseBytes)

        // Watts times seconds is joules; times 1e9 is nanojoules.
        counter(.systemEnergy, snapshot.battery.systemPowerWatts, perSecond: 1e9)
        if snapshot.battery.isPresent {
            scaled(.batteryCharge, snapshot.battery.chargeFraction, by: 1e6)
        }

        scaled(.cpuTemperature, snapshot.thermal.cpuTemperatureCelsius, by: 1e3)
        scaled(.gpuTemperature, snapshot.thermal.gpuTemperatureCelsius, by: 1e3)
        level(.thermalPressure, snapshot.thermal.pressure) { pressure in
            switch pressure { case .nominal: 0; case .fair: 1; case .serious: 2; case .critical: 3 }
        }

        // Series the insights rules read (keys as in SightglassInsights' InsightSeries).
        if let boot = snapshot.disk.bootVolume {
            values.append(SeriesValue(.diskAvailable, Int64(clamping: boot.availableBytes), estimated: false))
            values.append(SeriesValue(.diskCapacity, Int64(clamping: boot.totalBytes), estimated: false))
        }
        // A speed that is not a number is no reading (converting it would trap); a Mac without
        // fans reads 0 as before.
        if let fans = snapshot.thermal.fans.value {
            let speeds = fans.map(\.rpm).filter { $0.isFinite && abs($0) < 9e18 }
            if fans.isEmpty || !speeds.isEmpty {
                values.append(SeriesValue(.fanSpeed, Int64((speeds.max() ?? 0).rounded()), estimated: snapshot.thermal.fans.isEstimated))
            }
        }
        // Only when the network was read: an unread network is unknown, not disconnected.
        if snapshot.windows[.network] != nil || snapshot.network.primaryName != nil {
            values.append(SeriesValue(.networkConnected, snapshot.network.primaryName == nil ? 0 : 1, estimated: false))
        }
        level(.onBattery, snapshot.battery.isOnACPower) { $0 ? 0 : 1 }

        counter(.selfCPU, snapshot.selfCost.cpu, perSecond: 1e9)
        gauge(.selfMemory, snapshot.selfCost.footprintBytes)
        counter(.selfEnergy, snapshot.selfCost.energyWatts, perSecond: 1e9)

        return VitalsSample(time: time, durationNanoseconds: durationNanoseconds, values: values)
    }

    /// Every owner of an attribution, with integer amounts over the engine's own window.
    static func usage(_ attribution: Attribution, time: Date) -> UsageSample? {
        let elapsed = attribution.elapsedSeconds
        guard elapsed.isFinite, elapsed > 0 else { return nil }
        let duration = Int64((elapsed * 1e9).rounded())
        guard duration > 0 else { return nil }

        func amount(_ reading: Reading<Double>, scale: Double) -> OwnerValue? {
            guard let rate = reading.value, rate.isFinite, rate >= 0 else { return nil }
            let value = (rate * elapsed * scale).rounded()
            guard value < 9e18 else { return nil }
            return OwnerValue(Int64(value), estimated: reading.isEstimated)
        }

        let owners = attribution.owners.map { usage in
            var values: [OwnerMeasure: OwnerValue] = [:]
            values[.cpuTime] = amount(usage.cpu, scale: 1e9)
            values[.energy] = amount(usage.energyWatts, scale: 1e9)
            values[.diskRead] = amount(usage.diskReadBytesPerSecond, scale: 1)
            values[.diskWrite] = amount(usage.diskWriteBytesPerSecond, scale: 1)
            values[.memory] = OwnerValue(Int64(clamping: usage.memoryBytes))
            // The engine reports one combined network rate, and only when it can; it has no
            // in/out split yet, so nothing is stored for the network measures.
            return OwnerReading(owner: usage.owner, values: values)
        }
        // The same processes by worktree, with the remainder ("not in a worktree") as path nil.
        let worktrees = attribution.worktrees.map { slice in
            var values: [OwnerMeasure: OwnerValue] = [:]
            values[.cpuTime] = amount(slice.cpu, scale: 1e9)
            values[.energy] = amount(slice.energyWatts, scale: 1e9)
            values[.memory] = OwnerValue(Int64(clamping: slice.memoryBytes))
            return WorktreeReading(path: slice.path, repository: slice.repository, branch: slice.branch, values: values)
        }
        // The busiest single processes, when the engine listed them (see `HistoryRecorder.record(from:)`).
        let processes = (attribution.processes ?? []).map { process in
            var values: [OwnerMeasure: OwnerValue] = [:]
            values[.cpuTime] = amount(process.cpu, scale: 1e9)
            values[.memory] = OwnerValue(Int64(clamping: process.memoryBytes))
            return ProcessReading(pid: process.pid, name: process.name, owner: process.ownerID, values: values)
        }
        return UsageSample(time: time, durationNanoseconds: duration, owners: owners, worktrees: worktrees, processes: processes)
    }
}
