import SwiftUI

extension Side {
    func identifier(_ name: String) -> String { "\(rawValue.lowercased()).\(name)" }
}

extension FileBrowserViewModel {
    func chooseFolder() {
        guard remote == nil, !editingConnection else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Select"
        panel.directoryURL = URL(fileURLWithPath: displayedEndpoint.dir, isDirectory: true)
        if panel.runModal() == .OK, let url = panel.url { open(url.path) }
    }
}

struct FileBrowserPane: View {
    @Environment(Workspace.self) private var workspace
    let side: Side
    let focus: WorkspaceFocusBinding

    private var pane: FileBrowserViewModel { workspace.browser(side) }
    private var endpoint: SyncEndpoint { pane.displayedEndpoint }
    private var size: BrowserSize { workspace.browserSize }
    private var isSource: Bool { workspace.source === pane }

    var body: some View {
        VStack(spacing: 0) {
            header
            breadcrumbs
            Hairline()
            FileList(pane: pane, side: side, focus: focus)
                .allowsHitTesting(!pane.isLoading && !pane.hasPreviousListing)
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Ink.canvas)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(side.rawValue) pane, \(endpoint.machine.displayPath), \(isSource ? "source" : "destination")")
        .accessibilityIdentifier(side.identifier("pane"))
        .onChange(of: pane.editingConnection) {
            if !pane.editingConnection { focus.wrappedValue = .files(side) }
        }
        .onChange(of: pane.loadError) {
            if let message = pane.loadError { announce("\(side.rawValue) pane. \(message)") }
        }
    }

    private var header: some View {
        GeometryReader { bounds in
            HStack(spacing: 8) {
                Group {
                    if pane.showsLoadingIndicator {
                        ProgressView().controlSize(.small)
                            .accessibilityLabel("Opening \(pane.endpoint.folderName)")
                    } else {
                        FileIcon(size: size.points(32, 38, 44))
                    }
                }
                .frame(width: size.points(30, 34, 40))
                VStack(alignment: .leading, spacing: 2) {
                    Text(isSource ? endpoint.machine.displayPath : "To · \(endpoint.machine.displayPath)")
                        .font(.system(size: size.points(11, 11, 12), weight: .semibold))
                        .foregroundStyle(isSource ? Ink.secondary : Ink.link)
                        .lineLimit(1).truncationMode(.middle)
                        .help(endpoint.machine.displayPath)
                        .accessibilityIdentifier(side.identifier("machine"))
                    Menu {
                        ForEach(pane.breadcrumbs.reversed(), id: \.path) { crumb in
                            Button(crumb.path.displayPath) { pane.open(crumb.path) }
                        }
                    } label: {
                        HStack(spacing: 9) {
                            Text(pane.folderName)
                                .font(.system(size: size.points(17, 19, 21), weight: .semibold))
                                .foregroundStyle(Ink.text)
                                .lineLimit(1).truncationMode(.middle)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 11, weight: .semibold)).foregroundStyle(Ink.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                    .controlFocus()
                    .help(endpoint.label.displayPath)
                    .accessibilityLabel(endpoint.label.displayPath)
                    .accessibilityIdentifier(side.identifier("host"))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                navigation(compact: bounds.size.width < 515)
            }
            .padding(.horizontal, 24)
            .frame(height: size.points(44, 52, 60))
            .padding(.top, size.points(6, 8, 11))
        }
        .frame(height: size.points(48, 58, 69))
    }

    private func navigation(compact: Bool) -> some View {
        HStack(spacing: 6) {
            icon("arrow.up", "Enclosing Folder", disabled: endpoint.dir == "/") {
                pane.open((endpoint.dir as NSString).deletingLastPathComponent)
            }
            if compact {
                Menu {
                    Button("Home", systemImage: "house", action: pane.goHome)
                    if pane.remote == nil {
                        Button("Choose Folder…", systemImage: "folder", action: pane.chooseFolder)
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.button).menuIndicator(.hidden)
                .accessibilityLabel("More folders")
            } else {
                icon("house", "Home", action: pane.goHome)
                if pane.remote == nil { icon("folder", "Choose Folder…", action: pane.chooseFolder) }
            }
            icon("arrow.clockwise", "Refresh", action: pane.refresh)
            Ink.edge.frame(width: 1, height: 21).padding(.leading, 5).padding(.trailing, 12)
            Button {
                if pane.remote != nil { pane.disconnect() } else { pane.beginConnection() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: pane.remote == nil ? "terminal" : "lock")
                    Text(pane.remote == nil ? "SSH" : "Disconnect")
                }
                .font(.system(size: size.points(12, 12, 13)))
                .frame(width: pane.remote == nil ? 78 : 122)
            }
            .keyboardShortcut("k", modifiers: [.command, side == .left ? .shift : .option])
            .help(pane.remote == nil ? "Connect to a remote host" : "Return to the previous local folder")
            .accessibilityLabel("\(pane.remote == nil ? "SSH" : "Disconnect"), \(side.rawValue) pane")
            .accessibilityIdentifier(side.identifier("ssh"))
            .buttonStyle(ToolStyle(tint: Ink.text, raised: true))
        }
        .fixedSize()
        .font(.system(size: 15))
        .buttonStyle(ToolStyle())
    }

    private func icon(_ name: String, _ title: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, systemImage: name).labelStyle(.iconOnly) }
            .accessibilityIdentifier(side.identifier(name))
            .accessibilityLabel("\(title), \(side.rawValue) pane")
            .help(title).disabled(disabled)
    }

    private var breadcrumbs: some View {
        let components = endpoint.components
        let crumbs = components.count > 4 ? Array(pane.breadcrumbs.dropFirst()) : components
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 9) {
                host
                ForEach(crumbs, id: \.path) { crumb in
                    separator
                    breadcrumb(crumb)
                }
            }
            HStack(spacing: 9) {
                host
                if crumbs.count > 1 {
                    separator
                    Menu {
                        ForEach(components.dropLast(), id: \.path) { crumb in
                            Button(crumb.path.displayPath) { pane.open(crumb.path) }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain)
                    .controlFocus()
                    .accessibilityLabel("Enclosing folders")
                }
                if let last = crumbs.last {
                    separator
                    breadcrumb(last)
                }
            }
        }
        .font(.system(size: size.points(12, 12, 13)))
        .foregroundStyle(Ink.secondary)
        .lineLimit(1).truncationMode(.middle)
        .padding(.horizontal, 25)
        .frame(maxWidth: .infinity, minHeight: size.points(29, 34, 40), maxHeight: size.points(29, 34, 40), alignment: .leading)
        .help(endpoint.label.displayPath)
        .buttonStyle(.plain)
    }

    private var separator: some View {
        Image(systemName: "chevron.right").font(.system(size: 9)).foregroundStyle(Ink.muted)
            .accessibilityHidden(true)
    }

    private var host: some View {
        Button { pane.open("/") } label: {
            HStack(spacing: 8) {
                Image(systemName: endpoint.host == nil ? "desktopcomputer" : "terminal")
                if let route = endpoint.host?.ssh.thunderbolt {
                    Label("Thunderbolt", systemImage: "bolt.fill")
                        .font(.system(size: size.points(10, 11, 12), weight: .medium))
                        .foregroundStyle(Ink.link)
                        .fixedSize()
                        .help("Thunderbolt Bridge  ·  \(route.local) → \(route.peer)")
                } else if endpoint.host?.isThisMac == true {
                    Label("This Mac", systemImage: "desktopcomputer")
                        .font(.system(size: size.points(10, 11, 12), weight: .medium))
                        .fixedSize()
                        .help("SSH is connected to this Mac. Disconnect to use a local folder.")
                }
            }
        }
        .controlFocus()
        .accessibilityLabel("Open the root folder on \(endpoint.machine.displayPath)")
        .help("Open the root folder on \(endpoint.machine.displayPath)")
    }

    private func breadcrumb(_ crumb: (name: String, path: String)) -> some View {
        let current = crumb.path == endpoint.dir
        return Button { pane.open(crumb.path) } label: {
            Text(crumb.name.displayPath).fontWeight(current ? .semibold : .regular)
                .foregroundStyle(current ? Ink.text : Ink.secondary)
        }
        .controlFocus()
        .help(crumb.path.displayPath)
        .accessibilityAddTraits(current ? .isSelected : [])
    }

    private var footer: some View {
        let count = pane.visibleItems.count
        let selected = pane.displayedSelection.count
        return HStack(spacing: 5) {
            Text(!pane.hasListing ? "—" : count == 1 ? "1 item" : "\(count.formatted()) items")
                .accessibilityIdentifier(side.identifier("count"))
            if pane.hiddenCount > 0 {
                Button("· \(pane.hiddenCount.formatted()) hidden") { workspace.showHidden = true }
                    .help("Show hidden files")
                    .disabled(!pane.isReady)
            }
            Spacer(minLength: 4)
            if selected > 0 {
                Text("\(selected.formatted()) selected")
                    .fontWeight(.semibold).foregroundStyle(Ink.link)
                    .accessibilityIdentifier(side.identifier("selected"))
            }
            Spacer(minLength: 4)
            Button("All", action: pane.selectAll)
                .foregroundStyle(count > 0 ? Ink.link : Ink.secondary)
                .accessibilityLabel("Select all, \(side.rawValue) pane")
                .disabled(!pane.isReady || count == 0)
            Button("None", action: pane.deselectAll)
                .foregroundStyle(selected > 0 ? Ink.link : Ink.secondary)
                .padding(.leading, 24)
                .accessibilityLabel("Deselect all, \(side.rawValue) pane")
                .disabled(!pane.isReady || selected == 0)
        }
        .font(.system(size: size.points(12, 12, 13)))
        .foregroundStyle(Ink.secondary)
        .buttonStyle(TotalStyle())
        .lineLimit(1)
        .padding(.horizontal, 25)
        .frame(height: size.statusHeight)
        .overlay(alignment: .top) { Hairline().padding(.horizontal, 17) }
    }
}

/// During a short load the old footer should remain pixel-identical even
/// though its buttons are already inactive for mouse, keyboard and VoiceOver.
private struct TotalStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .fontWeight(.semibold)
            .opacity(configuration.isPressed ? 0.65 : 1)
            .overlay { FocusOutline() }
    }
}

private extension SyncEndpoint {
    var components: [(name: String, path: String)] {
        var prefix = ""
        return dir.split(separator: "/").map { name in
            prefix += "/" + name
            return (String(name), prefix)
        }
    }
}
