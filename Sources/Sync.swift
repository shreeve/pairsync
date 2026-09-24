import Foundation
import SwiftUI

// MARK: - SyncMode

enum SyncMode: String, CaseIterable {
    case force = "Force"
    case slurp = "Slurp"

    var description: String {
        switch self {
        case .force: return "Mirror source → destination (deletes extra files)"
        case .slurp: return "Copy new/changed files (preserves destination)"
        }
    }

    var icon: String {
        switch self {
        case .force: return "arrow.triangle.2.circlepath"
        case .slurp: return "square.and.arrow.down"
        }
    }

    var rsyncFlags: [String] {
        switch self {
        case .force: return ["-haz", "--info=name,del", "--delete", "--force-delete"]
        case .slurp: return ["-haz", "--info=name"]
        }
    }
}

enum SyncDirection {
    case leftToRight, rightToLeft
}

struct SyncLog: Identifiable {
    let id = UUID()
    let timestamp: Date
    let message: String
    let isError: Bool

    var formattedTime: String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f.string(from: timestamp)
    }
}

// MARK: - SyncManager

@MainActor
class SyncManager: ObservableObject {
    @Published var leftSyncPath: String = ""      // Can be local path or user@host:/path
    @Published var rightSyncPath: String = ""     // Can be local path or user@host:/path
    @Published var selectedFilePaths: [String] = []  // Selected file paths (can include remote prefix)
    @Published var isSyncing = false
    @Published var syncProgress = ""
    @Published var syncLogs: [SyncLog] = []
    @Published var showingLog = false
    @Published var lastSyncDirection: SyncDirection?  // Track direction for refresh
    var remoteRsyncPath: String?  // Path to rsync on remote machine

    private var syncTask: Process?

    func sync(mode: SyncMode, direction: SyncDirection) {
        guard !isSyncing else { return }

        // Track direction for post-sync refresh
        lastSyncDirection = direction

        // If specific files are selected, sync them individually
        if !selectedFilePaths.isEmpty {
            addLog("Syncing \(selectedFilePaths.count) selected item(s)")
            syncSelectedFiles(mode: mode, direction: direction)
            return
        }

        addLog("No files selected - syncing entire directory")

        // Otherwise sync the entire directory
        let source: String
        let destination: String

        if direction == .leftToRight {
            guard !leftSyncPath.isEmpty else { addLog("No source selected", isError: true); return }
            guard !rightSyncPath.isEmpty else { addLog("No destination selected", isError: true); return }
            source = leftSyncPath.hasSuffix("/") ? leftSyncPath : leftSyncPath + "/"
            destination = rightSyncPath.hasSuffix("/") ? rightSyncPath : rightSyncPath + "/"
        } else {
            guard !rightSyncPath.isEmpty else { addLog("No source selected", isError: true); return }
            guard !leftSyncPath.isEmpty else { addLog("No destination selected", isError: true); return }
            source = rightSyncPath.hasSuffix("/") ? rightSyncPath : rightSyncPath + "/"
            destination = leftSyncPath.hasSuffix("/") ? leftSyncPath : leftSyncPath + "/"
        }

        executeRsync(sources: [source], destination: destination, mode: mode)
    }

    private func syncSelectedFiles(mode: SyncMode, direction: SyncDirection) {
        let destination: String

        if direction == .leftToRight {
            guard !rightSyncPath.isEmpty else { addLog("No destination selected", isError: true); return }
            destination = rightSyncPath.hasSuffix("/") ? rightSyncPath : rightSyncPath + "/"
        } else {
            guard !leftSyncPath.isEmpty else { addLog("No destination selected", isError: true); return }
            destination = leftSyncPath.hasSuffix("/") ? leftSyncPath : leftSyncPath + "/"
        }

        // For selected items, do NOT add trailing slash - we want to sync the item itself
        // (trailing slash would sync the contents, not the folder)
        executeRsync(sources: selectedFilePaths, destination: destination, mode: mode)
    }

    private func executeRsync(sources: [String], destination: String, mode: SyncMode) {
        isSyncing = true
        syncProgress = "Starting \(mode.rawValue) sync..."
        showingLog = true

        addLog("Starting \(mode.rawValue) sync")
        if sources.count == 1 {
            addLog("Source: \(sources[0])")
        } else {
            addLog("Sources: \(sources.count) items")
            for src in sources {
                addLog("  • \(URL(fileURLWithPath: src).lastPathComponent)")
            }
        }
        addLog("Destination: \(destination)")
        addLog("───")

        let process = Process()
        // Prefer Homebrew rsync (full-featured) over macOS openrsync
        // Check both Apple Silicon (/opt/homebrew) and Intel (/usr/local) paths
        let rsyncPath: String
        if FileManager.default.fileExists(atPath: "/opt/homebrew/bin/rsync") {
            rsyncPath = "/opt/homebrew/bin/rsync"
        } else if FileManager.default.fileExists(atPath: "/usr/local/bin/rsync") {
            rsyncPath = "/usr/local/bin/rsync"
        } else {
            rsyncPath = "/usr/bin/rsync"
        }
        process.executableURL = URL(fileURLWithPath: rsyncPath)

        // Check if this is a remote sync (source or destination contains @)
        let isRemoteSync = sources.contains { $0.contains("@") } || destination.contains("@")

        var arguments = mode.rsyncFlags
        if isRemoteSync, let remotePath = remoteRsyncPath {
            arguments.append("--rsync-path=\(remotePath)")
            addLog("Using local: \(rsyncPath)")
            addLog("Using remote: \(remotePath)")
        } else {
            addLog("Using: \(rsyncPath)")
        }
        arguments.append(contentsOf: sources)
        arguments.append(destination)

        process.arguments = arguments

        let pipe = Pipe()
        let errorPipe = Pipe()
        process.standardOutput = pipe
        process.standardError = errorPipe

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if let output = String(data: data, encoding: .utf8), !output.isEmpty {
                Task { @MainActor in
                    for line in output.components(separatedBy: .newlines) where !line.isEmpty {
                        self?.addLog(line)
                        self?.syncProgress = line
                    }
                }
            }
        }

        errorPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if let output = String(data: data, encoding: .utf8), !output.isEmpty {
                Task { @MainActor in
                    for line in output.components(separatedBy: .newlines) where !line.isEmpty {
                        self?.addLog(line, isError: true)
                    }
                }
            }
        }

        process.terminationHandler = { [weak self] proc in
            Task { @MainActor in
                self?.isSyncing = false
                pipe.fileHandleForReading.readabilityHandler = nil
                errorPipe.fileHandleForReading.readabilityHandler = nil

                self?.addLog("───")
                if proc.terminationStatus == 0 {
                    self?.addLog("✓ Sync completed successfully")
                    self?.syncProgress = "Sync completed"
                    // Notify to refresh destination pane
                    NotificationCenter.default.post(name: .syncCompleted, object: self?.lastSyncDirection)
                } else {
                    self?.addLog("✗ Sync failed (exit: \(proc.terminationStatus))", isError: true)
                    self?.syncProgress = "Sync failed"
                }
            }
        }

        syncTask = process
        do { try process.run() }
        catch { isSyncing = false; addLog("Failed: \(error)", isError: true) }
    }

    func cancelSync() {
        syncTask?.terminate()
        isSyncing = false
        addLog("Sync cancelled", isError: true)
    }

    func clearLogs() { syncLogs.removeAll() }

    func addLog(_ message: String, isError: Bool = false) {
        syncLogs.append(SyncLog(timestamp: Date(), message: message, isError: isError))
    }
}
