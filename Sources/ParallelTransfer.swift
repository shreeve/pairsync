import Foundation

extension SyncPreview {
    /// The preview has already classified existing objects of a different
    /// type as replacements. Only additions have no rsync basis to reuse.
    func parallelCandidates(minimum: Int64) -> [FileChange] {
        guard plan.mode == .update, !hasDestructiveChanges,
              let host = plan.source.host ?? plan.destination.host,
              host.supportsBatchMetadata, host.rsyncPath != nil, host.rsync != .system,
              FileManager.default.isExecutableFile(atPath: "/usr/bin/ruby") else { return [] }
        if case .recovery = plan.scope { return [] }
        return changes.filter { $0.kind == .add && $0.transfersFile && $0.size >= minimum }
    }
}

extension RecoveryStore.PreparedSync {
    /// Keep the lock and the previous Undo pointer throughout speculation.
    /// After the first publish attempt there is no retry or transport fallback.
    func runTransfer(accelerated: Bool, minimum: Int64 = 256 << 20,
                     willApply: @Sendable (Command, Int64) async throws -> Void,
                     notice: @Sendable (String) async -> Void = { _ in },
                     progress: @escaping @Sendable (Int64, String) async -> Void = { _, _ in },
                     stream: (@Sendable ([String], Bool, Int64) async -> Void)? = nil) async throws -> ToolResult {
        let candidates = accelerated ? preview.parallelCandidates(minimum: minimum) : []
        if !candidates.isEmpty, let host = preview.plan.source.host ?? preview.plan.destination.host {
            _ = try await verifiedCommand()
            let stage = ParallelStage(preview: preview, journal: stageJournal)
            try await stage.retireInterruptedCopy()
            var entries = [ParallelStage.Entry]()
            var completed: Int64 = 0
            var channelLimit = 4
            do {
                for candidate in candidates {
                    try Task.checkCancellation()
                    guard let entry = try await stage.prepare(candidate) else { continue }
                    let offset = completed
                    let channels = min(channelLimit, candidate.size >= 256 << 20 ? 4 : candidate.size >= 64 << 20 ? 2 : 1)
                    let start = ContinuousClock.now
                    await notice("Staging \(candidate.displayPath) over \(channels) SFTP channels")
                    try await SFTP.copy(entry.file, host: host, channels: channels) { bytes in
                        await progress(offset + bytes, candidate.displayPath)
                    }
                    // Avoid paying for four new logins on every file over
                    // a slow link. All channels share a single range queue.
                    let seconds = (ContinuousClock.now - start) / .seconds(1)
                    let rate = Double(candidate.size) / seconds / 1048576
                    channelLimit = rate < 16 ? 1 : rate < 64 ? 2 : 4
                    completed += candidate.size
                    entries.append(try await stage.seal(entry))
                }
            } catch {
                if stage.recorded { try await stage.discard() }
                try Task.checkCancellation()
                await notice("Parallel copy unavailable. Rechecking the preview before using rsync.")
                entries.removeAll()
            }
            if !entries.isEmpty {
                let command: Command
                do {
                    command = try await verifiedCommand(excluding: Set(entries.map(\.name)))
                    try await willApply(command, completed)
                    try Task.checkCancellation()
                    try await stage.publish(entries, beforeLaunch: beginTransfer)
                } catch {
                    try await stage.discard()
                    throw error
                }
                try await stage.discard()
                for entry in entries { await notice("Add  \(entry.name.displayPath)") }
                let staged = completed
                guard let stream else { return try await command.run() }
                return try await command.run { await stream($0, $1, staged) }
            }
        }
        let command = try await verifiedCommand()
        try await willApply(command, 0)
        guard let stream else { return try await command.run() }
        return try await command.run { await stream($0, $1, 0) }
    }
}

/// All writes before approval is rechecked go into an unpredictable, private
/// directory. Never derive a cleanup path from a server reply or a filename.
private struct ParallelStage: Sendable {
    let preview: SyncPreview
    let journal: URL
    var id = UUID()
    private var root: String { "/private/tmp/pairsync-stage-" + id.uuidString }
    var recorded: Bool { FileManager.default.fileExists(atPath: journal.path) }

    func retireInterruptedCopy() async throws {
        guard recorded else { return }
        let data = try Data(contentsOf: journal)
        guard let previous = UUID(uuidString: String(decoding: data, as: UTF8.self)) else {
            throw UserError("The temporary transfer record is damaged. Check the recovery folder.")
        }
        try await ParallelStage(preview: preview, journal: journal, id: previous).discard()
    }

    private var source: SyncEndpoint { preview.plan.source }
    private var target: SyncEndpoint { preview.plan.destination }

    struct Entry: Sendable {
        let name: String
        let file: SFTP.File
        let token: String
        let record: [String]
    }

    // Both Macs run the same fixed helpers. Pass even awkward file names as
    // binary stdin and pin the working directory to the reviewed device/inode.
    private func command(_ endpoint: SyncEndpoint, _ program: String, _ fields: [String],
                         cleanup: Bool = false, beforeLaunch: (@Sendable () throws -> Void)? = nil) throws -> Command {
        let dir = cleanup ? "/private/tmp" : endpoint.dir
        let id = try preview.folders.id(for: endpoint, source: endpoint == source)
        let body = Self.common + "\n" + (cleanup ? "" : "abort unless identity(File.stat('.')) == expected\n") + program
        let input = ([id, root] + fields).nulDelimited
        let ruby = "exec \(RemoteHost.ruby) \(shellQuote(body))"
        if let host = endpoint.host {
            let script = try host.checkedDirectory(dir) + "\n" + ruby
            return Command("/usr/bin/ssh", host.ssh.options + [host.name, "sh -c \(shellQuote(script))"],
                           input: input, beforeLaunch: beforeLaunch)
        }
        return Command("/bin/sh", ["-c", "cd -P \(shellQuote(dir)) || exit 1\n" + ruby],
                       input: input, beforeLaunch: beforeLaunch)
    }

    func prepare(_ change: FileChange) async throws -> Entry? {
        let answer = try await command(source, Self.probe, [change.name, String(change.size)]).run().output()
        if answer == "skip" { return nil }
        let info = answer.components(separatedBy: ":")
        guard info.count == 6, let mode = Int(info[2]), (0...0o777).contains(mode),
              info.allSatisfy({ Int64($0) != nil }) else { throw UserError("Unexpected file attributes.") }
        if !recorded { try Data(id.uuidString.utf8).write(to: journal, options: .atomic) }
        let token = UUID().uuidString
        let made = try await command(target, Self.create, [token, String(change.size)]).run().output()
        let upload = source.host == nil
        let original = source.dir.withSlash + change.name
        let path = root + "/" + token
        let file = SFTP.File(local: upload ? original : path, remote: upload ? path : original,
                             upload: upload, size: change.size,
                             localID: upload ? info.prefix(2).joined(separator: ":") : made,
                             sparse: preview.plan.sparseFiles)
        return Entry(name: change.name, file: file, token: token,
                     record: [change.name, token, made, String(change.size)] + info.dropFirst(2))
    }

    func seal(_ entry: Entry) async throws -> Entry {
        let stamp = try await command(target, Self.seal, [entry.token]).run().output()
        guard !stamp.isEmpty else { throw UserError("Can't verify the staged file.") }
        return Entry(name: entry.name, file: entry.file, token: entry.token, record: entry.record + [stamp])
    }

    func publish(_ entries: [Entry], beforeLaunch: @escaping @Sendable () throws -> Void) async throws {
        let directories = preview.changes.filter { $0.isDirectory && $0.kind == .add }.map(\.name)
        let input = [String(directories.count)] + directories + entries.flatMap(\.record)
        _ = try await command(target, Self.publish, input, beforeLaunch: beforeLaunch).run().output()
    }

    func discard() async throws {
        // Cancellation must still reap the private files, including partials.
        try await Task.detached {
            do {
                _ = try await command(target, Self.cleanup, [], cleanup: true).run().output()
                try FileManager.default.removeItem(at: journal)
            } catch {
                throw UserError("Couldn't remove temporary files at \(target.host?.name ?? "This Mac"):\(root). \(error.localizedDescription)")
            }
        }.value
    }

    private static let common = #"""
    STDIN.binmode
    expected, root, *fields = STDIN.read.split("\0")
    def identity(s)
      "#{s.dev}:#{s.ino}"
    end
    def stamp(s)
      [identity(s), s.size, s.mtime.to_i, s.mtime.nsec, s.ctime.to_i, s.ctime.nsec].join(":")
    end
    def private_dir(path)
      s = File.lstat(path)
      abort unless s.directory? && s.owned? && s.mode & 07777 == 0700
    end
    def parents(name)
      parts = name.split("/")
      leaf = parts.pop
      parts.each_with_index do |part, i|
        yield parts.take(i+1).join("/")
        s = File.lstat(part)
        abort unless s.directory?
        Dir.chdir(part)
        abort unless identity(File.stat(".")) == identity(s)
      end
      leaf
    end
    """#

    // Physical allocation catches sparse databases even if the samples happen
    // to hit busy pages. Highly compressible additions still benefit from -z.
    private static let probe = #"""
    require "zlib"
    name, size = fields
    leaf = parents(name) {}
    File.open(leaf, File::RDONLY | File::NOFOLLOW | File::NONBLOCK) do |file|
      s = file.stat
      abort unless s.file? && s.size == Integer(size)
      if s.blocks * 512 < s.size || s.mode & 07000 != 0
        print "skip"
        exit
      end
      length = [65536, s.size].min
      [0, (s.size-length)/2, s.size-length].each do |pos|
        file.seek(pos)
        sample = file.read(length)
        abort unless sample && sample.bytesize == length
        if Zlib::Deflate.deflate(sample, 1).bytesize < length * 0.90
          print "skip"
          exit
        end
      end
      print [identity(s), s.mode & 0777, s.mtime.to_i, s.mtime.nsec, s.gid].join(":")
    end
    """#

    private static let create = #"""
    token, size = fields
    tmp = File.dirname(root)
    abort if (tmp + "/").start_with?(File.realpath(".") + "/") || Dir.pwd == "/"
    abort unless File.stat(tmp).dev == File.stat(".").dev
    Dir.mkdir(root, 0700) unless File.exist?(root)
    private_dir(root)
    File.open(root + "/" + token, File::WRONLY | File::CREAT | File::EXCL, 0600) do |file|
      file.truncate(Integer(size))
      print identity(file.stat)
    end
    """#

    private static let seal = #"""
    private_dir(root)
    print stamp(File.lstat(root + "/" + fields.first))
    """#

    // A link is an atomic create-if-absent on the same volume. Unlike rename
    // or --link-dest it cannot replace a late arrival. Keep parents in the
    // reviewed rsync manifest so it applies their final modes and timestamps.
    private static let publish = #"""
    private_dir(root)
    dirs = fields.shift(Integer(fields.shift))
    created = {}
    fields.each_slice(9) do |name, token, id, size, mode, sec, nsec, gid, sealed|
      path = root + "/" + token
      Dir.chdir(".") do
        leaf = parents(name) do |part|
          if dirs.include?(part) && !created[part]
            Dir.mkdir(File.basename(part), 0700)
            created[part] = true
          end
        end
        File.open(path, File::RDWR | File::NOFOLLOW) do |file|
          s = file.stat
          abort unless s.file? && s.owned? && s.nlink == 1 && identity(s) == id && s.size == Integer(size)
          abort "The staged file changed. Preview again." unless stamp(s) == sealed
          group = Process.groups.include?(Integer(gid)) ? Integer(gid) : File.stat(".").gid
          file.chown(nil, group) unless s.gid == group
          file.chmod(Integer(mode))
          time = Time.at(Integer(sec), Integer(nsec), :nanosecond)
          File.utime(time, time, path)
          abort unless identity(File.lstat(path)) == id
          File.link(path, leaf)
          File.unlink(path)
        end
      end
    end
    """#

    private static let cleanup = #"""
    exit unless File.exist?(root)
    private_dir(root)
    Dir.each_child(root) do |token|
      abort unless token.match?(/\A[A-F0-9-]{36}\z/)
      File.unlink(root + "/" + token)
    end
    Dir.rmdir(root)
    """#
}
