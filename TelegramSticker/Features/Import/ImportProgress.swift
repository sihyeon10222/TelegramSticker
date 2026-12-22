import Foundation

nonisolated struct ImportProgress: Sendable {
    let completed: Int
    let total: Int
    let failed: Int
    /// The library has the result. Until then the bar stays short of its end.
    var applied = false

    var installedCount: Int { min(max(0, total), max(0, completed)) }
    var fraction: Double {
        // An update can empty a pack, and an empty pack is finished once it is applied.
        guard total > 0 else { return applied ? 1 : 0 }
        let fraction = Double(installedCount) / Double(total)
        return applied ? fraction : min(0.99, fraction)
    }
}
