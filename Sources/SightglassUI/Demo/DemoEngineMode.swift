import Dispatch
import SightglassEngine

extension DemoMode {
    /// Seconds of history sampled before the app starts: the live graphs show two minutes.
    static let prefillSeconds = 180

    /// The engine on demo sources, with a few minutes of history already sampled.
    ///
    /// The prefill runs on the sampler's actor while the main thread waits for it (a few
    /// hundred milliseconds, once, before any window exists), so `AppModel.start()` begins its
    /// loop on full history and two process sweeps' worth of owner rows. The demo clock follows
    /// real time afterwards, so the app keeps sampling at its normal cadence.
    @MainActor static func sampler() -> Sampler {
        let clock = DemoClock()
        let sampler = Sampler(sources: DemoEngine.sources(clock: clock), clock: clock)
        let done = DispatchSemaphore(value: 0)
        Task.detached(priority: .userInitiated) {
            await sampler.prefill(seconds: prefillSeconds, clock: clock)
            done.signal()
        }
        done.wait()
        return sampler
    }
}
