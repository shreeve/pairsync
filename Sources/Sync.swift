import AppKit
import Observation

struct LogEntry: Identifiable {
    let id = UUID()
    let time: Date
    let message: String
    let isError: Bool
}

/// The live log is bounded independently of the complete, reviewable preview.
@MainActor @Observable
final class TransferLog {
    private static let limit = 10_000
    private(set) var entries: [LogEntry] = []
    private(set) var omitted = 0
    var isVisible = false

    func append(_ message: String, isError: Bool = false) {
        append([message], isError: isError)
    }

    func append(_ lines: [String], isError: Bool) {
        let time = Date()
        entries.append(contentsOf: lines.map { LogEntry(time: time, message: $0, isError: isError) })
        if entries.count > Self.limit {
            let excess = max(entries.count - Self.limit, Self.limit / 10)
            entries.removeFirst(excess)
            omitted += excess
        }
    }

    func clear() {
        entries.removeAll()
        omitted = 0
    }
}

enum Activity: String {
    case idle = "Ready"
    case previewing = "Preparing preview…"
    case saving = "Saving recovery files…"
    case verifying = "Checking for changes…"
    case transferring = "Syncing…"
    case restoring = "Restoring files…"
    case finishing = "Verifying synced files…"
    case stopping = "Stopping…"
    case inspecting = "Checking item…"
    case deleting = "Removing item…"

    var canCancel: Bool { [.previewing, .saving, .verifying, .transferring, .restoring, .finishing].contains(self) }
}

struct TransferProgress: Equatable {
    let total: Int64
    private(set) var completed: Int64?
    private(set) var item = ""

    init(total: Int64) { self.total = total }

    var fraction: Double? {
        guard total > 0, let completed else { return nil }
        return Double(completed) / Double(total)
    }

    var label: String {
        guard let completed, let fraction else { return "\(total.formattedFileSize) total" }
        return "\(completed.formattedFileSize) of \(total.formattedFileSize)  ·  \(Int(fraction * 100))%"
    }

    mutating func update(bytes: Int64?, item: String?) {
        if let bytes { completed = min(total, max(completed ?? 0, bytes)) }
        if let item { self.item = item }
    }
}

struct Review: Identifiable {
    let id = UUID()
    let preview: SyncPreview
    let undo: RecoveryPoint?
    let leftRevision: UUID
    let rightRevision: UUID
}

struct FolderPrompt: Identifiable {
    let id = UUID()
    let plan: SyncPlan
    let leftRevision: UUID
    let rightRevision: UUID
}

enum Side: String { case left = "Left", right = "Right" }

/// Single-window command routing. Buttons and keyboard shortcuts call the same
/// methods. A running operation owns the workspace through the last pipe read.
@MainActor @Observable
final class Workspace {
    let left: FileBrowserViewModel
    let right: FileBrowserViewModel
    let log = TransferLog()
    @ObservationIgnored private(set) lazy var updates = AppUpdates(workspace: self)
    let recovery: RecoveryStore
    private(set) var hasUndo: Bool
    private(set) var activity = Activity.idle
    private(set) var folderPrompt: FolderPrompt?
    private(set) var filePreview: FilePreview?
    private(set) var review: Review?
    private(set) var deletion: Deletion?
    private(set) var progress: TransferProgress?
    private(set) var started = Date()
    private(set) var status = "Ready"
    private(set) var direction = SyncDirection.leftToRight
    var error: String?
    var showingSettings = false

    var showHidden: Bool {
        didSet {
            defaults.set(showHidden, forKey: "showHidden")
            left.setShowHidden(showHidden)
            right.setShowHidden(showHidden)
        }
    }
    var checksum: Bool {
        didSet { defaults.set(checksum, forKey: "checksum") }
    }
    var keepSelection: Bool {
        didSet { defaults.set(keepSelection, forKey: "keepSelection") }
    }
    var sparseFiles: Bool {
        didSet { defaults.set(sparseFiles, forKey: "sparseFiles") }
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var transferStarted = false

    init(leftPath: String = NSHomeDirectory(), rightPath: String = NSHomeDirectory(),
         defaults: UserDefaults = .standard, recovery: RecoveryStore = RecoveryStore()) {
        self.recovery = recovery
        hasUndo = recovery.hasLatest
        self.defaults = defaults
        let showHidden = defaults.bool(forKey: "showHidden")
        self.showHidden = showHidden
        checksum = defaults.bool(forKey: "checksum")
        keepSelection = defaults.bool(forKey: "keepSelection")
        sparseFiles = defaults.object(forKey: "sparseFiles") as? Bool ?? true
        left = FileBrowserViewModel(path: leftPath, showHidden: showHidden)
        right = FileBrowserViewModel(path: rightPath, showHidden: showHidden)
    }

    var isWorking: Bool { activity != .idle }
    var locked: Bool {
        isWorking || updates.installing || folderPrompt != nil || filePreview != nil || review != nil ||
            deletion != nil || showingSettings || error != nil
    }
    var canPreview: Bool { !locked && left.isReady && right.isReady }
    var source: FileBrowserViewModel { direction == .leftToRight ? left : right }
    var destination: FileBrowserViewModel { direction == .leftToRight ? right : left }

    func browser(_ side: Side) -> FileBrowserViewModel { side == .left ? left : right }

    func chooseDirection(_ value: SyncDirection) {
        guard !locked else { return }
        direction = value
    }

    func preview(_ mode: SyncMode, direction requested: SyncDirection? = nil) {
        guard canPreview else { return }
        if let requested { direction = requested }
        do {
            // A missing selection is only a proposal, including after a
            // refresh or automatic clear. Both shortcuts and buttons come here.
            let scope = source.selection.isEmpty ? SyncScope.folder : try source.scope()
            let plan = try SyncPlan(from: source.endpoint, to: destination.endpoint, mode: mode,
                                    scope: scope, direction: direction, checksum: checksum, sparseFiles: sparseFiles)
            if scope == .folder {
                folderPrompt = FolderPrompt(plan: plan, leftRevision: left.revision, rightRevision: right.revision)
            } else {
                prepareReview(plan)
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    func dismissFolderPrompt() { folderPrompt = nil }

    func confirmFolder(_ prompt: FolderPrompt) {
        guard folderPrompt?.id == prompt.id else { return }
        folderPrompt = nil
        guard canPreview, prompt.leftRevision == left.revision, prompt.rightRevision == right.revision,
              source.selection.isEmpty, prompt.plan.checksum == checksum, prompt.plan.sparseFiles == sparseFiles else {
            error = "The folders or settings changed. Review the transfer again."
            return
        }
        prepareReview(prompt.plan)
    }

    private func prepareReview(_ plan: SyncPlan) {
        let leftID = left.revision, rightID = right.revision
        launch(.previewing) {
            self.log.append("Preview • \(plan.title)")
            self.log.append("\(plan.source.label.displayPath) → \(plan.destination.label.displayPath)")
            let preview = try await self.recovery.preview(plan)
            try Task.checkCancellation()
            try self.requireCurrent(leftID, rightID)
            self.review = Review(preview: preview, undo: nil, leftRevision: leftID, rightRevision: rightID)
            self.status = "Preview complete • No changes made"
            let summary = FileChange.Kind.allCases.compactMap { kind in
                preview.counts[kind].map { "\(kind.rawValue) \($0.formatted())" }
            }
            self.log.append(([self.status] + summary + [preview.transferSummary]).joined(separator: " • "))
        }
    }

    func undoLastSync() {
        guard !locked, hasUndo else { return }
        let leftID = left.revision, rightID = right.revision
        let connections = [left.remote, right.remote].compactMap { $0 }
        launch(.previewing) {
            defer { self.hasUndo = self.recovery.hasLatest }
            let (point, preview) = try await self.recovery.undoPreview(using: connections, sparseFiles: self.sparseFiles)
            try Task.checkCancellation()
            try self.requireCurrent(leftID, rightID, undo: true)
            self.review = Review(preview: preview, undo: point, leftRevision: leftID, rightRevision: rightID)
            self.status = "Undo preview • No changes made"
            self.log.append("Undo preview • \(preview.plan.destination.label.displayPath)")
        }
    }

    func showRecoveryFiles() {
        do {
            guard NSWorkspace.shared.open(try recovery.openFolder()) else {
                throw UserError("Couldn't open the recovery folder in Finder.")
            }
        } catch { self.error = error.localizedDescription }
    }

    func dismissReview() { review = nil }

    func apply(_ approved: Review) {
        guard !isWorking, review?.id == approved.id, !approved.preview.changes.isEmpty else { return }
        review = nil
        let preview = approved.preview, target = preview.plan.destination
        let undo = approved.undo
        launch(.saving) {
            defer { self.hasUndo = self.recovery.hasLatest }
            try self.requireCurrent(approved.leftRevision, approved.rightRevision, undo: undo != nil)
            self.log.append("Saving affected destination items on this Mac…")
            let transfer = try await self.recovery.prepare(preview, undoing: undo)
            self.log.append("Recovery files • \(self.recovery.directory(transfer.saved).path.displayPath)")
            try Task.checkCancellation()
            self.activity = .verifying
            let command = try await transfer.verifiedCommand()
            try self.requireCurrent(approved.leftRevision, approved.rightRevision, undo: undo != nil)
            try Task.checkCancellation()
            self.activity = undo == nil ? .transferring : .restoring
            self.progress = TransferProgress(total: preview.transferBytes)
            self.log.isVisible = true
            self.log.append(preview.plan.title)
            self.log.append("$ " + command.display)
            if command.input != nil { self.log.append("Selected paths supplied on standard input.") }

            // Even a cancelled or partial transfer may have changed the destination.
            defer {
                for pane in [self.left, self.right] where pane.endpoint == target { pane.refresh() }
            }
            let replacements = Set(preview.changes.filter { $0.kind == .replace }.map(\.path))
            self.transferStarted = true
            let result = try await command.run { lines, isError in
                var bytes: Int64?
                let messages = isError ? lines : lines.compactMap { line -> String? in
                    if !line.hasPrefix("PS|"), let value = RsyncProgress.bytes(in: line) {
                        bytes = max(value, bytes ?? 0)
                        return nil
                    }
                    guard let change = try? FileChange(line[...]) else { return line }
                    let kind = change.kind == .add && replacements.contains(change.path) ? .replace : change.kind
                    return "\(kind.rawValue)  \(change.displayPath)"
                }
                await self.receive(messages, isError: isError, bytes: bytes)
            }
            self.progress = nil
            switch result.status {
            case 0:
                self.activity = .finishing
                do {
                    try await transfer.finish()
                    if undo == nil, !self.keepSelection, !Task.isCancelled,
                       case .selection = preview.plan.scope,
                       self.source.revision == (preview.plan.direction == .leftToRight ? approved.leftRevision : approved.rightRevision) {
                        self.source.clearAfterSync()
                    }
                    self.status = undo == nil ? "Sync completed" : "Last sync undone"
                    self.log.append("✓ \(self.status)")
                } catch {
                    self.status = undo == nil ? "Sync completed • Manual recovery only" : "Check restored files"
                    self.log.append("⚠ \(self.status) • \(error.localizedDescription)", isError: true)
                    self.log.append("Choose Sync → Show Recovery Files to inspect the saved items.")
                }
            case 23, 24:
                self.status = undo == nil ? "Partial sync • Some items weren't transferred" : "Partial undo • Check restored files"
                self.log.append("Choose Sync → Show Recovery Files to inspect the saved items.")
                self.log.append("⚠ \(self.status) (exit \(result.status))", isError: true)
            default:
                throw UserError("rsync stopped with exit status \(result.status). See the log for details.")
            }
        }
    }

    private func requireCurrent(_ leftID: UUID, _ rightID: UUID, undo: Bool = false) throws {
        guard undo || (left.isReady && right.isReady), left.revision == leftID, right.revision == rightID else {
            throw UserError("A folder or selection changed. Review a new preview before syncing.")
        }
    }

    private func receive(_ lines: [String], isError: Bool, bytes: Int64?) {
        if !lines.isEmpty { log.append(lines, isError: isError) }
        if !isError { progress?.update(bytes: bytes, item: lines.last) }
    }

    func previewFile(_ item: FileItem, on side: Side) {
        let pane = browser(side)
        guard !locked, pane.isReady, !item.isDirectory, pane.visibleItems.contains(item) else { return }
        filePreview = FilePreview(item: item, side: side, endpoint: pane.endpoint, sparseFiles: sparseFiles)
    }

    func dismissFilePreview() { filePreview = nil }

    func requestDeletion(_ item: FileItem, on side: Side) {
        let pane = browser(side)
        guard !locked, pane.isReady, pane.visibleItems.contains(item) else { return }
        let revision = pane.revision, endpoint = pane.endpoint
        launch(.inspecting) {
            let request = try await Deletion(item: item, on: side, endpoint: endpoint, revision: revision)
            guard pane.revision == revision else { throw UserError("The folder changed. Select the item again.") }
            self.deletion = request
        }
    }

    func dismissDeletion() { deletion = nil }

    func remove(_ request: Deletion) {
        guard !isWorking, deletion?.id == request.id else { return }
        deletion = nil
        let pane = browser(request.side)
        launch(.deleting) {
            guard pane.isReady, pane.revision == request.revision, pane.endpoint == request.endpoint else {
                throw UserError("The folder changed. Select the item again.")
            }
            defer { pane.refresh() }
            try await request.perform()
            self.status = request.endpoint.host == nil ? "Moved to Trash" : "Deleted from remote host"
        }
    }

    private func launch(_ activity: Activity, operation: @escaping @MainActor () async throws -> Void) {
        self.activity = activity
        started = Date()
        transferStarted = false
        job = Task {
            defer {
                self.progress = nil
                self.activity = .idle
                job = nil
            }
            do {
                try await operation()
            } catch is CancellationError {
                if activity == .previewing { status = "Preview cancelled" }
                else if transferStarted { status = "Sync cancelled • Check for partial changes" }
                else { status = "Cancelled before transfer • Destination unchanged" }
                log.append(status, isError: true)
                if transferStarted {
                    log.append("Check the destination and choose Sync → Show Recovery Files if needed.", isError: true)
                }
            } catch {
                status = activity == .saving && !transferStarted ? "Sync stopped before transfer" : "Operation failed"
                self.error = error.localizedDescription
                log.append("✗ \(error.localizedDescription)", isError: true)
                if transferStarted { log.append("Check the destination and inspect Sync → Show Recovery Files.") }
            }
        }
    }

    func cancel() {
        guard activity.canCancel else { return }
        activity = .stopping
        job?.cancel()
    }

    func stop() {
        job?.cancel()
        left.stop()
        right.stop()
    }
}
