import AppKit
import Foundation

/// One pane: where it's browsing (a local folder or one on a remote host), what's there,
/// and what's selected.
@MainActor
final class FileBrowserViewModel: ObservableObject {
    /// The host this pane browses, or nil for this Mac.
    @Published private(set) var remote: RemoteHost?
    @Published private(set) var path = ""
    @Published private(set) var items: [FileItem] = []
    @Published private(set) var isLoading = false
    /// Why `path` couldn't be listed.
    @Published private(set) var loadError: String?
    /// Paths of selected items.
    @Published var selection: Set<String> = []

    @Published var hostInput = ""
    @Published private(set) var isConnecting = false
    @Published var connectError: String?
    /// A failed delete, shown as an alert.
    @Published var actionError: String?

    private var remoteHome = "/"
    private var localPath = NSHomeDirectory()
    private var loadTask: Task<Void, Never>?
    private var connectTask: Task<Void, Never>?

    init(path: String = NSHomeDirectory()) {
        open(path)
    }

    var home: String { remote == nil ? NSHomeDirectory() : remoteHome }
    var endpoint: SyncEndpoint { SyncEndpoint(host: remote, dir: path) }
    var selectedItems: [FileItem] { items.filter { selection.contains($0.id) } }

    /// Folders from "/" down to `path`, with the home folder shown as "~".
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

    // MARK: - Navigation

    /// Lists `dir`. A newer call supersedes one still loading.
    func open(_ dir: String) {
        if dir != path { selection = [] }
        path = dir
        isLoading = true
        loadError = nil
        let remote = remote
        loadTask?.cancel()
        loadTask = Task {
            let result: Result<[FileItem], Error>
            do {
                let listed = if let remote { try await remote.list(dir) } else { try await listLocal(dir) }
                result = .success(listed)
            } catch {
                result = .failure(error)
            }
            guard !Task.isCancelled else { return }
            isLoading = false
            switch result {
            case .success(let listed):
                items = listed
                selection.formIntersection(listed.map(\.id))
            case .failure(let error):
                items = []
                selection = []
                loadError = error.localizedDescription
            }
        }
    }

    func refresh() { open(path) }
    func goUp() { open((path as NSString).deletingLastPathComponent) }
    func goHome() { open(home) }

    func chooseLocalFolder() {
        guard remote == nil else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Select"
        panel.directoryURL = URL(fileURLWithPath: path)
        if panel.runModal() == .OK, let url = panel.url { open(url.path) }
    }

    // MARK: - Remote connection

    func connect() {
        guard !isConnecting else { return }
        guard var host = RemoteHost(hostInput.trimmingCharacters(in: .whitespaces)) else {
            connectError = "Enter user@host or an ssh config alias"
            return
        }
        isConnecting = true
        connectError = nil
        connectTask = Task {
            do {
                let home = try await host.connect()
                guard !Task.isCancelled else { return }
                isConnecting = false
                localPath = path
                remoteHome = home
                remote = host
                selection = []
                open(home)
            } catch {
                guard !Task.isCancelled else { return }
                isConnecting = false
                connectError = error.localizedDescription
            }
        }
    }

    func cancelConnect() {
        connectTask?.cancel()
        isConnecting = false
    }

    /// Returns to the local folder this pane showed before connecting.
    func disconnect() {
        remote = nil
        connectError = nil
        selection = []
        open(localPath)
    }

    // MARK: - Delete

    /// Local items go to the Trash. Remote items are deleted for good (`rm -rf`).
    func delete(_ item: FileItem) {
        let remote = remote
        Task {
            do {
                if let remote {
                    try await remote.remove(item.path)
                } else {
                    try FileManager.default.trashItem(at: URL(fileURLWithPath: item.path), resultingItemURL: nil)
                }
                refresh()
            } catch {
                actionError = "Couldn't delete \"\(item.name)\": \(error.localizedDescription)"
            }
        }
    }
}
