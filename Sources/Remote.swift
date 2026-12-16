import Foundation

struct SSH: Equatable, Sendable {
    let config: String?

    init(config: String? = nil) {
        self.config = config
    }

    /// ssh never has a terminal. Share the authenticated connection across folder loads.
    var options: [String] {
        var options = config.map { ["-F", $0] } ?? []
        options += [
            "-o", "BatchMode=yes", "-o", "ConnectTimeout=10", "-o", "ServerAliveInterval=15",
            "-o", "ClearAllForwardings=yes", "-o", "UpdateHostKeys=no"
        ]
        if let dir = Self.controlDirectory {
            options += ["-o", "ControlMaster=auto", "-o", "ControlPath=\(dir)/%C", "-o", "ControlPersist=60"]
        }
        return options
    }

    /// rsync parses -e itself. Double a quote within a quoted argument.
    var rsh: String {
        (["/usr/bin/ssh"] + options).map { word in
            if !word.contains(where: { $0.isWhitespace || $0 == "'" || $0 == "\"" }) { return word }
            return "'" + word.replacingOccurrences(of: "'", with: "''") + "'"
        }.joined(separator: " ")
    }

    /// A private directory for control sockets. Socket paths are capped at 104 bytes and ssh
    /// appends 17 while creating one, so this must be short ($TMPDIR is too long). If the
    /// directory isn't ours alone, skip multiplexing rather than trust it.
    private static var controlDirectory: String? {
        let dir = "/tmp/pairsync-\(getuid())"
        let fm = FileManager.default
        try? fm.createDirectory(atPath: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        guard let attributes = try? fm.attributesOfItem(atPath: dir),
              attributes[.type] as? FileAttributeType == .typeDirectory,
              (attributes[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(),
              (attributes[.posixPermissions] as? NSNumber)?.intValue == 0o700
        else { return nil }
        return dir
    }
}

/// A connected host is a value. Plans and delete confirmations keep their own copy.
struct RemoteHost: Equatable, Sendable {
    let name: String
    let ssh: SSH
    var rsync: RsyncBinary?
    var rsyncPath: String? { rsync?.rawValue }
    private(set) var isThisMac: Bool
    private var bootSession: String?

    /// rsync treats a colon as a host delimiter. Ports belong in the SSH config.
    init?(_ name: String, ssh: SSH = SSH()) {
        let parts = name.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count <= 2, parts.allSatisfy({ !$0.isEmpty && !$0.hasPrefix("-") }),
              name.allSatisfy({ $0.isLetter || $0.isNumber || "._-+%@".contains($0) })
        else { return nil }
        self.name = name
        self.ssh = ssh
        let host = String(parts.last ?? "").lowercased()
        isThisMac = host == "localhost" || host == "127.0.0.1"
    }

    /// Use the Mac's boot session to recognize loopback even through ~/.ssh/config
    /// aliases. The value is not logged or persisted.
    private static let localBootSession: String? = {
        var length = 0
        guard sysctlbyname("kern.bootsessionuuid", nil, &length, nil, 0) == 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: length)
        guard sysctlbyname("kern.bootsessionuuid", &bytes, &length, nil, 0) == 0 else { return nil }
        return String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }()

    private static let sessionProbe = #"/usr/sbin/sysctl -n kern.bootsessionuuid 2>/dev/null || uname -n"#

    private func shell(_ script: String, input: Data? = nil, connecting: Bool = false) async throws -> String {
        let command = Command("/usr/bin/ssh", ssh.options + [name, "sh -c \(shellQuote(script))"], input: input)
        return try await command.run().sshOutput(for: name, connecting: connecting)
    }

    mutating func connect() async throws -> String {
        let script = #"""
        printf 'PairSync\0%s\0%s\0' "$PWD" "$(\#(Self.sessionProbe))"
        for p in /opt/homebrew/bin/rsync /opt/local/bin/rsync; do
            "$p" --version 2>/dev/null | grep -q 'rsync  *version [3-9]' && { printf '%s' "$p"; break; }
        done
        exit 0
        """#
        let fields = try await shell(script, connecting: true).components(separatedBy: "\0")
        guard fields.count == 4, fields[0].hasSuffix("PairSync"), fields[1].isAbsoluteFolder,
              !fields[2].isEmpty, fields[3].isEmpty || RsyncBinary(rawValue: fields[3]) != nil
        else { throw UserError("Unexpected login response from \(name).") }
        bootSession = fields[2]
        isThisMac = isThisMac || fields[2] == Self.localBootSession
        rsync = RsyncBinary(rawValue: fields[3])
        return fields[1]
    }

    /// rsync normally puts the remote path in a shell command. Globs may
    /// expand there and a backslash-newline can be consumed as a continuation.
    /// Start the server in the literal directory and give rsync only "./".
    var rsyncTarget: String { "\(name):./" }

    private static let directoryID = #"if [ "$(uname)" = Darwin ]; then stat -f %d:%i .; else stat -c %d:%i .; fi"#

    func rsyncOptions(in dir: String, matching expected: String? = nil) -> [String] {
        var start = #"cd -P "$1" || exit 1; shift; "#
        // Verify after cd, in the very process that will exec the server. A
        // renamed folder or retargeted link cannot redirect an approved run.
        if let expected {
            start += #"[ "$(\#(Self.directoryID))" = \#(shellQuote(expected)) ] || { echo "Remote folder changed. Preview again." >&2; exit 1; }; "#
        }
        start += #"exec "$@""#
        let program = rsyncPath ?? "rsync"
        let server = "sh -c \(shellQuote(start)) sh \(shellQuote(dir)) \(program)"
        return ["-e", ssh.rsh, "--rsync-path=\(server)"]
    }

    /// Run all guard checks in the same remote working directory as the action.
    private func checkedDirectory(_ dir: String) throws -> String {
        guard dir.isAbsoluteFolder, let bootSession else { throw UserError("Reconnect to \(name) and review the folder.") }
        return #"""
        cd -P \#(shellQuote(dir)) || exit 1
        [ "$(\#(Self.sessionProbe))" = \#(shellQuote(bootSession)) ] || {
            echo "The remote machine changed. Reconnect and review the folders again." >&2
            exit 1
        }
        """#
    }

    func identity(in dir: String, protectRoot: Bool = false) async throws -> String {
        let script = #"""
        \#(try checkedDirectory(dir))
        \#(protectRoot ? #"[ "$PWD" != / ] || { echo "Can't mirror to the filesystem root." >&2; exit 1; }"# : "")
        \#(Self.directoryID)
        """#
        let output = try await shell(script).trimmingCharacters(in: .newlines)
        guard !output.isEmpty, !output.contains(where: \.isNewline) else {
            throw UserError("Can't identify the folder on \(name).")
        }
        return output
    }

    enum PathTest: String {
        case existing = #"[ -e "$p" ] || [ -L "$p" ]"#
        case unreadable = #"[ ! -r "$p" ]"#
    }

    /// Check candidate paths in one SSH session. Names travel as NUL-delimited
    /// data and never become shell code.
    func paths(_ paths: [String], in dir: String, matching test: PathTest) async throws -> Set<String> {
        guard !paths.isEmpty else { return [] }
        let check = #"for p do if \#(test.rawValue); then printf '%s\0' "$p"; fi; done"#
        let script = try checkedDirectory(dir) + "\nxargs -0 sh -c \(shellQuote(check)) sh"
        let output = try await shell(script, input: paths.nulDelimited)
        return Set(output.split(separator: "\0").map(String.init))
    }

    private static let statVersions = #"""
    case "$(uname)" in
        Darwin) xargs -0 stat -f '%d:%i:%z:%p:%.9Fm:%.9Fc' ;;
        *) xargs -0 stat -c '%d:%i:%s:%f:%y:%z' ;;
    esac
    """#

    /// One record per path, in input order. No filenames are parsed from stat.
    func versions(_ paths: [String], in dir: String, includeFolderAccess: Bool = false) async throws -> String {
        guard !paths.isEmpty || includeFolderAccess else { return "" }
        var script = try checkedDirectory(dir) + "\n"
        if includeFolderAccess {
            script += "if [ \"$(uname)\" = Darwin ]; then stat -f '%p:%u:%g' .; else stat -c '%f:%u:%g' .; fi || exit 1\n"
        }
        if !paths.isEmpty { script += Self.statVersions }
        let output = try await shell(script, input: paths.lazy.map { "./" + $0 }.nulDelimited)
        let count = paths.count + (includeFolderAccess ? 1 : 0)
        guard output.utf8.last == 10, output.utf8.lazy.filter({ $0 == 10 }).count == count else {
            throw UserError("Can't verify the files on \(name). Please refresh the folder.")
        }
        return String(output.dropLast())
    }

    func list(_ dir: String) async throws -> [FileItem] {
        try requireRsync()
        guard dir.isAbsoluteFolder else { throw UserError("Choose a folder with an absolute path.") }
        let arguments = ["--list-only", "--no-h", "-k"] + rsyncOptions(in: dir) + [rsyncTarget]
        let output = try await Command(rsyncTool, arguments).run().sshOutput(for: name)
        return try Self.parseListing(output, in: dir)
    }

    /// Compare both stamps and remove the item in a single SSH command, so
    /// a reconnect or a changed working directory can't redirect a deletion.
    func remove(_ item: String, in dir: String, matching versions: String) async throws {
        guard item.isItemName else { throw UserError("Invalid item to delete.") }
        let script = #"""
        \#(try checkedDirectory(dir))
        read_versions() {
            \#(Self.statVersions)
        }
        current=$(read_versions) || exit 1
        [ "$current" = \#(shellQuote(versions)) ] || {
            echo "The item changed. Refresh the folder and try again." >&2
            exit 1
        }
        rm -rf -- \#(shellQuote("./" + item))
        """#
        _ = try await shell(script, input: ["./.", "./" + item].nulDelimited)
    }
}
