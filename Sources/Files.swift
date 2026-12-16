import Foundation

extension String {
    /// Keep each filename on one line and make direction overrides visible.
    /// Escaped text is for display only. All filesystem operations use raw names.
    var displayPath: String {
        // The common printable ASCII case is already unambiguous.
        if utf8.allSatisfy({ (32...126).contains($0) && $0 != 92 }) { return self }
        var result = ""
        for scalar in unicodeScalars {
            switch scalar {
            case "\\": result += "\\\\"
            case "\n": result += "\\n"
            case "\r": result += "\\r"
            case "\t": result += "\\t"
            default:
                if scalar.properties.isBidiControl || scalar.properties.generalCategory == .control
                    || scalar == "\u{2028}" || scalar == "\u{2029}" {
                    result += "\\u{\(String(scalar.value, radix: 16))}"
                } else {
                    result.unicodeScalars.append(scalar)
                }
            }
        }
        return result
    }
}

extension Int64 {
    var formattedFileSize: String {
        self == 0 ? "0 bytes" : ByteCountFormatter.string(fromByteCount: self, countStyle: .file)
    }
}

// MARK: - FileItem

/// An entry in a local or remote directory. `path` is absolute on the machine it lives on.
struct FileItem: Identifiable, Hashable, Sendable {
    let path: String
    let name: String
    /// Symlinks to folders count as folders, so they can be opened.
    let isDirectory: Bool
    /// Dot files, plus local files flagged hidden (like ~/Library).
    let isHidden: Bool
    let size: Int64
    let modified: Date?

    var id: String { path }

    /// Folders first, then by name as Finder sorts them.
    static func displayOrder(_ a: FileItem, _ b: FileItem) -> Bool {
        if a.isDirectory != b.isDirectory { return a.isDirectory }
        return a.name.localizedStandardCompare(b.name) == .orderedAscending
    }
}

// MARK: - Local files

/// Lists a local directory, hidden entries included. Symlinks to folders count as folders.
func listLocal(_ dir: String) async throws -> [FileItem] {
    let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .isHiddenKey, .fileSizeKey, .contentModificationDateKey]
    let urls = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: dir, isDirectory: true),
                                                           includingPropertiesForKeys: Array(keys))
    return try urls.map { url in
        try Task.checkCancellation()
        let values = try url.resourceValues(forKeys: keys)
        let isDirectory = values.isSymbolicLink == true
            ? (try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            : values.isDirectory == true
        return FileItem(path: dir.withSlash + url.lastPathComponent, name: url.lastPathComponent, isDirectory: isDirectory,
                        isHidden: values.isHidden == true, size: Int64(values.fileSize ?? 0),
                        modified: values.contentModificationDate)
    }.sorted(by: FileItem.displayOrder)
}
