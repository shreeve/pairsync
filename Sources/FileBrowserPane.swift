import SwiftUI

struct FileBrowserPane: View {
    @Environment(Workspace.self) private var workspace
    let side: Side
    @FocusState private var hostFocused: Bool

    private var pane: FileBrowserViewModel { workspace.browser(side) }
    private var isSource: Bool { workspace.source === pane }

    var body: some View {
        VStack(spacing: 0) {
            header
            if pane.editingConnection { connectionBar }
            Divider()
            breadcrumbs
            Divider()
            Group {
                if pane.isLoading {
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
                    FileList(pane: pane, side: side)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .disabled(pane.editingConnection)
            Divider()
            footer
        }
        .background(.background)
        .clipShape(.rect(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(pane.remote == nil ? Color.primary.opacity(0.12) : .green.opacity(0.55),
                              lineWidth: pane.remote == nil ? 1 : 1.5)
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(side.rawValue) pane, \(isSource ? "source" : "destination")")
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: pane.remote == nil ? "desktopcomputer" : "server.rack")
                .font(.title2)
                .foregroundStyle(pane.remote == nil ? Color.secondary : .green)
            VStack(alignment: .leading, spacing: 2) {
                Text(isSource ? "Source" : "Destination")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(isSource ? Color.accentColor : .secondary)
                Text(pane.remote?.name ?? "This Mac")
                    .font(.headline).lineLimit(1).truncationMode(.middle)
                    .help(pane.endpoint.label.displayPath)
            }
            Spacer()
            HStack(spacing: 12) {
                icon("arrow.up", "Enclosing Folder", disabled: pane.path == "/", action: pane.goUp)
                icon("house", "Home", action: pane.goHome)
                if pane.remote == nil { icon("folder", "Choose Folder…", action: chooseFolder) }
                icon("arrow.clockwise", "Refresh", action: pane.refresh)
            }
            .buttonStyle(.borderless)
            .disabled(pane.editingConnection)
            Divider().frame(height: 18)
            Button(pane.remote == nil ? "SSH" : "Disconnect") {
                if pane.remote != nil {
                    pane.disconnect()
                } else if pane.editingConnection {
                    pane.cancelConnect()
                } else {
                    pane.beginConnection()
                    hostFocused = true
                }
            }
            .help(pane.remote == nil ? "Connect to a remote host" : "Return to the previous local folder")
            .controlSize(.small)
            .disabled(pane.isConnecting)
        }
        .padding(.horizontal, 14)
        .frame(height: 58)
    }

    private func icon(_ name: String, _ title: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, systemImage: name).labelStyle(.iconOnly) }
            .help(title).disabled(disabled)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Select"
        panel.directoryURL = URL(fileURLWithPath: pane.path)
        if panel.runModal() == .OK, let url = panel.url { pane.open(url.path) }
    }

    private var connectionBar: some View {
        @Bindable var pane = pane
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                TextField("user@host or SSH alias", text: $pane.hostInput)
                    .font(.body.monospaced())
                    .focused($hostFocused)
                    .onSubmit { pane.connect() }
                    .disabled(pane.isConnecting)
                if pane.isConnecting {
                    ProgressView().controlSize(.small)
                } else {
                    Button("Connect") { pane.connect() }
                        .disabled(pane.hostInput.isEmpty)
                }
                Button("Cancel", action: pane.cancelConnect)
                    .keyboardShortcut(.cancelAction)
            }
            if let error = pane.connectError {
                Text(error).foregroundStyle(.red).font(.callout).textSelection(.enabled)
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
    }

    private var breadcrumbs: some View {
        ScrollViewReader { scroller in
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(pane.breadcrumbs, id: \.path) { crumb in
                        if crumb.path != "/" {
                            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                        }
                        Button { pane.open(crumb.path) } label: {
                            Text(crumb.name.displayPath).lineLimit(1).fontWeight(crumb.path == pane.path ? .semibold : .regular)
                        }
                        .buttonStyle(.plain)
                        .help(crumb.path.displayPath)
                        .id(crumb.path)
                    }
                }
                .padding(.horizontal, 14)
            }
            .scrollIndicators(.hidden)
            .onChange(of: pane.path, initial: true) { scroller.scrollTo(pane.path, anchor: .trailing) }
        }
        .font(.callout)
        .frame(height: 34)
        .background(.quaternary.opacity(0.35))
        .disabled(pane.editingConnection)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Text(pane.visibleItems.count == 1 ? "1 item" : "\(pane.visibleItems.count) items")
                .foregroundStyle(.secondary)
            if pane.hiddenCount > 0 {
                Button("\(pane.hiddenCount) hidden") { workspace.showHidden = true }
                    .help("Show hidden files")
            }
            Spacer()
            if pane.selectionNeedsReview {
                Button("Use Entire Folder", action: pane.deselectAll)
                    .help("The previous selection is no longer visible. Clear it to sync the entire folder.")
            } else if !pane.selection.isEmpty {
                Text("\(pane.selection.count) selected").fontWeight(.medium)
            }
            Button("All", action: pane.selectAll).disabled(pane.visibleItems.isEmpty)
            if !pane.selectionNeedsReview {
                Button("None", action: pane.deselectAll).disabled(pane.selection.isEmpty)
            }
        }
        .font(.callout)
        .buttonStyle(.borderless)
        .lineLimit(1)
        .padding(.horizontal, 14)
        .frame(height: 34)
        .disabled(!pane.isReady)
    }
}
