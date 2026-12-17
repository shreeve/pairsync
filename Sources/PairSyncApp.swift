import SwiftUI

@main
struct PairSyncApp: App {
    @State private var workspace = Workspace()
    @AppStorage("appTheme") private var theme: AppTheme = .system

    var body: some Scene {
        Window("PairSync", id: "main") {
            ContentView()
                .environment(workspace)
                .modifier(KeyboardFocus())
                .onAppear { workspace.updates.start() }
                .onChange(of: theme, initial: true) { theme.apply() }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    workspace.stop()
                }
        }
        .defaultSize(width: 1224, height: 760)
        .windowStyle(.hiddenTitleBar)
        .commands { PairSyncCommands(workspace: workspace) }
    }
}

struct PairSyncCommands: Commands {
    @Bindable var workspace: Workspace
    @FocusedValue(\.paneFocus) private var paneFocus

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            if workspace.updates.available {
                Button("Check for Updates…") { workspace.updates.check() }
                    .disabled(!workspace.updates.canCheck)
                    .accessibilityIdentifier("checkForUpdates")
            }
        }
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { workspace.showingSettings = true }
                .keyboardShortcut(",")
                .disabled(workspace.locked)
        }
        CommandGroup(before: .toolbar) {
            Menu("View Size") {
                Picker("View Size", selection: $workspace.browserSize) {
                    ForEach(BrowserSize.allCases, id: \.self) { size in
                        Text(size.rawValue).tag(size)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            .disabled(workspace.locked)
            Button("Smaller") { workspace.browserSize = workspace.browserSize.smaller }
                .keyboardShortcut("-")
                .disabled(workspace.locked || workspace.browserSize == .small)
            Button("Larger") { workspace.browserSize = workspace.browserSize.larger }
                .keyboardShortcut("+")
                .disabled(workspace.locked || workspace.browserSize == .large)
            Divider()
            Toggle("Show Hidden Files", isOn: $workspace.showHidden)
                .keyboardShortcut(".", modifiers: [.command, .shift])
                .disabled(workspace.locked)
            Divider()
        }
        CommandMenu("Selection") {
            ForEach([Side.left, .right], id: \.self) { side in
                Button("Focus \(side.rawValue) Pane") {
                    paneFocus?.wrappedValue = workspace.browser(side).editingConnection ? .address(side) : .files(side)
                }
                    .keyboardShortcut(side == .left ? "1" : "2")
                    .disabled(workspace.locked || paneFocus == nil)
            }
            Divider()
            selection(.left, all: true)
            selection(.right, all: true)
            Divider()
            selection(.left, all: false)
            selection(.right, all: false)
        }
        CommandMenu("Sync") {
            sync(.mirror, .leftToRight)
            sync(.update, .leftToRight)
            Divider()
            sync(.mirror, .rightToLeft)
            sync(.update, .rightToLeft)
            Divider()
            Button("Undo Last Sync…") { workspace.undoLastSync() }
                .keyboardShortcut("z", modifiers: [.command, .option])
                .disabled(workspace.locked || !workspace.hasUndo)
            Button("Show Recovery Files") { workspace.showRecoveryFiles() }
                .disabled(workspace.locked)
        }
    }

    private func selection(_ side: Side, all: Bool) -> some View {
        let pane = workspace.browser(side)
        return Button("\(all ? "Select" : "Deselect") All – \(side.rawValue) Pane") {
            if all { pane.selectAll() } else { pane.deselectAll() }
        }
        .keyboardShortcut(all ? "a" : "n", modifiers: [.command, side == .left ? .shift : .option])
        .disabled(workspace.locked || !pane.isReady || (all ? pane.visibleItems.isEmpty : pane.selection.isEmpty))
    }

    private func sync(_ mode: SyncMode, _ direction: SyncDirection) -> some View {
        Button("Preview \(mode.rawValue) \(direction.arrow)…") {
            workspace.preview(mode, direction: direction)
        }
        .keyboardShortcut(mode == .mirror ? "f" : "s", modifiers: [.command, direction == .leftToRight ? .shift : .option])
        .disabled(!workspace.canPreview)
    }
}
