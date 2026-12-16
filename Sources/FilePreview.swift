import Foundation

/// Quick Look only gets a regular file. Never open an app, follow a link
/// supplied by a peer, or start a sync to inspect a single item.
struct FilePreview: Identifiable, Sendable {
    let id = UUID()
    let item: FileItem
    let side: Side
    let endpoint: SyncEndpoint
    var sparseFiles = true

    var needsConsent: Bool { endpoint.host != nil && item.size > 25_000_000 }

    func load(allowLargeDownload: Bool = false) async throws -> PreviewFile {
        try Task.checkCancellation()
        guard !item.isDirectory, item.name.isItemName, item.size >= 0, endpoint.dir.isAbsoluteFolder,
              item.path.utf8.elementsEqual((endpoint.dir.withSlash + item.name).utf8) else {
            throw UserError("Select a file in the current folder.")
        }
        guard let host = endpoint.host else {
            let url = URL(fileURLWithPath: item.path, isDirectory: false)
            guard Self.regularFile(url), FileManager.default.isReadableFile(atPath: item.path) else {
                throw UserError("Quick Look needs a readable file. Refresh the folder and try again.")
            }
            return PreviewFile(url: url)
        }
        guard !needsConsent || allowLargeDownload else {
            throw UserError("Confirm the download before previewing this file.")
        }
        try requireRsync()
        let folder = try await host.identity(in: endpoint.dir)
        let version = try await host.versions([item.name], in: endpoint.dir)
        let temp = FileManager.default.temporaryDirectory
        if let free = try temp.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage, item.size > free {
            throw UserError("There isn’t enough free space on this Mac to preview this file.")
        }
        let dir = temp.appendingPathComponent("PairSync-Preview-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        let file = PreviewFile(url: dir.appendingPathComponent(item.name, isDirectory: false), temporaryFolder: dir)
        // No recursion, links, executable bits or remote path interpolation.
        // Cap the receiver too, in case a small file grew since listing.
        var options = ["--from0", "--files-from=-", "--no-relative", "--no-dirs",
                       "--max-size=\(item.size)", "--chmod=Fu=r,Fgo="]
        if sparseFiles { options.append("-S") }
        let arguments = options + host.rsyncOptions(in: endpoint.dir, matching: folder)
            + [host.rsyncTarget, dir.path.withSlash]
        let command = Command(rsyncTool, arguments, input: ["./" + item.name].nulDelimited)
        _ = try await command.run().sshOutput(for: host.name)
        guard Self.regularFile(file.url), try FileVersion(file.url.path).size == item.size,
              try await host.versions([item.name], in: endpoint.dir) == version else {
            throw UserError("The file changed or isn’t a regular file. Refresh the folder and try again.")
        }
        try Task.checkCancellation()
        return file
    }

    private static func regularFile(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFREG
    }
}

/// SwiftUI may keep a dismissed sheet alive. Remove the download on close,
/// with deinit as a fallback for cancellation and failed loads.
final class PreviewFile: Sendable {
    let url: URL
    private let temporaryFolder: URL?

    fileprivate init(url: URL, temporaryFolder: URL? = nil) {
        self.url = url
        self.temporaryFolder = temporaryFolder
    }

    func discardTemporaryCopy() {
        if let temporaryFolder { try? FileManager.default.removeItem(at: temporaryFolder) }
    }

    deinit { discardTemporaryCopy() }
}
