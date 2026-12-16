import Foundation

/// Confirmation is bound to the original host, directory and file identity.
struct Deletion: Identifiable, Sendable {
    let id = UUID()
    let item: FileItem
    let side: Side
    let endpoint: SyncEndpoint
    let revision: UUID
    private let identity: Identity

    private enum Identity: Equatable {
        case local(folder: FileID, entry: FileVersion)
        case remote(String)
    }

    init(item: FileItem, on side: Side, endpoint: SyncEndpoint, revision: UUID) async throws {
        guard item.name.isItemName, item.path == endpoint.dir.withSlash + item.name else {
            throw UserError("The item doesn't belong to this folder.")
        }
        self.item = item
        self.side = side
        self.endpoint = endpoint
        self.revision = revision
        identity = try await Self.inspect(item, in: endpoint)
    }

    private static func inspect(_ item: FileItem, in endpoint: SyncEndpoint) async throws -> Identity {
        if let host = endpoint.host {
            return .remote(try await host.versions([".", item.name], in: endpoint.dir))
        }
        guard let folder = try FileID.read(endpoint.dir, follow: true) else {
            throw UserError("The item no longer exists. Refresh the folder.")
        }
        return .local(folder: folder, entry: try FileVersion(item.path))
    }

    func perform() async throws {
        try Task.checkCancellation()
        if case .remote(let versions) = identity, let host = endpoint.host {
            try await host.remove(item.name, in: endpoint.dir, matching: versions)
        } else {
            guard try await Self.inspect(item, in: endpoint) == identity else {
                throw UserError("The item changed after you selected it. Refresh the folder and try again.")
            }
            try Task.checkCancellation()
            try FileManager.default.trashItem(at: URL(fileURLWithPath: item.path), resultingItemURL: nil)
        }
    }
}
