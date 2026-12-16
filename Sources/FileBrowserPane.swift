import SwiftUI

extension Side {
    func identifier(_ name: String) -> String { "\(rawValue.lowercased()).\(name)" }
}

struct FileBrowserPane: View {
    @Environment(Workspace.self) private var workspace
    let side: Side
    let focus: WorkspaceFocusBinding

    private var pane: FileBrowserViewModel { workspace.browser(side) }
    private var isSource: Bool { workspace.source === pane }
    private var otherPane: FileBrowserViewModel { workspace.browser(side == .left ? .right : .left) }

    var body: some View {
        VStack(spacing: 0) {
            header
            if pane.editingConnection { connectionBar }
            Divider()
            breadcrumbs
            Divider()
            FileList(pane: pane, side: side, focus: focus)
                .disabled(pane.editingConnection || pane.isLoading)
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
        .accessibilityIdentifier(side.identifier("pane"))
        .onChange(of: pane.editingConnection) {
            if !pane.editingConnection { focus.wrappedValue = .files(side) }
        }
        .onChange(of: pane.connectError) {
            guard let error = pane.connectError else { return }
            focus.wrappedValue = .address(side)
            announce(error.localizedDescription)
        }
        .onChange(of: pane.loadError) {
            if let message = pane.loadError { announce("\(side.rawValue) pane. \(message)") }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: pane.remote == nil ? "desktopcomputer" : "server.rack")
                .font(.title2)
                .foregroundStyle(pane.remote == nil ? Color.secondary : .green)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(isSource ? "Source" : "Destination")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(isSource ? Color.accentColor : .secondary)
                Text(pane.remote?.name ?? "This Mac")
                    .font(.headline).lineLimit(1).truncationMode(.middle)
                    .help(pane.endpoint.label.displayPath)
                    .accessibilityIdentifier(side.identifier("host"))
            }
            Spacer()
            if pane.isLoading && !pane.visibleItems.isEmpty {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("Refreshing folder")
            }
            HStack(spacing: 2) {
                icon("arrow.up", "Enclosing Folder", disabled: pane.path == "/", action: pane.goUp)
                icon("house", "Home", action: pane.goHome)
                if pane.remote == nil { icon("folder", "Choose Folder…", action: chooseFolder) }
                icon("arrow.clockwise", "Refresh", action: pane.refresh)
            }
            .buttonStyle(PaneButtonStyle())
            .disabled(pane.editingConnection)
            Divider().frame(height: 18)
            Button(pane.remote == nil ? "SSH" : "Disconnect") {
                if pane.remote != nil {
                    pane.disconnect()
                } else if pane.editingConnection {
                    pane.cancelConnect()
                } else {
                    pane.beginConnection()
                }
            }
            .keyboardShortcut("k", modifiers: [.command, side == .left ? .shift : .option])
            .help(pane.remote == nil ? "Connect to a remote host" : "Return to the previous local folder")
            .accessibilityLabel("\(pane.remote == nil ? "SSH" : "Disconnect"), \(side.rawValue) pane")
            .accessibilityIdentifier(side.identifier("ssh"))
            .controlSize(.small)
            .buttonStyle(PaneButtonStyle(textButton: true))
            .disabled(pane.isConnecting || otherPane.editingConnection)
        }
        .padding(.horizontal, 14)
        .frame(height: 58)
    }

    private func icon(_ name: String, _ title: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, systemImage: name).labelStyle(.iconOnly) }
            .accessibilityIdentifier(side.identifier(name))
            .accessibilityLabel("\(title), \(side.rawValue) pane")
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
                    .focused(focus, equals: .address(side))
                    .accessibilityLabel("SSH address, \(side.rawValue) pane")
                    .accessibilityIdentifier(side.identifier("address"))
                    .task {
                        // Wait until the new text field joins the window's focus chain.
                        await Task.yield()
                        if !Task.isCancelled { focus.wrappedValue = .address(side) }
                    }
                    .onSubmit { pane.connect() }
                    .disabled(pane.isConnecting)
                if pane.isConnecting {
                    ProgressView().controlSize(.small).accessibilityLabel("Connecting")
                } else {
                    Button("Connect") { pane.connect() }
                        .accessibilityIdentifier(side.identifier("connect"))
                        .disabled(pane.hostInput.isEmpty)
                }
                Button("Cancel", action: pane.cancelConnect)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier(side.identifier("cancel"))
            }
            if let error = pane.connectError {
                ConnectionErrorView(issue: error, side: side)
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
                                .accessibilityHidden(true)
                        }
                        Button { pane.open(crumb.path) } label: {
                            Text(crumb.name.displayPath).lineLimit(1).fontWeight(crumb.path == pane.path ? .semibold : .regular)
                        }
                        .buttonStyle(.plain)
                        .help(crumb.path.displayPath)
                        .accessibilityLabel(crumb.path == "/" ? "Root folder" : crumb.name == "~" && crumb.path == pane.home
                                            ? "Home folder" : crumb.name.displayPath)
                        .accessibilityAddTraits(crumb.path == pane.path ? .isSelected : [])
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
                .accessibilityIdentifier(side.identifier("count"))
            if pane.hiddenCount > 0 {
                Button("\(pane.hiddenCount) hidden") { workspace.showHidden = true }
                    .help("Show hidden files")
            }
            Spacer()
            if !pane.selection.isEmpty {
                Text("\(pane.selection.count) selected").fontWeight(.medium)
                    .accessibilityIdentifier(side.identifier("selected"))
            }
            Button("All", action: pane.selectAll)
                .accessibilityLabel("Select all, \(side.rawValue) pane")
                .disabled(pane.visibleItems.isEmpty)
            Button("None", action: pane.deselectAll)
                .accessibilityLabel("Deselect all, \(side.rawValue) pane")
                .disabled(pane.selection.isEmpty)
        }
        .font(.callout)
        .buttonStyle(.borderless)
        .lineLimit(1)
        .padding(.horizontal, 14)
        .frame(height: 34)
        .disabled(!pane.isReady)
    }
}

private struct PaneButtonStyle: ButtonStyle {
    var textButton = false

    func makeBody(configuration: Configuration) -> some View {
        Chrome(label: configuration.label, textButton: textButton, pressed: configuration.isPressed)
    }

    private struct Chrome: View {
        let label: ButtonStyleConfiguration.Label
        let textButton: Bool
        let pressed: Bool
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var hovered = false

        var body: some View {
            let active = enabled && (hovered || pressed)
            label
                .font(textButton ? .callout.weight(.medium) : .body)
                .padding(.horizontal, textButton ? 10 : 0)
                .frame(minWidth: textButton ? 42 : 26, minHeight: 26)
                .foregroundStyle(active ? Color.accentColor : textButton ? .primary : .secondary)
                .background {
                    RoundedRectangle(cornerRadius: 7)
                        .fill(active ? Color.accentColor.opacity(pressed ? 0.24 : 0.13) :
                                Color.primary.opacity(textButton ? 0.075 : 0))
                }
                .opacity(enabled ? 1 : 0.4)
                .contentShape(Rectangle())
                .onHover { hovered = $0 }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: active)
        }
    }
}

private struct ConnectionErrorView: View {
    let issue: SSHConnectionIssue
    let side: Side
    @State private var showDetails = false

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(issue.title).fontWeight(.semibold).lineLimit(2).truncationMode(.middle)
                Text(issue.guidance).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(side.identifier("issue"))
            Spacer(minLength: 0)
            if !issue.detail.isEmpty {
                Button("Details") { showDetails = true }
                    .accessibilityLabel("SSH details")
                    .accessibilityIdentifier(side.identifier("details"))
                    .popover(isPresented: $showDetails) {
                        ScrollView {
                            Text(issue.detail).font(.callout.monospaced()).textSelection(.enabled)
                        }
                        .frame(width: 380, height: 160)
                        .padding(14)
                    }
            }
        }
        .font(.callout)
    }
}
