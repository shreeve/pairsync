import SwiftUI

struct FileList: View {
    @Environment(Workspace.self) private var workspace
    let pane: FileBrowserViewModel
    let side: Side

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("Name")
                Spacer()
                Text("Size").frame(width: 62, alignment: .trailing)
                Text("Modified").frame(width: 128, alignment: .trailing)
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)
            .frame(height: 26)
            Divider()

            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(pane.visibleItems) { item in
                        let selected = pane.selection.contains(item.id)
                        FileRow(item: item, selected: selected)
                            .onTapGesture(count: 2) { open(item) }
                            .onTapGesture { pane.toggle(item) }
                            .focusable()
                            .onKeyPress(.space) { pane.toggle(item); return .handled }
                            .onKeyPress(.return) { open(item); return .handled }
                            .accessibilityElement(children: .combine)
                            .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
                            .accessibilityAction { pane.toggle(item) }
                            .contextMenu {
                                if item.isDirectory {
                                    Button("Open", systemImage: "folder") { open(item) }
                                }
                                Button(selected ? "Deselect" : "Select", systemImage: selected ? "circle" : "checkmark.circle") {
                                    pane.toggle(item)
                                }
                                Divider()
                                Button(pane.remote == nil ? "Move to Trash…" : "Delete Permanently…",
                                       systemImage: "trash", role: .destructive) {
                                    workspace.requestDeletion(item, on: side)
                                }
                            }
                    }
                }
                .padding(5)
            }
        }
    }

    private func open(_ item: FileItem) {
        if item.isDirectory { pane.open(item.path) } else { pane.toggle(item) }
    }
}

private struct FileRow: View {
    let item: FileItem
    let selected: Bool
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(selected ? Color.accentColor : Color.secondary.opacity(hovered ? 0.8 : 0.35))
            Image(systemName: item.icon)
                .foregroundStyle(item.iconColor)
                .frame(width: 17)
            Text(item.name.displayPath)
                .lineLimit(1).truncationMode(.middle)
                .help(item.name.displayPath)
            Spacer(minLength: 0)
            Text(item.formattedSize)
                .frame(width: 62, alignment: .trailing)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            Text(item.formattedDate)
                .frame(width: 128, alignment: .trailing)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .frame(height: 28)
        .padding(.horizontal, 11)
        .background {
            RoundedRectangle(cornerRadius: 6)
                .fill(selected ? Color.accentColor.opacity(0.16) : Color.primary.opacity(hovered ? 0.05 : 0))
        }
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
    }
}

private extension FileItem {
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
        return size.formattedFileSize
    }

    var formattedDate: String {
        modified?.formatted(date: .numeric, time: .shortened) ?? "—"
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
