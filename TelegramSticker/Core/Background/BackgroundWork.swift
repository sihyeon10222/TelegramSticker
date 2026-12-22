import BackgroundTasks
import UIKit
import Foundation
import OSLog

/// CPU/network-only continued processing. The OS owns the progress Live Activity.
@MainActor @Observable
final class BackgroundWork {
    static let shared = BackgroundWork()
    private let logger = Logger(subsystem: "com.sihyeon.TelegramSticker", category: "BackgroundWork")
    enum Kind: Sendable {
        case download, update, updateCheck, restoreOriginal, optimizationApply
        /// Another try that the user did not ask for.
        case automaticRetry
        var sendsCompletion: Bool {
            switch self {
            case .download, .update, .restoreOriginal, .optimizationApply: true
            case .updateCheck, .automaticRetry: false
            }
        }
    }
    private struct Job {
        let kind: Kind
        var title: String
        let work: LibraryActivity.Work?
        let cancel: @MainActor () -> Void
        #if !targetEnvironment(macCatalyst)
        var task: BGContinuedProcessingTask?
        #else
        var activity: NSObjectProtocol?
        #endif
        var bridge: UIBackgroundTaskIdentifier = .invalid
        var completed: Int64 = 0
        var total: Int64 = 1
        var subtitle = "준비 중"
        var finalized = false
        let started = ContinuousClock.now
        var lastPublished = Date.distantPast
        var publishedText: String?
        /// Set while leaving the app would pause this job.
        var notice: String?
        var endedBySystem = false
        var isStopping = false
    }
    private var jobs: [String: Job] = [:] {
        didSet { if oldValue.isEmpty != jobs.isEmpty { scheduleBar() } }
    }
    /// Whether the tab bar shows the work. Separate from the jobs, so the tab bar is not rebuilt for every progress report.
    private(set) var hasWork = false
    /// Work this short is over before the bar has settled, which looks like a flash.
    private static let barDelay = Duration.milliseconds(500)
    private static let shortestBar = Duration.seconds(1)
    @ObservationIgnored private var barChange: Task<Void, Never>?
    @ObservationIgnored private var barShown = ContinuousClock.now
    private static let foregroundOnly = "지금은 백그라운드에서 계속할 수 없어요. 앱을 열어 두면 계속 진행해요."
    /// What the tab bar shows. Title, progress and the stop button always describe the same job.
    struct Summary {
        let title: String
        let subtitle: String
        let fraction: Double
        let hasFailures: Bool
        let isStopping: Bool
        /// Nil for checks that have no screen of their own.
        var work: LibraryActivity.Work?
        var cancel: @MainActor () -> Void
    }
    /// Work that changes the library comes first, then the oldest job.
    private var currentJob: (id: String, job: Job)? {
        jobs.min { ($0.value.work == nil ? 1 : 0, $0.value.started) < ($1.value.work == nil ? 1 : 0, $1.value.started) }
            .map { ($0.key, $0.value) }
    }
    var notice: String? { currentJob?.job.notice }
    var current: Summary? {
        currentJob.map { id, job in
            let fraction = Double(job.completed) / Double(max(1, job.total))
            let session: (any LibrarySession)? = if case .session(let session)? = job.work { session } else { nil }
            let isStopping = job.isStopping || session?.isStopping == true
            return Summary(title: job.title, subtitle: isStopping ? "중단하는 중" : job.subtitle,
                           fraction: job.finalized ? fraction : min(0.99, fraction),
                           hasFailures: session?.hasFailures == true, isStopping: isStopping,
                           work: job.work, cancel: { [weak self] in self?.stop(id) })
        }
    }
    /// What the bar still shows while it goes away. It holds no work, so a finished import can be freed.
    private(set) var last: Summary?

    private func stop(_ id: String) {
        jobs[id]?.isStopping = true
        jobs[id]?.cancel()
    }

    private func scheduleBar() {
        barChange?.cancel()
        let shows = !jobs.isEmpty
        guard hasWork != shows else { return }
        let wait = shows ? Self.barDelay : Self.shortestBar - barShown.duration(to: .now)
        guard wait > .zero else { hasWork = shows; return }
        barChange = Task {
            try? await Task.sleep(for: wait)
            guard !Task.isCancelled else { return }
            hasWork = shows
            barShown = .now
        }
    }

    func begin(kind: Kind, title: String, work: LibraryActivity.Work? = nil, cancel: @escaping @MainActor () -> Void) async -> String? {
        let identifier = "com.sihyeon.TelegramSticker.work." + UUID().uuidString
        // Foreground progress and navigation must also work when the OS cannot
        // grant continued processing (including Simulator).
        jobs[identifier] = Job(kind: kind, title: title, work: work, cancel: cancel)
        #if targetEnvironment(macCatalyst)
        jobs[identifier]?.activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: title)
        Task { await WorkNotifications.shared.requestAuthorizationIfNeeded() }
        return identifier
        #else
        let bridge = UIApplication.shared.beginBackgroundTask(withName: title) {
            Task { @MainActor in
                guard var job = BackgroundWork.shared.jobs[identifier] else { return }
                if job.bridge != .invalid { UIApplication.shared.endBackgroundTask(job.bridge); job.bridge = .invalid }
                if job.task == nil { job.notice = Self.foregroundOnly }
                BackgroundWork.shared.jobs[identifier] = job
            }
        }
        jobs[identifier]?.bridge = bridge
        Task { await WorkNotifications.shared.requestAuthorizationIfNeeded() }
        #if targetEnvironment(simulator)
        return identifier
        #else
        guard BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main, launchHandler: { task in
            guard let task = task as? BGContinuedProcessingTask else { task.setTaskCompleted(success: false); return }
            Task { @MainActor in BackgroundWork.shared.attach(task, id: identifier) }
        }) else {
            jobs[identifier]?.notice = Self.foregroundOnly
            return identifier
        }
        let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: title, subtitle: "준비 중")
        request.strategy = .queue
        do {
            try await BGTaskScheduler.shared.submitTaskRequest(request)
            logger.info("Continued processing request accepted")
        } catch {
            jobs[identifier]?.notice = Self.foregroundOnly
            DownloadDiagnostics.shared.record("BACKGROUND_REFUSED " + DownloadDiagnostics.errorDetails(error))
        }
        return identifier
        #endif
        #endif
    }
    #if !targetEnvironment(macCatalyst)
    private func attach(_ task: BGContinuedProcessingTask, id: String) {
        guard var job = jobs[id] else { task.setTaskCompleted(success: false); return }
        task.expirationHandler = {
            Task { @MainActor in
                BackgroundWork.shared.jobs[id]?.endedBySystem = true
                BackgroundWork.shared.stop(id)
            }
        }
        logger.info("Continued processing execution granted")
        if job.bridge != .invalid { UIApplication.shared.endBackgroundTask(job.bridge); job.bridge = .invalid }
        job.task = task; job.notice = nil; jobs[id] = job
        report(id: id, completed: job.completed, total: job.total, subtitle: job.subtitle, finalized: job.finalized, force: true)
    }
    #endif
    /// No work should be counted as failed merely because iOS has suspended the app
    /// before granting continued processing. Cancellation/expiration still terminates it.
    func waitForExecution() async throws {
        #if !targetEnvironment(simulator) && !targetEnvironment(macCatalyst)
        while UIApplication.shared.applicationState == .background &&
            !jobs.values.contains(where: { $0.task != nil || $0.bridge != .invalid }) {
            try Task.checkCancellation()
            try await Task.sleep(for: .milliseconds(250))
        }
        #endif
        try Task.checkCancellation()
    }

    /// True when the task ended from outside the app. iOS does not tell its own decision from a stop in the Live Activity.
    func wasEndedBySystem(_ id: String?) -> Bool { id.flatMap { jobs[$0] }?.endedBySystem == true }

    /// The name of a pack is often known only after the work has started.
    func rename(id: String?, title: String) {
        if let id { jobs[id]?.title = title }
    }

    func report(id: String?, completed: Int64, total: Int64, subtitle: String, finalized: Bool = false, force: Bool = false) {
        guard let id, var job = jobs[id] else { return }
        job.total = max(1, total)
        job.completed = min(job.total, max(job.completed, completed))
        job.subtitle = subtitle
        job.finalized = job.finalized || finalized
        jobs[id] = job
        #if !targetEnvironment(macCatalyst)
        guard let task = job.task, force || finalized || Date().timeIntervalSince(job.lastPublished) >= 1 else { return }
        let text = job.title + subtitle
        let changed = job.publishedText != text
        job.lastPublished = Date(); job.publishedText = text; jobs[id] = job
        task.progress.totalUnitCount = job.total * 100
        task.progress.completedUnitCount = job.finalized ? job.completed * 100 : min(job.completed * 100, job.total * 99)
        if force || changed { task.updateTitle(job.title, subtitle: subtitle) }
        #endif
    }
    func end(id: String?, success: Bool, detail: String? = nil, cancelled: Bool = false, notificationInfo: [String: String] = [:]) {
        DownloadDiagnostics.shared.finish(success: success, summary: detail, cancelled: cancelled)
        guard let id else { return }
        if var summary = current { summary.work = nil; summary.cancel = {}; last = summary }
        guard let job = jobs.removeValue(forKey: id) else { return }
        #if targetEnvironment(macCatalyst)
        if let activity = job.activity { ProcessInfo.processInfo.endActivity(activity) }
        #else
        if success { job.task?.progress.completedUnitCount = job.task?.progress.totalUnitCount ?? 1 }
        #endif
        Task {
            // iOS may suspend the app as soon as the lease below ends, so the
            // completion notification has to be registered first.
            if job.kind.sendsCompletion, !cancelled || job.endedBySystem {
                await WorkNotifications.shared.deliver(title: job.title + (success ? " 완료" : cancelled ? " 중단" : " · 확인이 필요해요"),
                    body: detail ?? job.subtitle, identifier: id, userInfo: notificationInfo)
            }
            #if !targetEnvironment(macCatalyst)
            if job.bridge != .invalid { UIApplication.shared.endBackgroundTask(job.bridge) }
            logger.info("Continued processing completed, success: \(success)")
            job.task?.setTaskCompleted(success: success)
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: id)
            #endif
        }
    }
}
