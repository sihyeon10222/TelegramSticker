import Foundation

/// Distinguishes service byte limits from parser/decode budgets without weakening validation.
nonisolated struct ImportLimitFailure: Error, LocalizedError, Sendable {
    let check: String
    let actual: String
    let limit: String
    var errorDescription: String? { "제한 검사 실패: \(check) (실제 \(actual), 허용 \(limit))" }
    var diagnostic: String { "check=\(check) actual=\(actual) limit=\(limit)" }
}

nonisolated struct ImportFailure: Codable, Identifiable, Sendable {
    enum Stage: String, Codable, Sendable {
        case lookup = "조회", download = "다운로드", conversion = "변환", saving = "저장"
    }

    let id: String
    let format: String
    let stage: Stage
    let code: String
    let message: String
    /// The user may try this sticker again.
    let retryable: Bool
    var technicalDetails: String? = nil

    /// Conversion limits count CPU time, so the same file reaches them on every attempt.
    private var isConversionTimeout: Bool { ["conversion_timeout", "webm_deadline"].contains(code) }
    /// A damaged, unsupported or missing file is the same after another download,
    /// and a full disk needs the user first. Those wait for a manual retry.
    var retriesAutomatically: Bool { retryable && code != "disk_full" && !isConversionTimeout }
    /// Another try can still bring this sticker.
    var isRecoverable: Bool { retryable && !isConversionTimeout }

    /// The installed pack still waits for a sticker that the server no longer lists.
    static func unavailable(_ id: String) -> Self {
        Self(id: id, format: "unknown", stage: .lookup, code: "asset_unavailable",
             message: "원본 팩에 없는 스티커예요. 팩을 업데이트하면 목록이 다시 맞춰져요.", retryable: false)
    }

    static func record(sticker: RemoteSticker, stage: Stage, error: Error) -> Self {
        let (code, retryable) = classify(error, stage: stage)
        let message = code == "disk_full" ? "기기 저장 공간이 부족해요. 공간을 확보한 뒤 다시 시도해 주세요." : error.localizedDescription
        return Self(id: sticker.id, format: sticker.format, stage: stage, code: code, message: message, retryable: retryable,
            technicalDetails: "stickerID=\(sticker.id) format=\(sticker.format) declaredSize=\(sticker.fileSize.map(String.init) ?? "unknown") dimensions=\(sticker.width)x\(sticker.height) stage=\(stage.rawValue) retryable=\(retryable) " + DownloadDiagnostics.errorDetails(error))
    }

    private static func classify(_ error: Error, stage: Stage) -> (code: String, retryable: Bool) {
        switch error {
        case let limit as ImportLimitFailure: return ("limit_" + limit.check, false)
        case let failure as StickerImportError:
            switch failure {
            case .server(let code, let retryable, _): return (code, retryable)
            case .network: return ("network", true)
            case .conversionTimeout: return ("conversion_timeout", true)
            case .unsupportedFormat: return ("unsupported_or_damaged", false)
            default: return ("invalid_response", false)
            }
        case WebMContainerFailure.timing: return ("webm_timing", false)
        case WebMContainerFailure.unsupported(let part): return ("webm_container_" + part, false)
        case let failure as WebMConversionFailure: return ("webm_\(failure)", failure == .deadline)
        default:
            let error = error as NSError
            let diskFull = (error.domain == NSCocoaErrorDomain && error.code == NSFileWriteOutOfSpaceError)
                || (error.domain == NSPOSIXErrorDomain && error.code == Int(ENOSPC))
            if diskFull { return ("disk_full", true) }
            return (stage == .saving ? "file_write" : "conversion_failed", false)
        }
    }
}
