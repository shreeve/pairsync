import Observation
import Sparkle

/// One updater for the window's lifetime. Packaged apps carry the feed, including development builds.
@MainActor @Observable
final class AppUpdates: NSObject, SPUUpdaterDelegate {
    private weak var workspace: Workspace?
    @ObservationIgnored private var observation: NSKeyValueObservation?
    @ObservationIgnored private var pendingInstall: (() -> Void)?
    private var controller: SPUStandardUpdaterController?
    private var ready = false
    private(set) var installing = false

    var available: Bool { controller != nil }
    var readyToCheck: Bool { ready && !installing }
    var canCheck: Bool { readyToCheck && workspace?.locked == false }
    var automaticChecks = false {
        didSet { controller?.updater.automaticallyChecksForUpdates = automaticChecks }
    }

    init(workspace: Workspace) {
        self.workspace = workspace
    }

    func start() {
        guard controller == nil, Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil else { return }
        let controller = SPUStandardUpdaterController(
            startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)
        automaticChecks = controller.updater.automaticallyChecksForUpdates
        self.controller = controller
        observation = controller.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] _, change in
            let value = change.newValue == true
            Task { @MainActor in self?.ready = value }
        }
        controller.startUpdater()
    }

    func check() {
        guard canCheck else { return }
        controller?.checkForUpdates(nil)
    }

    func updater(_ updater: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
        guard workspace?.locked == false else { throw UserError("Finish the current task before checking for updates.") }
    }

    // A transfer may have started after the update window opened. Hold Sparkle's
    // continuation until the operation and any resulting alert have finished.
    func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem,
                 untilInvokingBlock installHandler: @escaping () -> Void) -> Bool {
        postponeIfBusy(installHandler)
    }

    func postponeIfBusy(_ installHandler: @escaping () -> Void) -> Bool {
        guard let workspace, workspace.locked else { return false }
        pendingInstall = installHandler
        resumeWhenIdle()
        return true
    }

    private func resumeWhenIdle() {
        guard let workspace, let install = pendingInstall else { return }
        let busy = withObservationTracking { workspace.locked } onChange: { [weak self] in
            Task { @MainActor in self?.resumeWhenIdle() }
        }
        if !busy {
            pendingInstall = nil
            install()
        }
    }

    func updaterWillRelaunchApplication(_ updater: SPUUpdater) {
        installing = true
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        pendingInstall = nil
        if error != nil { installing = false }
    }
}
