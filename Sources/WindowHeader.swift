import SwiftUI

struct WindowHeader: View {
    @Environment(Workspace.self) private var workspace
    @AppStorage("appTheme") private var theme: AppTheme = .system
    let focus: WorkspaceFocusBinding

    private var size: BrowserSize { workspace.browserSize }

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().interpolation(.high)
                .frame(width: size.points(29, 32, 36), height: size.points(29, 32, 36))
                .accessibilityHidden(true)
            Text("PairSync")
                .font(.system(size: size.points(15, 16, 17), weight: .semibold))
                .foregroundStyle(Ink.text)
            Spacer()
            appearance
            Button { workspace.showingSettings = true } label: {
                Image(systemName: "gearshape").font(.system(size: 17, weight: .medium))
            }
            .buttonStyle(ToolStyle(height: 36, raised: true))
            .accessibilityLabel("Settings")
            .accessibilityIdentifier("settings")
            .help("Settings (⌘,)")
            .focused(focus, equals: .settings)
        }
        .padding(.leading, 98) // Leave the native traffic lights their own space.
        .padding(.trailing, 24)
        .frame(height: size.points(54, 62, 72))
        .background { ChromeBar().gesture(WindowDragGesture()) }
        .overlay(alignment: .bottom) { Hairline() }
        .disabled(workspace.locked)
    }

    private var appearance: some View {
        HStack(spacing: 0) {
            Button { workspace.showHidden.toggle() } label: {
                Image(systemName: workspace.showHidden ? "eye" : "eye.slash")
                    .font(.system(size: 15))
            }
            .buttonStyle(ToolStyle(tint: workspace.showHidden ? Ink.link : Ink.secondary, height: 32))
            .accessibilityLabel("Show Hidden Files")
            .accessibilityValue(workspace.showHidden ? "On" : "Off")
            .accessibilityIdentifier("showHidden")
            .help(workspace.showHidden ? "Hide hidden files (⇧⌘.)" : "Show hidden files (⇧⌘.)")
            Menu {
                Picker("Appearance", selection: $theme) {
                    ForEach(AppTheme.allCases, id: \.self) { Text($0.rawValue) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .medium))
            }
            .menuStyle(.button).menuIndicator(.hidden)
            .buttonStyle(ToolStyle(height: 30))
            .help("Appearance")
            .accessibilityLabel("Appearance")
            .accessibilityIdentifier("appearance")
        }
        .frame(width: 72, height: 36)
        .raisedCapsule()
    }
}

extension SyncDirection {
    var symbol: String { self == .leftToRight ? "arrow.right" : "arrow.left" }

    func shortcut(for mode: SyncMode) -> String {
        (self == .leftToRight ? "⇧⌘" : "⌥⌘") + (mode == .mirror ? "F" : "S")
    }
}
