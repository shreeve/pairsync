import SwiftUI

struct FileBrowserPane: View {
    @EnvironmentObject var theme: ThemeManager
    @ObservedObject var viewModel: FileBrowserViewModel
    let side: Side
    @AppStorage("showHidden") private var showHidden = false
    @State private var showConnectionBar = false
    @State private var itemToDelete: FileItem?
    @State private var confirmingDelete = false

    private var visibleItems: [FileItem] {
        showHidden ? viewModel.items : viewModel.items.filter { !$0.isHidden }
    }

    private var shortcutModifier: String { side == .left ? "⇧⌘" : "⌥⌘" }

    var body: some View {
        VStack(spacing: 0) {
            header

            if showConnectionBar || viewModel.remote != nil {
                connectionBar
            }

            breadcrumbs

            if viewModel.isLoading {
                loadingState
            } else if let error = viewModel.loadError {
                errorState(error)
            } else if visibleItems.isEmpty {
                emptyDirectory
            } else {
                fileList
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(theme.bg3)
                .shadow(color: theme.shadowColor, radius: 8, y: 4)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(
                    viewModel.remote != nil
                        ? LinearGradient(colors: [.green.opacity(0.5), .green.opacity(0.2)], startPoint: .top, endPoint: .bottom)
                        : LinearGradient(colors: [theme.border1, theme.border2], startPoint: .top, endPoint: .bottom),
                    lineWidth: viewModel.remote != nil ? 2 : 1
                )
        )
        .padding(10)
        .alert(viewModel.remote == nil ? "Move to Trash?" : "Delete Permanently?",
               isPresented: $confirmingDelete, presenting: itemToDelete) { item in
            Button("Cancel", role: .cancel) {}
            Button(viewModel.remote == nil ? "Move to Trash" : "Delete", role: .destructive) { viewModel.delete(item) }
        } message: { item in
            if let host = viewModel.remote?.name {
                Text("\"\(item.name)\" will be deleted from \(host). This can't be undone.")
            } else {
                Text("\"\(item.name)\" will be moved to the Trash.")
            }
        }
        .alert("Delete Failed", isPresented: Binding(get: { viewModel.actionError != nil },
                                                     set: { if !$0 { viewModel.actionError = nil } })) {
            Button("OK") {}
        } message: {
            Text(viewModel.actionError ?? "")
        }
        .onReceive(NotificationCenter.default.publisher(for: .selectAll)) { note in
            if note.object as? Side == side { selectAll() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .selectNone)) { note in
            if note.object as? Side == side { viewModel.selection.removeAll() }
        }
        .onChange(of: showHidden) {
            // Never sync items the user can no longer see.
            if !showHidden { viewModel.selection.subtract(viewModel.items.filter(\.isHidden).map(\.id)) }
        }
    }

    private func selectAll() {
        viewModel.selection = Set(visibleItems.map(\.id))
    }

    private var header: some View {
        HStack {
            // Title with connection indicator
            HStack(spacing: 6) {
                if viewModel.remote != nil {
                    Circle()
                        .fill(.green)
                        .frame(width: 6, height: 6)
                }
                Text(viewModel.remote?.name ?? "Local")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(theme.text2)
                    .lineLimit(1)
            }

            Spacer()

            HStack(spacing: 2) {
                // SSH toggle button - server icon
                Button {
                    if viewModel.remote != nil {
                        viewModel.disconnect()
                        showConnectionBar = false
                    } else {
                        showConnectionBar.toggle()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "server.rack")
                            .font(.system(size: 10, weight: .medium))
                        Text("SSH")
                            .font(.system(size: 9, weight: .semibold))
                    }
                    .foregroundColor(viewModel.remote != nil ? .green : (showConnectionBar ? .cyan : theme.textMuted))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 4)
                            .fill(viewModel.remote != nil ? Color.green.opacity(0.15) : (showConnectionBar ? Color.cyan.opacity(0.15) : theme.hoverBg))
                    )
                }
                .buttonStyle(.plain)
                .help(viewModel.remote != nil ? "Disconnect" : "Browse a remote host over SSH")

                Divider().frame(height: 14).padding(.horizontal, 2)

                IconButton(icon: "chevron.left", disabled: viewModel.path == "/", tooltip: "Enclosing Folder") { viewModel.goUp() }
                IconButton(icon: "house", disabled: false, tooltip: "Home") { viewModel.goHome() }
                IconButton(icon: "arrow.clockwise", disabled: false, tooltip: "Refresh") { viewModel.refresh() }

                Divider().frame(height: 14).padding(.horizontal, 2)

                IconButton(icon: "checkmark.circle", disabled: visibleItems.isEmpty, tooltip: "Select All (\(shortcutModifier)A)") {
                    selectAll()
                }
                IconButton(icon: "circle", disabled: viewModel.selection.isEmpty, tooltip: "Select None (\(shortcutModifier)D)") {
                    viewModel.selection.removeAll()
                }

                if viewModel.remote == nil {
                    Divider().frame(height: 14).padding(.horizontal, 2)
                    IconButton(icon: "folder.badge.plus", disabled: false, tooltip: "Choose Folder…") { viewModel.chooseLocalFolder() }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(theme.bg4)
    }

    private var connectionBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if viewModel.isConnecting {
                    ProgressView()
                        .scaleEffect(0.5)
                        .frame(width: 14, height: 14)
                } else {
                    Image(systemName: "server.rack")
                        .font(.system(size: 10))
                        .foregroundColor(viewModel.remote != nil ? .green : .cyan)
                }

                TextField("user@hostname", text: $viewModel.hostInput)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(theme.text1)
                    .disabled(viewModel.remote != nil || viewModel.isConnecting)
                    .onSubmit { viewModel.connect() }

                if viewModel.remote != nil {
                    Button("Disconnect") {
                        viewModel.disconnect()
                        showConnectionBar = false
                    }
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(.red)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Color.red.opacity(0.15)))
                    .buttonStyle(.plain)
                } else if viewModel.isConnecting {
                    Text("Connecting")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.orange)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Color.orange.opacity(0.15)))

                    Button {
                        viewModel.cancelConnect()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundColor(theme.textMuted)
                    }
                    .buttonStyle(.plain)
                    .help("Cancel")
                } else {
                    Button("Connect") {
                        viewModel.connect()
                    }
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Color.green.opacity(0.8)))
                    .buttonStyle(.plain)
                    .disabled(viewModel.hostInput.isEmpty)
                    .keyboardShortcut(.return, modifiers: .command)

                    Button {
                        showConnectionBar = false
                        viewModel.hostInput = ""
                        viewModel.connectError = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundColor(theme.textMuted)
                    }
                    .buttonStyle(.plain)
                }
            }

            if let error = viewModel.connectError {
                Text(error)
                    .font(.system(size: 10))
                    .foregroundColor(.red)
                    .textSelection(.enabled)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(theme.bg5)
    }

    private var breadcrumbs: some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    if viewModel.remote != nil {
                        Image(systemName: "server.rack")
                            .font(.system(size: 9))
                            .foregroundColor(.green)
                    }

                    let crumbs = viewModel.breadcrumbs
                    ForEach(Array(crumbs.enumerated()), id: \.element.path) { i, crumb in
                        if i > 0 {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundColor(theme.textMuted.opacity(0.5))
                        }
                        BreadcrumbButton(name: crumb.name, isLast: i == crumbs.count - 1) {
                            viewModel.open(crumb.path)
                        }
                    }
                    Spacer()
                }
                .padding(.horizontal, 14)
            }

            // Select All / None
            HStack(spacing: 4) {
                Button("All") { selectAll() }
                    .font(.system(size: 9, weight: .medium))
                    .foregroundColor(theme.textMuted)
                    .buttonStyle(.plain)

                Text("·")
                    .font(.system(size: 9))
                    .foregroundColor(theme.textMuted.opacity(0.5))

                Button("None") { viewModel.selection.removeAll() }
                    .font(.system(size: 9, weight: .medium))
                    .foregroundColor(theme.textMuted)
                    .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
        }
        .frame(height: 36)
        .background(theme.bg5)
    }

    private var fileList: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(visibleItems) { item in
                    FileRow(
                        item: item,
                        isSelected: viewModel.selection.contains(item.id),
                        onTap: { viewModel.selection.formSymmetricDifference([item.id]) },
                        onDoubleTap: { if item.isDirectory { viewModel.open(item.path) } }
                    )
                    .contextMenu {
                        Button {
                            viewModel.open(item.path)
                        } label: {
                            Label("Open", systemImage: "folder")
                        }
                        .disabled(!item.isDirectory)

                        Divider()

                        Button {
                            viewModel.selection.formSymmetricDifference([item.id])
                        } label: {
                            Label(viewModel.selection.contains(item.id) ? "Deselect" : "Select",
                                  systemImage: viewModel.selection.contains(item.id) ? "checkmark.circle.fill" : "circle")
                        }

                        Divider()

                        Button(role: .destructive) {
                            itemToDelete = item
                            confirmingDelete = true
                        } label: {
                            Label(viewModel.remote == nil ? "Move to Trash" : "Delete", systemImage: "trash")
                        }
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func errorState(_ message: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 32))
                .foregroundColor(.orange.opacity(0.7))
            Text("Can't Open Folder")
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(theme.text2)
            Text(message)
                .font(.system(size: 11))
                .foregroundColor(theme.textMuted)
                .multilineTextAlignment(.center)
                .textSelection(.enabled)
                .padding(.horizontal, 20)
            Button("Try Again") { viewModel.refresh() }
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 4).fill(Color.cyan))
                .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyDirectory: some View {
        VStack(spacing: 10) {
            Image(systemName: "folder")
                .font(.system(size: 32))
                .foregroundColor(theme.textMuted.opacity(0.4))
            Text("Empty Directory")
                .font(.system(size: 13))
                .foregroundColor(theme.textMuted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var loadingState: some View {
        VStack(spacing: 10) {
            ProgressView().scaleEffect(0.7).tint(.cyan)
            Text("Loading...")
                .font(.system(size: 12))
                .foregroundColor(theme.textMuted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Components

struct IconButton: View {
    @EnvironmentObject var theme: ThemeManager
    let icon: String
    let disabled: Bool
    let tooltip: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(
                    disabled ? theme.textMuted.opacity(0.25) : (isHovered ? theme.text1 : theme.textMuted)
                )
                .frame(width: 22, height: 22)
                .background(RoundedRectangle(cornerRadius: 5).fill(isHovered && !disabled ? theme.hoverBg : .clear))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { isHovered = $0 }
        .help(tooltip)
    }
}

struct BreadcrumbButton: View {
    @EnvironmentObject var theme: ThemeManager
    let name: String
    let isLast: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(name)
                .font(.system(size: 12, weight: isLast ? .semibold : .medium, design: .monospaced))
                .foregroundColor(isLast ? .cyan : (isHovered ? theme.text1 : theme.text3))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 4).fill(isHovered ? theme.hoverBg : .clear))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

struct FileRow: View {
    @EnvironmentObject var theme: ThemeManager
    let item: FileItem
    let isSelected: Bool
    let onTap: () -> Void
    let onDoubleTap: () -> Void
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 10) {
            // Selection indicator
            ZStack {
                Image(systemName: item.icon)
                    .font(.system(size: 13))
                    .foregroundColor(isSelected ? .cyan : item.iconColor)

                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 8))
                        .foregroundColor(.cyan)
                        .offset(x: 8, y: 6)
                }
            }
            .frame(width: 18)

            Text(item.name)
                .font(.system(size: 12))
                .foregroundColor(theme.text2)
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer()

            Text(item.formattedSize)
                .font(.system(size: 10, design: .monospaced))
                .foregroundColor(theme.textMuted)
                .frame(width: 60, alignment: .trailing)

            Text(item.formattedDate)
                .font(.system(size: 10, design: .monospaced))
                .foregroundColor(theme.textMuted)
                .frame(width: 130, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 5)
                .fill(isSelected ? theme.selectedBg : (isHovered ? theme.hoverBg : .clear))
                .padding(.horizontal, 6)
        )
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .simultaneousGesture(
            TapGesture(count: 2).onEnded { onDoubleTap() }
        )
        .simultaneousGesture(
            TapGesture(count: 1).onEnded { onTap() }
        )
    }
}
