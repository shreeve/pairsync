import Foundation
import SwiftUI

// MARK: - FileBrowserViewModel

enum ConnectionMode: Equatable {
    case local
    case remote(host: String)

    var isRemote: Bool {
        if case .remote = self { return true }
        return false
    }

    var host: String? {
        if case .remote(let h) = self { return h }
        return nil
    }
}

enum ConnectionStatus: Equatable {
    case disconnected
    case connecting
    case connected
    case failed(String)

    var isConnected: Bool { self == .connected }
}

@MainActor
class FileBrowserViewModel: ObservableObject {
    @Published var currentPath: URL?
    @Published var remotePath: String = ""
    @Published var items: [FileItem] = []
    @Published var selectedItems: Set<UUID> = []
    @Published var isLoading = false
    @Published var breadcrumbs: [URL] = []

    // Remote connection
    @Published var mode: ConnectionMode = .local
    @Published var connectionStatus: ConnectionStatus = .disconnected
    @Published var remoteHost: String = ""

    private nonisolated let fileManager = FileSystemManager.shared
    private var remoteFileManager: RemoteFileSystemManager?

    /// The rsync path detected on the remote machine (if connected)
    var remoteRsyncPath: String? {
        remoteFileManager?.remoteRsyncPath
    }

    init(initialPath: URL? = nil) {
        if let path = initialPath { navigateTo(path) }
    }

    // MARK: - Connection Management

    func connect(to host: String) {
        guard !host.isEmpty else { return }

        connectionStatus = .connecting
        remoteFileManager = RemoteFileSystemManager(host: host)

        Task {
            let success = await remoteFileManager!.testConnection()
            if success {
                mode = .remote(host: host)
                connectionStatus = .connected

                // Detect rsync path on remote machine
                if let rsyncPath = await remoteFileManager!.detectRsyncPath() {
                    print("Remote rsync detected: \(rsyncPath)")
                } else {
                    print("Warning: No compatible rsync found on remote (need rsync 3.x)")
                }

                // Navigate to home directory
                if let home = await remoteFileManager!.getHomeDirectory() {
                    remotePath = home
                    await loadRemoteDirectory(home)
                } else {
                    remotePath = "/"
                    await loadRemoteDirectory("/")
                }
            } else {
                connectionStatus = .failed("Connection failed. Check SSH key auth.")
                remoteFileManager = nil
            }
        }
    }

    func disconnect() {
        mode = .local
        connectionStatus = .disconnected
        remoteFileManager = nil
        remotePath = ""
        items = []
        breadcrumbs = []
        selectedItems.removeAll()

        // Return to local home
        navigateTo(FileManager.default.homeDirectoryForCurrentUser)
    }

    // MARK: - Navigation

    func navigateTo(_ url: URL) {
        if case .remote = mode {
            Task { await loadRemoteDirectory(url.path) }
        } else {
            loadLocalDirectory(url)
        }
    }

    func navigateToRemotePath(_ path: String) {
        Task { await loadRemoteDirectory(path) }
    }

    private func loadLocalDirectory(_ url: URL) {
        isLoading = true
        currentPath = url
        updateBreadcrumbs()

        let fm = fileManager
        Task.detached {
            let items = fm.loadDirectory(at: url)
            await MainActor.run {
                self.items = items
                self.isLoading = false
                self.selectedItems.removeAll()
            }
        }
    }

    private func loadRemoteDirectory(_ path: String) async {
        guard let rfm = remoteFileManager else { return }

        isLoading = true
        remotePath = path
        currentPath = URL(fileURLWithPath: path)
        updateBreadcrumbs()
        selectedItems.removeAll()

        let loadedItems = await rfm.loadDirectory(at: path)
        items = loadedItems
        isLoading = false
    }

    func refresh() {
        if case .remote = mode {
            Task { await loadRemoteDirectory(remotePath) }
        } else if let path = currentPath {
            navigateTo(path)
        }
    }

    func deleteItem(_ item: FileItem) {
        if case .remote(let host) = mode {
            // Delete remote file via SSH
            deleteRemoteItem(host: host, path: item.url.path)
        } else {
            // Delete local file
            deleteLocalItem(at: item.url)
        }
    }

    private func deleteLocalItem(at url: URL) {
        Task.detached { [weak self] in
            do {
                try FileManager.default.removeItem(at: url)
                await MainActor.run {
                    self?.refresh()
                }
            } catch {
                await MainActor.run {
                    print("Delete failed: \(error.localizedDescription)")
                }
            }
        }
    }

    private func deleteRemoteItem(host: String, path: String) {
        Task.detached { [weak self] in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
            // Pass the full command as a single argument - SSH will execute it on the remote
            let escapedPath = path.replacingOccurrences(of: "'", with: "'\\''")
            process.arguments = [host, "rm -rf '\(escapedPath)'"]

            let errorPipe = Pipe()
            process.standardError = errorPipe

            do {
                try process.run()
                process.waitUntilExit()

                let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
                let errorOutput = String(data: errorData, encoding: .utf8) ?? ""

                await MainActor.run {
                    if process.terminationStatus == 0 {
                        self?.refresh()
                    } else {
                        print("Remote delete failed (\(path)): \(errorOutput)")
                    }
                }
            } catch {
                await MainActor.run {
                    print("Remote delete error: \(error.localizedDescription)")
                }
            }
        }
    }

    func navigateUp() {
        if case .remote = mode {
            let parent = (remotePath as NSString).deletingLastPathComponent
            Task { await loadRemoteDirectory(parent) }
        } else if let c = currentPath {
            navigateTo(c.deletingLastPathComponent())
        }
    }

    func navigateToHome() {
        if case .remote = mode {
            Task {
                if let home = await remoteFileManager?.getHomeDirectory() {
                    await loadRemoteDirectory(home)
                }
            }
        } else {
            navigateTo(FileManager.default.homeDirectoryForCurrentUser)
        }
    }

    func selectDirectory() {
        // Only works for local mode
        guard case .local = mode else { return }

        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "Select"
        if let currentPath { panel.directoryURL = currentPath }
        if panel.runModal() == .OK, let url = panel.url { navigateTo(url) }
    }

    private func updateBreadcrumbs() {
        if case .remote = mode {
            // Remote breadcrumbs from path string
            var crumbs: [URL] = []
            var path = remotePath
            while path != "/" && !path.isEmpty {
                crumbs.insert(URL(fileURLWithPath: path), at: 0)
                path = (path as NSString).deletingLastPathComponent
            }
            crumbs.insert(URL(fileURLWithPath: "/"), at: 0)
            breadcrumbs = crumbs
        } else {
            guard let current = currentPath else { breadcrumbs = []; return }
            var crumbs: [URL] = []
            var url = current
            let home = FileManager.default.homeDirectoryForCurrentUser
            while url.path != "/" {
                crumbs.insert(url, at: 0)
                if url == home { break }
                url = url.deletingLastPathComponent()
            }
            if crumbs.first?.path != "/" && current.path.hasPrefix("/") {
                crumbs.insert(URL(fileURLWithPath: "/"), at: 0)
            }
            breadcrumbs = crumbs
        }
    }

    // MARK: - Path for Sync

    var syncPath: String {
        if case .remote(let host) = mode {
            return "\(host):\(remotePath)"
        }
        return currentPath?.path ?? ""
    }
}
