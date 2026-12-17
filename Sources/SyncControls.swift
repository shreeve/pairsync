import SwiftUI

struct SyncControls: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appearsActive) private var active
    @State private var optionDown = false
    let focus: WorkspaceFocusBinding

    private var size: BrowserSize { workspace.browserSize }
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
        let selection = workspace.selectionSummary
        let new = selection.count - selection.existing
        let copy = selection.intent == .copy
        let quick = optionDown && workspace.canPreview
        let counts = selection.count == 0 ? "Entire folder"
            : [new > 0 ? "\(new.formatted()) new" : nil,
               selection.existing > 0 ? "\(selection.existing.formatted()) existing" : nil]
                .compactMap { $0 }.joined(separator: " · ")
        let detail = copy ? "Copy to \(destination.folderName)."
            : quick ? "Matching files can be overwritten. Extras stay."
            : "Review changes in \(destination.folderName)."
        return HStack(spacing: compact ? 12 : 20) {
            VStack(alignment: .leading, spacing: 4) {
                Text(counts).font(.system(size: size.points(13, 13, 14), weight: .semibold))
                Text(detail).font(.system(size: size.points(12, 12, 13)))
                    .foregroundStyle(quick && !copy ? Ink.caution : Ink.secondary)
                    .lineLimit(1).truncationMode(.middle).help(detail)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityIdentifier("directionLabel")
            .accessibilityLabel("\(direction.label). \(counts). \(detail)")
            .frame(maxWidth: .infinity, alignment: .leading)

            directionPicker.fixedSize()

            HStack(spacing: compact ? 12 : 20) {
                Text("⌥")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(optionDown ? Ink.link : Ink.secondary)
                    .frame(width: 30, height: 24)
                    .background(optionDown ? Ink.selection : Ink.elevated, in: .rect(cornerRadius: 6))
                    .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(optionDown ? Ink.link : Ink.edge) }
                    .accessibilityLabel("Hold Option for quick sync")
                    .help(quickHint)
                previewButton(intent: selection.intent, count: selection.count, quick: quick)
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
        "Option-click to skip review. Matching files can be overwritten, even newer ones. Extras stay. Type replacements require approval."
    }

    private func previewButton(intent: SyncIntent, count: Int, quick: Bool) -> some View {
        let copy = intent == .copy
        let title = intent.actionTitle(count: count, quick: quick || (copy && !workspace.confirmNewCopies))
        let hint = copy ? "Copy to \(destination.folderName). Option-click skips confirmation. Existing items require review."
            : "Preview Sync \(direction.arrow) (\(direction.shortcut))\n\(quickHint)"
        func perform(quick: Bool) {
            if copy { workspace.copySelection(skippingConfirmation: quick) }
            else if quick { workspace.syncNow() }
            else { workspace.preview() }
        }
        return Button {
            // A stale modifier must never turn a normal click into an overwrite.
            let event = NSApp.currentEvent
            let mouse = event?.type == .leftMouseDown || event?.type == .leftMouseUp
            perform(quick: mouse && event?.modifierFlags.contains(.option) == true)
        } label: {
            Text(title)
                .lineLimit(1).minimumScaleFactor(0.8)
                .contentTransition(.opacity)
                .padding(.horizontal, 20)
                .frame(width: 174)
                .overlay(alignment: direction == .leftToRight ? .trailing : .leading) {
                    Image(systemName: direction.symbol).font(.system(size: 14))
                }
        }
        .buttonStyle(ActionStyle(quick ? .quick : .primary, height: size.buttonHeight, preserveColorWhileLoading: shortLoad))
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.1), value: optionDown)
        .accessibilityIdentifier("sync.preview")
        .accessibilityLabel("\(title). \(direction.label).")
        .accessibilityHint(hint)
        .accessibilityAction(named: copy ? "Copy Now" : "Sync Now") { perform(quick: true) }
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
}
