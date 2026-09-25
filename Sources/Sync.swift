import AppKit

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
        case .force: return ["-haz", "--info=name,del", "--delete", "--force"]
        case .slurp: return ["-haz", "--info=name"]
        }
    }

    var command: String { (["rsync"] + rsyncFlags).joined(separator: " ") }
}

enum SyncDirection {
    case leftToRight, rightToLeft

    var arrow: String { self == .leftToRight ? "→" : "←" }
}

// MARK: - rsync arguments

/// A folder on this Mac (`host == nil`) or on a remote host.
struct SyncEndpoint {
    var host: RemoteHost?
    var dir: String

    /// `path` as rsync names it: `host:path` when remote.
    func rsyncPath(_ path: String) -> String { host.map { $0.rsyncPath(path) } ?? path }
}

/// rsync arguments that copy `items` (paths inside `source.dir`) into `destination.dir`,
/// or the whole folder's contents when `items` is empty. Throws a user-facing error for
/// requests rsync can't do and for local folders that overlap harmfully: copying a folder
/// into itself, or Force into a parent, whose --delete would remove the source.
func rsyncArguments(mode: SyncMode, from source: SyncEndpoint, items: [String],
                    to destination: SyncEndpoint, dryRun: Bool = false) throws -> [String] {
    if source.host != nil && destination.host != nil {
        throw UserError("rsync can't copy between two remote hosts. Switch one pane to a local folder.")
    }
    if source.host == nil && destination.host == nil {
        let src = resolved(source.dir), dest = resolved(destination.dir)
        if items.isEmpty {
            if isWithin(dest, src) {
                throw UserError("The destination is the source folder or inside it, so syncing would copy the folder into itself.")
            }
            if mode == .force && isWithin(src, dest) {
                throw UserError("The source folder is inside the destination, so Force would delete it along with everything else not in the source.")
            }
        } else if src == dest {
            throw UserError("The source and destination are the same folder.")
        } else if let item = items.first(where: { isWithin(dest, resolved($0)) }) {
            throw UserError("Can't copy \"\((item as NSString).lastPathComponent)\" into itself.")
        } else if mode == .force,
                  let item = items.first(where: { isWithin(src, withSlash(dest) + ($0 as NSString).lastPathComponent) }) {
            // e.g. /code/app/app into /code: its copy would land on /code/app, and --delete would empty it.
            throw UserError("Forcing \"\((item as NSString).lastPathComponent)\" here would replace the folder it comes from and delete its contents.")
        }
    }

    var arguments = mode.rsyncFlags
    if dryRun { arguments.append("--dry-run") }
    if let host = source.host ?? destination.host {
        arguments += ["-e", SSH.rsh]
        if let rsync = host.rsyncPath { arguments.append("--rsync-path=\(rsync)") }
    }
    // A trailing slash copies a folder's contents; none copies the item itself.
    let sources = items.isEmpty ? [withSlash(source.dir)] : items
    return arguments + sources.map(source.rsyncPath) + [destination.rsyncPath(withSlash(destination.dir))]
}

/// rsync 3.x from Homebrew or MacPorts. The system's /usr/bin/rsync (openrsync, or 2.6.9
/// before macOS 15) lacks --info, so it is only a last resort.
let rsyncTool = ["/opt/homebrew/bin/rsync", "/usr/local/bin/rsync", "/opt/local/bin/rsync"]
    .first(where: FileManager.default.isExecutableFile) ?? "/usr/bin/rsync"

private func resolved(_ path: String) -> String { URL(fileURLWithPath: path).resolvingSymlinksInPath().path }
private func withSlash(_ path: String) -> String { path.hasSuffix("/") ? path : path + "/" }
private func isWithin(_ path: String, _ dir: String) -> Bool {
    path == dir || path.hasPrefix(withSlash(dir))
}

// MARK: - SyncManager

struct SyncLog: Identifiable {
    let id = UUID()
    let time: String
    let message: String
    let isError: Bool
}

/// Runs one rsync at a time and keeps its log.
@MainActor
final class SyncManager: ObservableObject {
    @Published private(set) var isSyncing = false
    @Published private(set) var progress = ""
    @Published private(set) var logs: [SyncLog] = []
    @Published var showingLog = false

    private var process: Process?
    private var cancelled = false

    init() {
        // Don't leave rsync running unattended after quitting.
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.process?.terminate() }
        }
    }

    /// Keeps a huge transfer from growing the log (and every redraw) without bound.
    private static let maxLogLines = 10_000

    private static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    /// Runs rsync, streaming its output into the log. `onFinish` gets whether it succeeded;
    /// it runs even after a failure, which may still have changed the destination.
    func run(_ arguments: [String], title: String, onFinish: @escaping (Bool) -> Void) {
        guard !isSyncing else { return }
        showingLog = true
        log("───")
        log(title)
        log("$ " + ([rsyncTool] + arguments).map(shellWord).joined(separator: " "))
        if rsyncTool == "/usr/bin/rsync" {
            log("rsync 3 not found; these options need it: brew install rsync", isError: true)
        }

        _ = childProcessSetup
        let process = Process()
        process.executableURL = URL(fileURLWithPath: rsyncTool)
        process.arguments = arguments
        let out = Pipe(), err = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = out
        process.standardError = err
        let exit = process.exitStatus()
        do {
            try process.run()
        } catch {
            log("Couldn't start rsync: \(error.localizedDescription)", isError: true)
            return
        }
        self.process = process
        isSyncing = true
        cancelled = false
        progress = title

        Task {
            async let stdout: Void = stream(out, isError: false)
            async let stderr: Void = stream(err, isError: true)
            _ = await (stdout, stderr)
            finish(status: await exit.value, onFinish: onFinish)
        }
    }

    func cancel() {
        guard let process, process.isRunning else { return }
        cancelled = true
        process.terminate()
    }

    func clearLogs() { logs.removeAll() }

    func log(_ message: String, isError: Bool = false) {
        logs.append(SyncLog(time: Self.clock.string(from: Date()), message: message, isError: isError))
        if logs.count > Self.maxLogLines { logs.removeFirst(Self.maxLogLines / 10) }
    }

    /// Logs `pipe` until EOF. A background thread reads it (FileHandle.bytes stalls once a
    /// pipe fills) and delivers complete lines in batches, split before decoding so a
    /// multi-byte character is never cut in half.
    private func stream(_ pipe: Pipe, isError: Bool) async {
        let batches = AsyncStream<[String]> { batches in
            DispatchQueue.global().async {
                let handle = pipe.fileHandleForReading
                var pending = Data()
                while case let chunk = handle.availableData, !chunk.isEmpty {
                    pending.append(chunk)
                    guard let end = pending.lastIndex(of: UInt8(ascii: "\n")) else { continue }
                    batches.yield(String(decoding: pending[..<end], as: UTF8.self).components(separatedBy: "\n"))
                    pending.removeSubrange(...end)
                }
                if !pending.isEmpty { batches.yield([String(decoding: pending, as: UTF8.self)]) }
                batches.finish()
            }
        }
        for await lines in batches {
            for line in lines where !line.isEmpty { log(line, isError: isError) }
            if !isError, let last = lines.last(where: { !$0.isEmpty }) { progress = last }
        }
    }

    private func finish(status: Int32, onFinish: (Bool) -> Void) {
        process = nil
        isSyncing = false
        if cancelled {
            log("✗ Sync cancelled", isError: true)
            progress = "Sync cancelled"
        } else if status == 0 {
            log("✓ Sync completed successfully")
            progress = "Sync completed"
        } else if status == 23 || status == 24 {
            log("⚠ Sync finished, but some files were not transferred (exit: \(status)); see above", isError: true)
            progress = "Sync finished with errors"
        } else {
            log("✗ Sync failed (exit: \(status))", isError: true)
            progress = "Sync failed"
        }
        onFinish(status == 0 && !cancelled)
    }
}

/// Quotes `s` for a shell only when needed, so logged commands can be pasted into Terminal.
private func shellWord(_ s: String) -> String {
    s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_./:=@,+%".contains($0)) } ? s : shellQuote(s)
}
