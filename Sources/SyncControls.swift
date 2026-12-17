import SwiftUI

struct SyncControls: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appearsActive) private var active
    @State private var showingComparison = false
    @State private var optionDown = false
    @State private var hoveredMode: SyncMode?
    let focus: WorkspaceFocusBinding
    let onPreview: (SyncIntent) -> Void

    private var size: BrowserSize { workspace.browserSize }
    private var mode: SyncMode { workspace.mode }
    private var direction: SyncDirection { workspace.direction }
    private var destination: FileBrowserViewModel { workspace.destination }
    private var shortLoad: Bool {
        [workspace.left, workspace.right].contains { $0.isLoading } &&
        ![workspace.left, workspace.right].contains { $0.showsLoadingIndicator || $0.loadError != nil }
    }

    var body: some View {
        GeometryReader { bounds in
            if workspace.left.displayedEndpoint == workspace.right.displayedEndpoint, destination.remote == nil {
                chooseDestination
            } else {
                actions(width: bounds.size.width)
            }
        }
        .frame(height: size.actionHeight)
        .background(ChromeBar())
        .overlay(alignment: .top) { Hairline() }
        .disabled(workspace.locked)
    }

    private var chooseDestination: some View {
        HStack(spacing: 16) {
            Image(systemName: "folder").font(.system(size: 19))
                .foregroundStyle(Ink.link).frame(width: 42, height: 42)
                .background(Ink.selection, in: .circle)
            VStack(alignment: .leading, spacing: 4) {
                Text("Choose a different folder")
                    .font(.system(size: 15, weight: .semibold))
                Text("Both panes show the same folder. Open a different source or destination to start.")
                    .foregroundStyle(Ink.secondary)
            }
            Spacer()
            Button { destination.chooseFolder() } label: {
                Label("Choose Destination…", systemImage: "folder")
            }
            .buttonStyle(ActionStyle(height: min(38, size.buttonHeight)))
            .accessibilityIdentifier("chooseDestination")
        }
        .padding(.horizontal, 24)
        .frame(height: size.actionHeight)
    }

    private func actions(width: CGFloat) -> some View {
        // Equal, independent side regions hold the direction switch on the
        // divider even when the destination or the Option label changes.
        let compact = width < 1100
        let actionWidth: CGFloat = compact ? 180 : 193
        return HStack(spacing: compact ? 12 : 20) {
            HStack(spacing: 12) {
                explanation
                compare
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: compact ? 9 : 14) {
                modeButton(.mirror, compact: compact)
                directionPicker
                modeButton(.update, compact: compact)
            }
            .fixedSize()

            HStack(spacing: compact ? 12 : 20) {
                Text("⌥")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(optionDown ? Ink.link : Ink.secondary)
                    .frame(width: 30, height: 24)
                    .background(optionDown ? Ink.selection : Ink.elevated, in: .rect(cornerRadius: 6))
                    .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(optionDown ? Ink.link : Ink.edge) }
                    .accessibilityLabel("Hold Option for quick sync")
                    .help(quickHint)
                previewButton(width: actionWidth)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 24)
        .frame(height: size.actionHeight)
        .onModifierKeysChanged(mask: .option) { _, modifiers in
            optionDown = active && modifiers.contains(.option)
        }
        .onChange(of: active) { if !active { optionDown = false } }
    }

    private var quickHint: String {
        "Option-click to skip review. Matching files can be overwritten, even newer ones. Deletions and type replacements still need approval."
    }

    private func previewButton(width: CGFloat) -> some View {
        let count = workspace.source.displayedSelection.count
        let intent = workspace.selectionIntent
        let quick = optionDown && workspace.canPreview && intent != .copy
        let title = intent.actionTitle(count: count, mode: mode, option: quick)
        let hint = intent == .copy ? "Copy to \(destination.folderName). Existing items require review."
            : quick ? quickHint : "Preview \(mode.rawValue) \(direction.arrow) (\(direction.shortcut(for: mode)))\n\(quickHint)"
        return Button {
            // Never let a stale modifier turn an ordinary sync into an overwrite.
            if intent != .copy, let event = NSApp.currentEvent,
               (event.type == .leftMouseDown || event.type == .leftMouseUp),
               event.modifierFlags.contains(.option) {
                onPreview(.syncNow)
            } else {
                onPreview(intent)
            }
        } label: {
            Text(title)
                .lineLimit(1).minimumScaleFactor(0.8)
                .contentTransition(.opacity)
                .frame(width: width - 36)
                .overlay(alignment: direction == .leftToRight ? .trailing : .leading) {
                    Image(systemName: direction.symbol).font(.system(size: 14))
                }
        }
        .buttonStyle(ActionStyle(quick ? .quick : .primary, height: size.buttonHeight, preserveColorWhileLoading: shortLoad))
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.1), value: optionDown)
        .accessibilityIdentifier("sync.preview")
        .accessibilityLabel("\(title). \(direction.label). \(mode.subtitle).")
        .accessibilityHint(hint)
        .accessibilityAction(named: "\(mode.rawValue) Now") { onPreview(intent == .copy ? .copy : .syncNow) }
        .help(hint)
        .focused(focus, equals: .action)
        .disabled(!workspace.canPreview)
    }

    private var directionPicker: some View {
        Picker("Sync direction", selection: Binding(get: { workspace.direction }, set: workspace.chooseDirection)) {
            ForEach(SyncDirection.allCases.reversed(), id: \.self) { choice in
                Image(systemName: choice.symbol)
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 34)
                    .accessibilityLabel(choice.label)
                    .tag(choice)
            }
        }
        .pickerStyle(.segmented)
        .controlFocus(radius: size.buttonHeight / 2 + 3)
        .labelsHidden()
        .controlSize(size == .large ? .extraLarge : .large)
        .buttonSizing(.flexible)
        .frame(width: size.points(80, 88, 96))
        // AppKit draws the selected segment gray even with an accent tint.
        // Decorate its selected half. The picker still handles all input.
        .overlay {
            HStack(spacing: 0) {
                ForEach(SyncDirection.allCases.reversed(), id: \.self) { choice in
                    Image(systemName: choice.symbol)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(choice == direction ? Color.white : Ink.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background {
                            if choice == direction { Capsule(style: .circular).fill(Ink.action) }
                        }
                }
            }
            .background(Ink.surface, in: Capsule(style: .circular))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .padding(2)
        .background(Ink.surface, in: Capsule(style: .circular))
        .overlay { Capsule(style: .circular).strokeBorder(Ink.line).allowsHitTesting(false) }
        .frame(width: 100, height: 42)
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityIdentifier("direction")
        .help("\(workspace.source.displayedEndpoint.label.displayPath) → \(destination.displayedEndpoint.label.displayPath)")
    }

    private func modeButton(_ choice: SyncMode, compact: Bool) -> some View {
        let selected = choice == mode
        let hovering = hoveredMode == choice && !workspace.locked
        return Button { workspace.chooseMode(choice) } label: {
            HStack(spacing: 9) {
                Image(systemName: choice.icon).font(.system(size: size.points(15, 16, 17), weight: .semibold))
                Text(choice.rawValue).font(.system(size: size.points(13, 13, 14), weight: .semibold))
            }
            .lineLimit(1)
            .frame(width: compact ? 104 : 152, height: size.buttonHeight)
            .foregroundStyle(selected ? choice.tint : hovering ? Ink.link : Ink.secondary)
            .background {
                if selected {
                    Capsule(style: .circular).fill(choice == .mirror ? Ink.warningFill : Ink.selection)
                        .overlay { Capsule(style: .circular).strokeBorder(choice.tint.opacity(0.38)) }
                } else {
                    Capsule(style: .circular).fill(.clear).raisedCapsule()
                        .overlay {
                            if hovering { Capsule(style: .circular).strokeBorder(Ink.link) }
                        }
                }
            }
            .contentShape(Capsule(style: .circular))
        }
        .buttonStyle(.plain)
        .onHover { over in
            if over { hoveredMode = choice } else if hoveredMode == choice { hoveredMode = nil }
        }
        .accessibilityLabel("\(choice.rawValue). \(direction.label). \(choice.subtitle).")
        .accessibilityIdentifier("preview.\(choice.rawValue)")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(choice.description + " Select this mode, then choose Preview.")
        .focused(focus, equals: .preview(choice))
        .overlay { FocusOutline(active: focus.wrappedValue == .preview(choice), radius: size.buttonHeight / 2 + 3) }
        .help(choice.description)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.14), value: mode)
    }

    private var compare: some View {
        Button { showingComparison.toggle() } label: {
            Image(systemName: "questionmark.circle").font(.system(size: 20))
        }
        .buttonStyle(ToolStyle(height: 26))
        .keyboardShortcut(showingComparison ? .cancelAction : nil)
        .accessibilityLabel("Compare Mirror and Update")
        .accessibilityIdentifier("sync.compare")
        .help("Compare Mirror and Update")
        .popover(isPresented: $showingComparison, arrowEdge: .top) { SyncModeComparison() }
    }

    private var explanation: some View {
        let overriding = optionDown && !workspace.source.displayedSelection.isEmpty && workspace.selectionIntent == .preview
        let description = overriding ? "Matching files can be overwritten."
            : mode == .mirror ? "Remove extra items in mirrored folders."
            : "Add and update files in \(destination.folderName)."
        return VStack(alignment: .leading, spacing: 4) {
            Text(overriding ? "Quick Sync" : mode.subtitle)
                .font(.system(size: size.points(13, 13, 14), weight: .semibold))
                .foregroundStyle(overriding || mode == .mirror ? Ink.caution : Ink.text)
            Text(description)
                .font(.system(size: size.points(12, 12, 13)))
                .foregroundStyle(Ink.secondary)
                .lineLimit(size == .small ? 1 : 2).truncationMode(.middle)
                .help(description)
        }
        .frame(maxWidth: 253, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("directionLabel")
        .accessibilityLabel("\(direction.label). \(mode.subtitle). \(description)")
        .contentTransition(.opacity)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.14), value: mode)
    }
}

struct SyncModeComparison: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(alignment: .top, spacing: 20) {
                ForEach(SyncMode.allCases, id: \.self) { mode in
                    if mode == .update { Ink.line.frame(width: 1, height: 105) }
                    VStack(alignment: .leading, spacing: 7) {
                        Label {
                            Text(mode.rawValue)
                        } icon: {
                            Image(systemName: mode.icon).foregroundStyle(mode.tint)
                        }
                        .font(.system(size: 16, weight: .semibold))
                        Text(mode.subtitle).fontWeight(.semibold).foregroundStyle(mode.tint)
                        Text(mode.description)
                            .foregroundStyle(Ink.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("compare.\(mode.rawValue)")
                }
            }
            Hairline()
            Label {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Both can overwrite matching files, even newer ones.").fontWeight(.semibold)
                    Text("Review the full change list before applying a sync.").foregroundStyle(Ink.secondary)
                }
            } icon: {
                Image(systemName: "info.circle").foregroundStyle(Ink.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("compare.warning")
        }
        .font(.system(size: 13))
        .foregroundStyle(Ink.text)
        .padding(22)
        .frame(width: 564)
        .background(Ink.canvas)
    }
}
