import Foundation
import Observation

/// A listing and its selection always belong to one endpoint. Each navigation
/// invalidates outstanding actions before the first asynchronous operation.
@MainActor @Observable
final class FileBrowserViewModel {
    private(set) var endpoint: SyncEndpoint
    private(set) var items: [FileItem] = []
    private(set) var visibleItems: [FileItem] = []
    private(set) var selection: Set<String> = []
    private(set) var selectionNeedsReview = false
    private(set) var revision = UUID()
    private(set) var isLoading = false
    private(set) var loadError: String?
    private(set) var isConnecting = false
    private(set) var editingConnection = false
    private(set) var connectError: SSHConnectionIssue?
    var hostInput = "" {
        didSet { if oldValue != hostInput { connectError = nil } }
    }

    private var showHidden: Bool
    private var remoteHome = "/"
    private var localPath: String
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var connectTask: Task<Void, Never>?
    @ObservationIgnored private var anchor: Int?
    @ObservationIgnored private var selectionBeforeRange: Set<String>?

    init(path: String = NSHomeDirectory(), showHidden: Bool = false) {
        endpoint = SyncEndpoint(dir: path)
        localPath = path
        self.showHidden = showHidden
        refresh()
    }

    var remote: RemoteHost? { endpoint.host }
    var path: String { endpoint.dir }
    var home: String { remote == nil ? NSHomeDirectory() : remoteHome }
    var isReady: Bool { !isLoading && !editingConnection && loadError == nil }
    var hiddenCount: Int { items.count - visibleItems.count }

    var breadcrumbs: [(name: String, path: String)] {
        var crumbs: [(name: String, path: String)] = []
        var dir = path
        while dir != "/" && !dir.isEmpty {
            if dir == home { crumbs.append(("~", dir)); break }
            crumbs.append(((dir as NSString).lastPathComponent, dir))
            dir = (dir as NSString).deletingLastPathComponent
        }
        return [("/", "/")] + crumbs.reversed()
    }

    func setShowHidden(_ value: Bool) {
        showHidden = value
        updateVisibleItems()
        revision = UUID()
    }

    private func updateVisibleItems() {
        resetRange()
        visibleItems = showHidden ? items : items.filter { !$0.isHidden }
        if !selection.isEmpty {
            selection.formIntersection(visibleItems.map(\.id))
            // Losing the last selection on refresh or hiding dotfiles must not
            // silently turn a targeted transfer into a whole-folder mirror.
            selectionNeedsReview = selection.isEmpty
        }
    }

    func toggle(_ item: FileItem, at position: Int? = nil) {
        guard isReady, let index = position ?? visibleItems.firstIndex(of: item),
              visibleItems.indices.contains(index), visibleItems[index] == item else { return }
        selection.formSymmetricDifference([item.id])
        resetRange(at: index)
        selectionNeedsReview = false
        revision = UUID()
    }

    func resetRange(at index: Int? = nil) {
        anchor = index
        selectionBeforeRange = nil
    }

    /// Grow and shrink from a fixed anchor. Rebuilding from the original set
    /// keeps earlier, separate selections intact when extending additively.
    func selectRange(to index: Int, from cursor: Int, adding: Bool) {
        let start = anchor ?? cursor
        guard isReady, visibleItems.indices.contains(start), visibleItems.indices.contains(index) else { return }
        anchor = start
        if selectionBeforeRange == nil { selectionBeforeRange = selection }
        let bounds = min(start, index)...max(start, index)
        let range = visibleItems[bounds].lazy.map(\.id)
        selection = adding ? (selectionBeforeRange ?? []).union(range) : Set(range)
        selectionNeedsReview = false
        revision = UUID()
    }

    func selectAll() {
        guard isReady, !visibleItems.isEmpty else { return }
        resetRange()
        selection = Set(visibleItems.map(\.id))
        selectionNeedsReview = false
        revision = UUID()
    }

    func deselectAll() {
        resetRange()
        selection = []
        selectionNeedsReview = false
        revision = UUID()
    }

    func clearAfterSync() {
        guard !selection.isEmpty else { return }
        deselectAll()
        // An automatic reset must not widen the next preview to the entire folder.
        selectionNeedsReview = true
    }

    func scope() throws -> SyncScope {
        guard isReady else { throw UserError("Wait for the source folder to load.") }
        guard !selectionNeedsReview else {
            throw UserError("The previous selection was cleared. Select items or confirm the entire folder.")
        }
        guard !selection.isEmpty else { return .folder }
        let names = visibleItems.filter { selection.contains($0.id) }.map(\.name)
        guard names.count == selection.count else {
            throw UserError("The selection changed. Refresh and select the items again.")
        }
        return .selection(names)
    }

    // MARK: - Navigation

    func open(_ dir: String) {
        guard !editingConnection else { return }
        load(SyncEndpoint(host: remote, dir: dir))
    }

    func refresh() { open(path) }
    func goUp() { open((path as NSString).deletingLastPathComponent) }
    func goHome() { open(home) }

    private func load(_ next: SyncEndpoint) {
        loadTask?.cancel()
        resetRange()
        revision = UUID()
        if endpoint != next {
            selection = []
            selectionNeedsReview = false
            items = []
            visibleItems = []
        }
        // Refresh in place. Existing rows remain visible but are inactive
        // until the new listing is complete. Navigation still clears them.
        endpoint = next
        isLoading = true
        loadError = nil
        loadTask = Task { [weak self] in
            do {
                let listed = if let host = next.host { try await host.list(next.dir) }
                             else { try await listLocal(next.dir) }
                try Task.checkCancellation()
                guard let self else { return }
                items = listed
                updateVisibleItems()
                isLoading = false
            } catch {
                guard let self, !Task.isCancelled else { return }
                items = []
                visibleItems = []
                if !selection.isEmpty { selectionNeedsReview = true }
                selection = []
                isLoading = false
                loadError = error.localizedDescription
            }
        }
    }

    // MARK: - Connection

    func beginConnection() {
        guard remote == nil else { return }
        editingConnection = true
        revision = UUID()
    }

    func connect(ssh: SSH = SSH()) {
        guard remote == nil, !isConnecting else { return }
        beginConnection()
        guard var host = RemoteHost(hostInput.trimmingCharacters(in: .whitespaces), ssh: ssh) else {
            connectError = SSHConnectionIssue(reason: .address)
            return
        }
        isConnecting = true
        connectError = nil
        connectTask = Task { [weak self] in
            do {
                let home = try await host.connect()
                try Task.checkCancellation()
                guard let self else { return }
                isConnecting = false
                editingConnection = false
                localPath = path
                remoteHome = home
                load(SyncEndpoint(host: host, dir: home))
            } catch {
                guard let self, !Task.isCancelled else { return }
                isConnecting = false
                connectError = error as? SSHConnectionIssue
                    ?? SSHConnectionIssue(reason: .other, host: host.name, detail: error.localizedDescription)
            }
        }
    }

    func cancelConnect() {
        connectTask?.cancel()
        isConnecting = false
        editingConnection = false
        connectError = nil
    }

    func disconnect() {
        cancelConnect()
        load(SyncEndpoint(dir: localPath))
    }

    func stop() {
        loadTask?.cancel()
        cancelConnect()
    }
}
