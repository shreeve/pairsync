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
              version == "WHISK-5\n" else { return nil }
        return Self(executable: executable, control: String(socket.dropFirst("ControlPath=".count)), peer: route.peer)
    }

    private struct Event: Decodable {
        var event: String
        var bytes: Int64?
        var entries: Int?
        var transport: String?
        var message: String?
    }

    private actor Events {
        var routed = false
        var completed = false
        var problem: String?
        func consume(_ lines: [String], error: Bool, size: Int64, entries: Int) -> Int64? {
            var bytes: Int64?
            for line in lines {
                if error { problem = line; continue }
                guard let event = try? JSONDecoder().decode(Event.self, from: Data(line.utf8)), !completed else {
                    problem = "Unexpected Whisk output."
                    continue
                }
                switch event.event {
                case "route": routed = event.transport == "direct"
                case "progress":
                    if let n = event.bytes, n >= 0 { bytes = min(n, size) }
                case "complete": completed = routed && event.entries == entries && event.bytes == size
                case "error": problem = event.message ?? "Whisk stopped before completion."
                default: problem = "Unexpected Whisk output."
                }
            }
            return bytes
        }
        func validate(_ status: Int32) throws {
            guard status == 0, completed, problem == nil else {
                throw UserError(problem ?? "Whisk did not confirm a complete transfer.")
            }
        }
    }

    func copy(_ file: SFTP.File, sourceID: String?, entries: Int = 1,
              progress: @escaping @Sendable (Int64) async -> Void) async throws {
        let remote = peer + ":" + file.remote
        // Directories come from a private clone checked against the approved paths.
        let pin = sourceID.map { ["--expect-file", $0 + ":\(file.size)"] } ?? []
        let args = ["--json", "--ssh-control", control] + pin + ["--"]
            + (file.upload ? [file.local, remote] : [remote, file.local])
        let events = Events()
        let result = try await Command(executable, args).run { lines, error in
            if let bytes = await events.consume(lines, error: error, size: file.size, entries: entries) {
                await progress(bytes)
            }
        }
        try await events.validate(result.status)
        try Task.checkCancellation()
        await progress(file.size)
    }
}
