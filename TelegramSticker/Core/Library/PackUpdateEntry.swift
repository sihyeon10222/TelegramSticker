import Foundation

/// The newest known version of an installed pack.
nonisolated struct PackUpdateEntry: Identifiable, Sendable {
    var id: String { installed.id }
    let installed: PackManifestV1
    let remote: RemotePack
    let checkedAt: Date
    let difference: PackUpdateDifference

    init(installed: PackManifestV1, remote: RemotePack, checkedAt: Date, removedIDs: Set<String>) {
        self.installed = installed; self.remote = remote; self.checkedAt = checkedAt
        difference = PackUpdateDifference(installed: installed, remote: remote, removedIDs: removedIDs)
    }
}
