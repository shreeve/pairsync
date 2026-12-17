import Foundation

/// Only use the exact Thunderbolt login already checked by this workspace.
/// The caller supplies a new, private destination, never a final user path.
struct WhiskTransfer: Sendable {
    // A self-contained development bundle can carry its own test build.
    // Public builds use the app updated by Homebrew or Sparkle.
    static let installed = Bundle.main.url(forAuxiliaryExecutable: "whisk")?.path
        ?? "/Applications/Whisk.app/Contents/MacOS/whisk"
    let executable: String
    let control: String
    let peer: String

    static func available(_ executable: String?, host: RemoteHost) async -> Self? {
        guard let executable, let route = host.ssh.thunderbolt,
              let socket = host.ssh.options.first(where: { $0.hasPrefix("ControlPath=") }),
              socket.hasSuffix("/" + route.socket),
              FileManager.default.isExecutableFile(atPath: executable),
              let version = try? await Command(executable, ["--whisk-protocol"]).run().output(),
              version == "WHISK-6\n" else { return nil }
        return Self(executable: executable, control: String(socket.dropFirst("ControlPath=".count)), peer: route.peer)
    }

    private struct Event: Decodable {
        var event: String
        var bytes: Int64?
        var entries: Int?
        var transport: String?
        var message: String?
    }

    struct Receipt: Sendable {
        let entries: Int
        let bytes: Int64
    }

    private actor Events {
        var routed = false
        var receipt: Receipt?
        var problem: String?
        func consume(_ lines: [String], error: Bool) -> Int64? {
            var bytes: Int64?
            for line in lines {
                if error { problem = line; continue }
                guard let event = try? JSONDecoder().decode(Event.self, from: Data(line.utf8)), receipt == nil else {
                    problem = "Unexpected Whisk output."
                    continue
                }
                switch event.event {
                case "route": routed = event.transport == "direct"
                case "progress":
                    if let n = event.bytes, n >= 0 { bytes = n }
                case "complete":
                    if routed, let count = event.entries, count > 0, let n = event.bytes, n >= 0 {
                        receipt = Receipt(entries: count, bytes: n)
                    } else { problem = "Whisk did not confirm a direct transfer." }
                case "error": problem = event.message ?? "Whisk stopped before completion."
                default: problem = "Unexpected Whisk output."
                }
            }
            return bytes
        }
        func validate(_ status: Int32) throws -> Receipt {
            guard status == 0, let receipt, problem == nil else {
                throw UserError(problem ?? "Whisk did not confirm a complete transfer.")
            }
            return receipt
        }
    }

    func copy(_ file: SFTP.File, sourceID: String?, entries: Int = 1,
              progress: @escaping @Sendable (Int64) async -> Void) async throws {
        let remote = peer + ":" + file.remote
        // Directories come from a private clone checked against the approved paths.
        let pin = sourceID.map { ["--expect-file", $0 + ":\(file.size)"] } ?? []
        let args = ["--json", "--ssh-control", control] + pin + ["--"]
            + (file.upload ? [file.local, remote] : [remote, file.local])
        let receipt = try await run(args) { await progress(min(file.size, $0)) }
        guard receipt.entries == entries, receipt.bytes == file.size else {
            throw UserError("Whisk copied a different number of entries or bytes than expected.")
        }
        await progress(file.size)
    }

    func copySelection(_ names: [String], source: SyncEndpoint, target: SyncEndpoint,
                       progress: @escaping @Sendable (Int64) async -> Void) async throws -> Receipt {
        let from = source.host == nil ? source.dir : peer + ":" + source.dir
        let to = target.host == nil ? target.dir : peer + ":" + target.dir
        let args = ["--json", "--ssh-control", control, "--files-from0", "--", from, to]
        return try await run(args, input: names.nulDelimited, progress: progress)
    }

    private func run(_ args: [String], input: Data? = nil,
                     progress: @escaping @Sendable (Int64) async -> Void) async throws -> Receipt {
        let events = Events()
        let result = try await Command(executable, args, input: input).run { lines, error in
            if let bytes = await events.consume(lines, error: error) { await progress(bytes) }
        }
        try Task.checkCancellation()
        return try await events.validate(result.status)
    }
}
