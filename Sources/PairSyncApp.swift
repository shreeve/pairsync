import SwiftUI

@main
struct PairSyncApp: App {
    @StateObject private var syncManager = SyncManager()
    @StateObject private var theme = ThemeManager()
    @AppStorage("showHidden") private var showHidden = false

    var body: some Scene {
        // One window: menu commands act on "the" panes, and the log is app-wide.
        Window("PairSync", id: "main") {
            ContentView()
                .environmentObject(syncManager)
                .environmentObject(theme)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1400, height: 900)
        .commands {
            CommandGroup(before: .toolbar) {
                Toggle("Show Hidden Files", isOn: $showHidden)
                    .keyboardShortcut(".", modifiers: [.command, .shift])
                Divider()
            }

            CommandMenu("Selection") {
                command("Select All - Left Pane", .selectAll, Side.left, "a", .shift)
                command("Select All - Right Pane", .selectAll, Side.right, "a", .option)
                Divider()
                // N for None: Option-Command-D is taken by macOS (Dock hiding).
                command("Deselect All - Left Pane", .selectNone, Side.left, "n", .shift)
                command("Deselect All - Right Pane", .selectNone, Side.right, "n", .option)
            }

            CommandMenu("Sync") {
                command("Force Sync →", .syncRequested, SyncRequest(mode: .force, direction: .leftToRight), "f", .shift)
                command("Slurp Sync →", .syncRequested, SyncRequest(mode: .slurp, direction: .leftToRight), "s", .shift)
                Divider()
                command("← Force Sync", .syncRequested, SyncRequest(mode: .force, direction: .rightToLeft), "f", .option)
                command("← Slurp Sync", .syncRequested, SyncRequest(mode: .slurp, direction: .rightToLeft), "s", .option)
            }
        }
    }

    private func command(_ title: String, _ name: Notification.Name, _ object: Any,
                         _ key: KeyEquivalent, _ modifier: EventModifiers) -> some View {
        Button(title) { NotificationCenter.default.post(name: name, object: object) }
            .keyboardShortcut(key, modifiers: [.command, modifier])
    }
}

enum Side { case left, right }

struct SyncRequest {
    let mode: SyncMode
    let direction: SyncDirection
}

/// Menu commands, delivered to the panes (object: `Side`) and sync controls (`SyncRequest`).
extension Notification.Name {
    static let syncRequested = Notification.Name("syncRequested")
    static let selectAll = Notification.Name("selectAll")
    static let selectNone = Notification.Name("selectNone")
}
