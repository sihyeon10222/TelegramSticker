import CryptoKit
import Foundation

/// Names the directory of prepared files. Any change to these bytes makes every file already
/// prepared on a device unusable.
nonisolated enum ImportJobSignature {
    static let batchKey = hash(Data("import-batch-v2".utf8))

    static func key(pack: RemotePack, plan: ImportPlan, origin: URL) throws -> String {
        hash(try bytes(pack: pack, plan: plan, origin: origin))
    }

    static func bytes(pack: RemotePack, plan: ImportPlan, origin: URL) throws -> Data {
        var pack = pack
        pack.fetchedAt = nil; pack.refreshed = nil
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        var data = try encoder.encode(pack)
        if plan.mode == .restore { data.append(contentsOf: "restore-original-v1".utf8) }
        if plan.mode != .install { data.append(contentsOf: "all".utf8) }
        data.append(contentsOf: origin.absoluteString.utf8)
        if plan.candidates.contains(where: \.isAnimated) { data.append(contentsOf: "animation-pipeline-v3-file".utf8) }
        return data
    }

    private static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
