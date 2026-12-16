import SwiftUI

/// Each pane is one keyboard stop. The cursor moves independently of the
/// selected transfer scope, including when opening or leaving a folder.
struct FileList: View {
    @Environment(Workspace.self) private var workspace
    let pane: FileBrowserViewModel
    let side: Side
    let focus: WorkspaceFocusBinding
    @State private var cursor = 0
    @State private var clickedRevision: UUID?

    private var focused: Bool { focus.wrappedValue == .files(side) }
    private var current: FileItem? {
        pane.visibleItems.indices.contains(cursor) ? pane.visibleItems[cursor] : nil
    }

    var body: some View {
        ScrollViewReader { scroller in
            VStack(spacing: 0) {
                if pane.isLoading && pane.visibleItems.isEmpty {
                    ProgressView("Loading folder…")
                } else if let error = pane.loadError {
                    ContentUnavailableView {
                        Label("Can't open folder", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(error).textSelection(.enabled)
                    } actions: {
                        Button("Try Again") { pane.refresh() }
                    }
                } else if pane.visibleItems.isEmpty {
                    if pane.hiddenCount > 0 {
                        ContentUnavailableView {
                            Label("No visible items", systemImage: "eye.slash")
                        } actions: {
                            Button("Show Hidden Files") { workspace.showHidden = true }
                        }
                    } else {
                        ContentUnavailableView("Empty folder", systemImage: "folder")
                    }
                } else {
                    columns
                    Divider()
                    ScrollView {
                        LazyVStack(spacing: 1) {
                            ForEach(pane.visibleItems.enumerated(), id: \.element.id) { index, item in
                                row(item, at: index)
                            }
                        }
                        .padding(5)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .focusable()
            .focused(focus, equals: .files(side))
            .focusEffectDisabled()
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(side.identifier("files"))
            .accessibilityLabel("\(side.rawValue) files, \(workspace.source === pane ? "source" : "destination")")
            .accessibilityValue(current?.spokenName ?? "")
            .accessibilityHint("Use arrows to move, Shift and arrows to select a range, Space to toggle, Return to preview a file or open a folder, and Command Up to go back.")
            .onKeyPress(keys: [.upArrow, .downArrow, .home, .end], phases: [.down, .repeat]) { press in
                navigate(press, scroller: scroller)
            }
            .onKeyPress(keys: [.space, .return, "a", "y"], action: select)
            .onChange(of: pane.path) { cursor = 0 }
            .onChange(of: pane.visibleItems.count) { cursor = min(cursor, max(0, pane.visibleItems.count - 1)) }
            .onChange(of: focused) {
                if focused, let current { scroller.scrollTo(current.id) }
            }
        }
    }

    private func navigate(_ press: KeyPress, scroller: ScrollViewProxy) -> KeyPress.Result {
        guard pane.isReady else { return .ignored }
        // AppKit adds function/numeric-pad flags to navigation keys.
        let modifiers = press.modifiers.intersection([.command, .option, .shift, .control])
        if press.key == .upArrow && modifiers == .command {
            if pane.path != "/" { pane.goUp() }
            return .handled
        }
        guard modifiers.isEmpty || modifiers == .shift || modifiers == [.command, .shift],
              !pane.visibleItems.isEmpty else { return .ignored }
        let previous = cursor
        let last = pane.visibleItems.count - 1
        switch press.key {
        case .upArrow: cursor = max(0, cursor - 1)
        case .downArrow: cursor = min(last, cursor + 1)
        case .home: cursor = 0
        default: cursor = last
        }
        if let current {
            scroller.scrollTo(current.id)
            if modifiers.contains(.shift) {
                extendSelection(to: cursor, from: previous, adding: modifiers.contains(.command))
            } else {
                pane.resetRange(at: cursor)
                announce(current.spokenName + (pane.selection.contains(current.id) ? ", selected" : ""))
            }
        }
        return .handled
    }

    private func select(_ press: KeyPress) -> KeyPress.Result {
        guard pane.isReady, let current else { return .ignored }
        if press.key == "a" {
            guard press.modifiers == .command else { return .ignored }
            pane.selectAll()
        } else if press.key == "y" {
            guard press.modifiers == .command, !current.isDirectory else { return .ignored }
            workspace.previewFile(current, on: side)
        } else if press.key == .space && press.modifiers == .shift {
            extendSelection(to: cursor, from: cursor, adding: false)
        } else {
            guard press.modifiers.isDisjoint(with: [.command, .option, .shift, .control]) else { return .ignored }
            if press.key == .return {
                if current.isDirectory { pane.open(current.path) }
                else { workspace.previewFile(current, on: side) }
            } else {
                toggle(current, at: cursor)
            }
        }
        return .handled
    }

    private var columns: some View {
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
        .accessibilityHidden(true)
    }

    private func row(_ item: FileItem, at index: Int) -> some View {
        let selected = pane.selection.contains(item.id)
        return FileRow(item: item, selected: selected)
            .overlay {
                if focused && index == cursor {
                    RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor, lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
            .gesture(RowClick { count, modifiers in
                guard !workspace.locked, !modifiers.contains(.control), pane.isReady, pane.visibleItems.indices.contains(index),
                      pane.visibleItems[index] == item else { return }
                focus.wrappedValue = .files(side)
                if modifiers.contains(.shift) {
                    extendSelection(to: index, from: cursor, adding: modifiers.contains(.command))
                } else if count == 2 && cursor == index && !modifiers.contains(.command) {
                    if item.isDirectory {
                        pane.open(item.path)
                    } else {
                        // Undo only our own first click. Looking at a file
                        // must leave the existing transfer selection intact.
                        if clickedRevision == pane.revision { pane.toggle(item, at: index) }
                        workspace.previewFile(item, on: side)
                    }
                } else {
                    toggle(item, at: index)
                    clickedRevision = count == 1 ? pane.revision : nil
                }
            })
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(item.spokenName)
            .accessibilityValue(item.details(selected: selected))
            .accessibilityIdentifier(side.identifier("item.\(item.name.displayPath)"))
            .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
            .accessibilityHint(selected ? "Deselect" : "Select")
            .accessibilityAction { toggle(item, at: index) }
            .accessibilityActions {
                if item.isDirectory {
                    Button("Open folder") { pane.open(item.path) }
                } else {
                    Button("Quick Look") { workspace.previewFile(item, on: side) }
                }
            }
            .contextMenu {
                if item.isDirectory {
                    Button("Open", systemImage: "folder") { pane.open(item.path) }
                } else {
                    Button("Quick Look", systemImage: "eye") { workspace.previewFile(item, on: side) }
                }
                Button(selected ? "Deselect" : "Select", systemImage: selected ? "circle" : "checkmark.circle") {
                    toggle(item, at: index)
                }
                Divider()
                Button(pane.remote == nil ? "Move to Trash…" : "Delete Permanently…",
                       systemImage: "trash", role: .destructive) {
                    workspace.requestDeletion(item, on: side)
                }
            }
    }

    private func toggle(_ item: FileItem, at index: Int) {
        guard pane.visibleItems.indices.contains(index), pane.visibleItems[index] == item else { return }
        cursor = index
        pane.toggle(item, at: index)
        announce(item.spokenName + (pane.selection.contains(item.id) ? ", selected" : ", deselected"))
    }

    private func extendSelection(to index: Int, from previous: Int, adding: Bool) {
        pane.selectRange(to: index, from: previous, adding: adding)
        cursor = index
        announce("\(pane.selection.count.formatted()) selected")
    }
}

/// A single recognizer fires immediately. A second click can open a folder
/// or preview a file without making selections wait for a double-click timer.
private struct RowClick: NSGestureRecognizerRepresentable {
    let action: (Int, NSEvent.ModifierFlags) -> Void

    final class Click: NSClickGestureRecognizer {
        private(set) var count = 1

        override func mouseDown(with event: NSEvent) {
            count = event.clickCount
            super.mouseDown(with: event)
        }
    }

    func makeNSGestureRecognizer(context: Context) -> Click { Click() }

    func handleNSGestureRecognizerAction(_ recognizer: Click, context: Context) {
        action(recognizer.count, recognizer.modifierFlags)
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
    var spokenName: String { "\(name.displayPath), \(isDirectory ? "folder" : "file")" }

    func details(selected: Bool) -> String {
        var parts = [selected ? "Selected" : "Not selected"]
        if isHidden { parts.append("Hidden") }
        if !isDirectory { parts.append(formattedSize) }
        if modified != nil { parts.append("Modified \(formattedDate)") }
        return parts.joined(separator: ", ")
    }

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
