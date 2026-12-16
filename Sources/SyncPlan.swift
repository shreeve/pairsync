import Foundation

enum SyncMode: String, CaseIterable, Sendable {
    case force = "Force"
    case slurp = "Slurp"

    var description: String {
        switch self {
        case .force: "Mirror the chosen items. Delete extra files in mirrored folders."
        case .slurp: "Update matching paths and keep unrelated destination files."
        }
    }

    var icon: String { self == .force ? "arrow.triangle.2.circlepath" : "square.and.arrow.down" }
    var rsyncFlags: [String] {
        self == .force ? ["-haz", "--delete", "--force"] : ["-haz"]
    }
}

enum SyncDirection: CaseIterable, Sendable {
    case leftToRight, rightToLeft

    var arrow: String { self == .leftToRight ? "→" : "←" }
    var label: String { self == .leftToRight ? "Left to right" : "Right to left" }
}

struct SyncEndpoint: Equatable, Sendable {
    let host: RemoteHost?
    let dir: String

    init(host: RemoteHost? = nil, dir: String) {
        self.host = host
        self.dir = dir
    }

    var label: String { "\(host?.name ?? "This Mac"):\(dir)" }
    var rsyncPath: String { host?.rsyncTarget ?? dir.withSlash }
    var isLocal: Bool { host?.isThisMac ?? true }
}

enum SyncScope: Equatable, Sendable {
    case folder
    case selection([String])
    /// Exact relative paths, including parents, from a reviewed sync.
    case recovery([String])

    var label: String {
        switch self {
        case .folder: "Entire folder"
        case .selection(let names): names.count == 1 ? "1 selected item" : "\(names.count.formatted()) selected items"
        case .recovery: "Affected paths only"
        }
    }
}

/// A validated request owns both endpoints and the exact scope. No later operation
/// needs to consult a live pane to determine which paths to pass to rsync.
struct SyncPlan: Equatable, Sendable {
    let source: SyncEndpoint
    let destination: SyncEndpoint
    let mode: SyncMode
    let direction: SyncDirection
    let scope: SyncScope
    let checksum: Bool
    let sparseFiles: Bool

    init(from source: SyncEndpoint, to destination: SyncEndpoint, mode: SyncMode, scope: SyncScope,
         direction: SyncDirection = .leftToRight, checksum: Bool = false, sparseFiles: Bool = true) throws {
        guard source.host == nil || destination.host == nil else {
            throw UserError("rsync can't copy between two remote hosts. Switch one pane to a local folder.")
        }
        guard source.dir.isAbsoluteFolder, destination.dir.isAbsoluteFolder else {
            throw UserError("Choose two folders with absolute paths.")
        }
        switch scope {
        case .folder:
            if mode == .force && destination.dir == "/" {
                throw UserError("Can't mirror an entire folder to the filesystem root.")
            }
        case .selection(let names):
            guard !names.isEmpty, names.allSatisfy(\.isItemName), Set(names).count == names.count else {
                throw UserError("The selection is invalid. Refresh the source and select the items again.")
            }
        case .recovery(let paths):
            guard paths.allSatisfy(\.isRelativeItemPath), mode != .force || destination.dir != "/" else {
                throw UserError("Invalid recovery paths. Inspect the saved files in Finder.")
            }
        }
        self.source = source
        self.destination = destination
        self.mode = mode
        self.direction = direction
        self.scope = scope
        self.checksum = checksum
        self.sparseFiles = sparseFiles
    }

    var isUndo: Bool {
        if case .recovery = scope { return mode == .force }
        return false
    }

    var title: String { isUndo ? "Undo Last Sync" : "\(mode.rawValue) \(direction.arrow) \(scope.label)" }

    /// The preview and transfer use the same manifest, comparison and deletion scope.
    func command(dryRun: Bool, deletionLimit: Int = 0, folders: FolderPair? = nil,
                 reportProgress: Bool = false,
                 beforeTransfer: (@Sendable () throws -> Void)? = nil) -> Command {
        var args = mode.rsyncFlags + ["--itemize-changes", "--out-format=PS|%i|%l|%M|%n"]
        if checksum { args.append("--checksum") }
        if sparseFiles { args.append("-S") }
        if dryRun {
            // -ii also reports unchanged entries. One can collide with a new
            // or deleted entry when the two volumes have different case rules.
            args += ["--dry-run", "--itemize-changes"]
        } else {
            if reportProgress { args += RsyncProgress.options }
            if mode == .force { args.append("--max-delete=\(deletionLimit)") }
        }
        let remote = source.host != nil ? source : destination
        if let host = remote.host { args += host.rsyncOptions(in: remote.dir, matching: folders?.remoteID) }
        var input: Data?
        switch scope {
        case .folder:
            break
        case .selection(let names):
            // --files-from changes -a's recursion default. Prefix ./ to protect
            // leading # and ; from comment parsing. Don't sync the parent metadata.
            args += ["-r", "--no-relative", "--from0", "--files-from=-"]
            input = names.lazy.map { "./" + $0 }.nulDelimited
        case .recovery(let paths):
            // Only listed names may travel in either direction. Exclusion also
            // protects every unlisted item from --delete during an undo.
            args += ["--from0", "--include-from=-", "--exclude=*"]
            input = paths.lazy.map(\.rsyncInclusionRule).nulDelimited
        }
        args += [source.rsyncPath, destination.rsyncPath]
        return Command(rsyncTool, args, input: input) {
            // Recheck after preparing stdin, immediately before spawning rsync.
            try folders?.checkLocalFolders(of: self)
            try beforeTransfer?()
        }
    }
}

enum RsyncBinary: String, Sendable {
    case homebrew = "/opt/homebrew/bin/rsync"
    case macports = "/opt/local/bin/rsync"
    case system = "/usr/bin/rsync"
}

let rsyncTool = [RsyncBinary.homebrew, .macports].map(\.rawValue)
    .first(where: FileManager.default.isExecutableFile) ?? RsyncBinary.system.rawValue

func requireRsync() throws {
    guard rsyncTool != "/usr/bin/rsync" else {
        throw UserError("PairSync requires rsync 3. Install it with Homebrew (brew install rsync) or MacPorts.")
    }
}
