import Foundation

// MARK: - Running tools

struct ToolResult {
    let status: Int32
    let out: String
    let err: String

    /// The most useful stderr line (ssh prints warnings first and "Connection closed" last).
    var failure: String {
        err.split(whereSeparator: \.isNewline)
            .first { !$0.hasPrefix("Warning:") && $0 != "Connection closed" }
            .map(String.init) ?? "exit status \(status)"
    }
}

/// An error whose message is shown to the user as-is.
struct UserError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// Once per launch, before spawning anything: a child that exits before reading its input
/// must not kill the app with SIGPIPE, and apps opened from Finder have no locale, which
/// makes ssh and rsync mangle non-ASCII file names.
let childProcessSetup: Void = {
    signal(SIGPIPE, SIG_IGN)
    if getenv("LC_ALL") == nil && getenv("LC_CTYPE") == nil { setenv("LANG", "en_US.UTF-8", 0) }
}()

/// Runs `tool` to completion without blocking the caller. stdout and stderr are
/// drained concurrently, so output larger than a pipe buffer cannot deadlock.
func runTool(_ tool: String, _ arguments: [String]) async -> ToolResult {
    _ = childProcessSetup
    let process = Process()
    process.executableURL = URL(fileURLWithPath: tool)
    process.arguments = arguments
    let stdout = Pipe(), stderr = Pipe()
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = stdout
    process.standardError = stderr
    let exit = process.exitStatus()
    do { try process.run() } catch { return ToolResult(status: -1, out: "", err: error.localizedDescription) }
    async let out = readToEnd(stdout)
    async let err = readToEnd(stderr)
    let (outData, errData) = await (out, err)
    return ToolResult(status: await exit.value,
                      out: String(decoding: outData, as: UTF8.self),
                      err: String(decoding: errData, as: UTF8.self))
}

private func readToEnd(_ pipe: Pipe) async -> Data {
    await withCheckedContinuation { done in
        DispatchQueue.global().async { done.resume(returning: pipe.fileHandleForReading.readDataToEndOfFile()) }
    }
}

extension Process {
    /// The exit status, available once the process terminates. Call before `run()`.
    func exitStatus() -> Task<Int32, Never> {
        let stream = AsyncStream<Int32> { done in
            terminationHandler = { done.yield($0.terminationStatus); done.finish() }
        }
        return Task { await stream.first { _ in true } ?? -1 }
    }
}

/// Single-quotes `s` for a POSIX shell or csh.
func shellQuote(_ s: String) -> String {
    "'" + s.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
}

// MARK: - SSH

enum SSH {
    /// Prepended to `options`; tests use it to point ssh at their own config file.
    static var extraOptions: [String] = []

    /// Options for every ssh and rsync connection. There is no terminal to prompt on, so
    /// never ask and fail fast. Connections to a host share one multiplexed master, so
    /// each directory listing costs a round trip instead of a full handshake. The socket
    /// directory is checked each time, since /tmp can be cleaned while the app runs.
    static var options: [String] {
        var options = extraOptions + ["-o", "BatchMode=yes", "-o", "ConnectTimeout=10", "-o", "ServerAliveInterval=15"]
        if let dir = controlDirectory {
            options += ["-o", "ControlMaster=auto", "-o", "ControlPath=\(dir)/%C", "-o", "ControlPersist=60"]
        }
        return options
    }

    /// rsync's `-e` value. rsync splits it on whitespace, which the options never contain.
    static var rsh: String { (["ssh"] + options).joined(separator: " ") }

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

// MARK: - RemoteHost

/// A host reached through the user's own ssh setup (keys, ~/.ssh/config aliases, ProxyJump).
struct RemoteHost: Equatable {
    /// `user@host` or an ssh config alias.
    let name: String
    /// rsync 3.x on the host, if found; otherwise rsync runs whatever is on the remote PATH.
    var rsyncPath: String?

    /// Rejects names that ssh or rsync would read as an option or split into several words.
    init?(_ name: String) {
        guard !name.isEmpty, !name.hasPrefix("-"), !name.contains(where: \.isWhitespace) else { return nil }
        self.name = name
    }

    /// Connects, returning the login directory and finding the host's rsync 3.x (Force and
    /// Slurp need it; macOS ships openrsync, so look for Homebrew's or MacPorts'). Without
    /// one, rsync falls back to whatever `rsync` is on the host's PATH.
    mutating func connect() async throws -> String {
        let script = #"pwd; for p in /opt/homebrew/bin/rsync /opt/local/bin/rsync; do "$p" --version 2>/dev/null | grep -q "rsync  *version [3-9]" && { echo "$p"; break; }; done; true"#
        let result = await runTool("/usr/bin/ssh", SSH.options + [name, "sh -c \(shellQuote(script))"])
        guard result.status == 0 else { throw UserError(result.failure) }
        let paths = result.out.split(separator: "\n").filter { $0.hasPrefix("/") }.map(String.init)
        guard let home = paths.first else { throw UserError("Unexpected reply from \(name)") }
        rsyncPath = paths.dropFirst().first
        return home
    }

    /// Lists `dir` with rsync, which reports exact dates and escapes odd bytes unambiguously.
    /// `-k` shows symlinked folders as folders.
    func list(_ dir: String) async throws -> [FileItem] {
        guard rsyncTool != "/usr/bin/rsync" else {
            throw UserError("Browsing remote folders needs rsync 3 on this Mac: brew install rsync")
        }
        var arguments = ["--list-only", "--no-h", "-k", "-e", SSH.rsh]
        if let rsyncPath { arguments.append("--rsync-path=\(rsyncPath)") }
        let result = await runTool(rsyncTool, arguments + [self.rsyncPath(dir.hasSuffix("/") ? dir : dir + "/")])
        // 23/24: some entries (like dangling symlinks) couldn't be read; the folder itself
        // was, since its "." line came through. Show the rest.
        guard result.status == 0 || [23, 24].contains(result.status) && !result.out.isEmpty else {
            throw UserError(result.failure)
        }
        return Self.parseListing(result.out, in: dir)
    }

    /// `host:path` for rsync. The remote side expands `*`, `?` and `[`, so a path with any of
    /// them has those and `\` escaped; without them a `\` is already literal.
    func rsyncPath(_ path: String) -> String {
        guard path.contains(where: { "*?[".contains($0) }) else { return "\(name):\(path)" }
        let escaped = path.reduce(into: "") { out, c in
            if "\\*?[]".contains(c) { out.append("\\") }
            out.append(c)
        }
        return "\(name):\(escaped)"
    }

    func remove(_ path: String) async throws {
        let result = await runTool("/usr/bin/ssh", SSH.options + [name, "rm -rf -- \(shellQuote(path))"])
        guard result.status == 0 else { throw UserError(result.failure) }
    }

    /// Parses `rsync --list-only` lines: `drwxr-xr-x   416 2026/09/24 17:39:18 name`.
    /// The name is everything after the fourth field and one space, so names with
    /// leading or repeated spaces survive.
    static func parseListing(_ output: String, in dir: String) -> [FileItem] {
        output.split(separator: "\n").compactMap { line -> FileItem? in
            var fields: [Substring] = []
            var rest = line[...]
            for _ in 0..<4 {
                rest = rest.drop { $0 == " " }
                let field = rest.prefix { $0 != " " }
                guard !field.isEmpty else { return nil }
                fields.append(field)
                rest = rest[field.endIndex...]
            }
            let mode = fields[0]
            guard rest.first == " ", mode.count >= 10, let kind = mode.first, "-dlbcps".contains(kind) else { return nil }
            let name = unescape(rest.dropFirst())
            guard name != "." else { return nil }
            return FileItem(path: (dir as NSString).appendingPathComponent(name), name: name,
                            isDirectory: kind == "d", isHidden: name.hasPrefix("."),
                            size: Int64(fields[1]) ?? 0, modified: dateFormat.date(from: "\(fields[2]) \(fields[3])"))
        }.sorted(by: FileItem.displayOrder)
    }

    private static let dateFormat: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy/MM/dd HH:mm:ss"
        return formatter
    }()

    /// Undoes rsync's `\#ooo` escapes (octal bytes; a literal backslash is `\#134`).
    static func unescape(_ name: Substring) -> String {
        guard name.contains("\\#") else { return String(name) }
        var bytes: [UInt8] = []
        var rest = name.utf8[...]
        while let byte = rest.first {
            let digits = rest.dropFirst(2).prefix(3)
            if byte == UInt8(ascii: "\\"), rest.dropFirst().first == UInt8(ascii: "#"), digits.count == 3,
               let value = UInt8(String(decoding: digits, as: UTF8.self), radix: 8) {
                bytes.append(value)
                rest = rest.dropFirst(5)
            } else {
                bytes.append(byte)
                rest = rest.dropFirst()
            }
        }
        return String(decoding: bytes, as: UTF8.self)
    }
}
