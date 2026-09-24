import Foundation
import SwiftUI

// MARK: - FileItem

/// An entry in a local or remote directory. `path` is absolute on the machine it lives on.
struct FileItem: Identifiable, Hashable {
    let path: String
    let name: String
    /// Symlinks to folders count as folders, so they can be opened.
    let isDirectory: Bool
    /// Dot files, plus local files flagged hidden (like ~/Library).
    let isHidden: Bool
    let size: Int64
    let modified: Date?

    var id: String { path }

    var icon: String {
        if isDirectory { return "folder" }
        return iconForExtension((name as NSString).pathExtension.lowercased())
    }

    var iconColor: Color {
        if isDirectory { return .cyan }
        return colorForExtension((name as NSString).pathExtension.lowercased())
    }

    var formattedSize: String {
        guard !isDirectory else { return "—" }
        return ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }

    var formattedDate: String {
        modified?.formatted(date: .numeric, time: .shortened) ?? "—"
    }

    /// Folders first, then by name as Finder sorts them.
    static func displayOrder(_ a: FileItem, _ b: FileItem) -> Bool {
        if a.isDirectory != b.isDirectory { return a.isDirectory }
        return a.name.localizedStandardCompare(b.name) == .orderedAscending
    }

    private func iconForExtension(_ ext: String) -> String {
        switch ext {
        case "swift": return "swift"
        case "js", "ts", "jsx", "tsx": return "curlybraces"
        case "py": return "chevron.left.forwardslash.chevron.right"
        case "html", "htm": return "globe"
        case "css", "scss": return "paintbrush"
        case "json", "yaml", "yml": return "doc.text"
        case "md", "txt": return "doc.plaintext"
        case "png", "jpg", "jpeg", "gif", "svg": return "photo"
        case "mp3", "wav": return "music.note"
        case "mp4", "mov": return "film"
        case "pdf": return "doc.richtext"
        case "zip", "tar", "gz": return "archivebox"
        case "sh", "zsh", "bash": return "terminal"
        default: return "doc"
        }
    }

    private func colorForExtension(_ ext: String) -> Color {
        switch ext {
        case "swift": return .orange
        case "js", "jsx": return .yellow
        case "ts", "tsx": return .blue
        case "py": return .green
        case "html": return .red
        case "css", "scss": return .pink
        case "json": return .purple
        case "md": return .cyan
        default: return .secondary
        }
    }
}

// MARK: - Local files

/// Lists a local directory, hidden entries included. Symlinks to folders count as folders.
func listLocal(_ dir: String) async throws -> [FileItem] {
    let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .isHiddenKey, .fileSizeKey, .contentModificationDateKey]
    let urls = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: dir, isDirectory: true),
                                                           includingPropertiesForKeys: Array(keys))
    return urls.compactMap { url -> FileItem? in
        guard let values = try? url.resourceValues(forKeys: keys) else { return nil }
        let isDirectory = values.isSymbolicLink == true
            ? (try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            : values.isDirectory == true
        return FileItem(path: url.path, name: url.lastPathComponent, isDirectory: isDirectory,
                        isHidden: values.isHidden == true, size: Int64(values.fileSize ?? 0),
                        modified: values.contentModificationDate)
    }.sorted(by: FileItem.displayOrder)
}
