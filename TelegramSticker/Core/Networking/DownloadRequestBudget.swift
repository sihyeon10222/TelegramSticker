import Foundation

/// The Worker allows 20 pack lookups and 240 assets per minute. Pace requests
/// below those limits and share Retry-After across every parallel pack.
actor DownloadRequestBudget {
    static let shared = DownloadRequestBudget()
    // Monotonic: changing the device clock must not stall or release every download.
    private var packDates: [ContinuousClock.Instant] = []
    private var assetDates: [ContinuousClock.Instant] = []
    private var cooldown = ContinuousClock.now
    private var nextPack = ContinuousClock.now
    private var nextAsset = ContinuousClock.now
    func wait(asset: Bool) async throws {
        while true {
            try Task.checkCancellation()
            let now = ContinuousClock.now
            packDates.removeAll { $0.duration(to: now) >= .seconds(61) }
            assetDates.removeAll { $0.duration(to: now) >= .seconds(61) }
            let dates = asset ? assetDates : packDates
            let cap = asset ? 210 : 18
            let window = dates.count >= cap ? dates[0].advanced(by: .seconds(61)) : now
            let start = max(cooldown, max(window, asset ? nextAsset : nextPack))
            if start > now { try await Task.sleep(until: start, clock: .continuous); continue }
            if asset { assetDates.append(now); nextAsset = now.advanced(by: .milliseconds(290)) }
            else { packDates.append(now); nextPack = now.advanced(by: .milliseconds(150)) }
            return
        }
    }
    func backOff(seconds: Int) { cooldown = max(cooldown, ContinuousClock.now.advanced(by: .seconds(max(1, seconds)))) }
}
