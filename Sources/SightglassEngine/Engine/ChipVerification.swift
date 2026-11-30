/// PRD section 9, chip support: a chip family counts as verified once fixtures captured on it
/// pass the accuracy checks. On any other chip, every reading from a private or undocumented
/// source is "detected, not verified": shown as an estimate (≈), never as measured.
///
/// Private sources: the SMC (temperatures, fans, system power), IOReport (cluster frequency, GPU
/// power), the GPU driver's performance statistics (GPU use and memory). Public counters
/// (host_processor_info, vm_statistics, interface and disk counters, rusage) are the same on
/// every chip and stay measured.
public enum ChipVerification {
    /// Chip names whose readings were checked against references (`docs/accuracy-audit.md`).
    public static let verifiedChips = ["M3 Pro"]

    public static func isVerified(_ chip: String) -> Bool { verifiedChips.contains { chip.hasSuffix($0) } }

    /// The snapshot with private-source readings marked as estimates when the chip is not verified.
    public static func mark(_ s: Snapshot) -> Snapshot {
        guard !isVerified(s.machine.chip) else { return s }
        var s = s
        s.thermal.cpuTemperatureCelsius = s.thermal.cpuTemperatureCelsius.unverified
        s.thermal.gpuTemperatureCelsius = s.thermal.gpuTemperatureCelsius.unverified
        s.thermal.fans = s.thermal.fans.unverified
        s.battery.systemPowerWatts = s.battery.systemPowerWatts.unverified
        s.cpu.performanceFrequencyHz = s.cpu.performanceFrequencyHz.unverified
        s.cpu.efficiencyFrequencyHz = s.cpu.efficiencyFrequencyHz.unverified
        s.gpu.utilization = s.gpu.utilization.unverified
        s.gpu.memoryInUseBytes = s.gpu.memoryInUseBytes.unverified
        s.gpu.powerWatts = s.gpu.powerWatts.unverified
        return s
    }
}

extension Reading {
    /// Measured becomes estimated; estimated and unavailable stay as they are.
    var unverified: Reading<Value> {
        if case .measured(let v) = self { return .estimated(v) }
        return self
    }
}
