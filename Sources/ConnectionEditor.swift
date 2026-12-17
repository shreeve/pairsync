import SwiftUI

struct ConnectionEditor: View {
    @Environment(Workspace.self) private var workspace
    let side: Side
    let focus: WorkspaceFocusBinding
    @AppStorage("preferThunderbolt") private var preferThunderbolt = true
    @State private var showDetails = false

    private var pane: FileBrowserViewModel { workspace.browser(side) }

    var body: some View {
        let issue = pane.connectError
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 16) {
                    Image(systemName: issue == nil ? "terminal" : "exclamationmark.triangle")
                        .font(.system(size: 22))
                        .foregroundStyle(issue == nil ? Ink.link : Ink.caution)
                        .frame(width: 50, height: 50)
                        .background(issue == nil ? Ink.selection : Ink.warningFill, in: .circle)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(issue?.title ?? "Connect over SSH")
                            .font(.system(size: 21, weight: .semibold))
                            .lineLimit(2).truncationMode(.middle)
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier(side.identifier(issue == nil ? "title" : "issue"))
                        Text("\(side.rawValue) pane  ·  \(workspace.source === pane ? "Source" : "Destination")")
                            .foregroundStyle(Ink.secondary)
                    }
                }
                address
                Toggle("Prefer Thunderbolt when available", isOn: $preferThunderbolt)
                    .toggleStyle(.checkbox)
                    .controlFocus()
                    .accessibilityIdentifier(side.identifier("preferThunderbolt"))
                    .disabled(pane.isConnecting)
                    .help("Check for a direct Thunderbolt link when connecting by name. Enter an IP address to keep that route.")
                if let issue {
                    Text(issue.guidance)
                        .fixedSize(horizontal: false, vertical: true)
                    if !issue.detail.isEmpty {
                        DisclosureGroup("Details", isExpanded: $showDetails) {
                            ScrollView {
                                Text(issue.detail).font(.callout.monospaced()).textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(10)
                            }
                            .frame(height: 65)
                            .background(Ink.surface, in: .rect(cornerRadius: 8))
                        }
                        .controlFocus()
                        .accessibilityIdentifier(side.identifier("details"))
                    }
                } else {
                    Text("Use user@host or an alias from ~/.ssh/config.")
                    Label("Verify the host in Terminal first. PairSync uses your SSH keys and requires a connection without a password prompt.", systemImage: "lock")
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(28)
            Hairline()
            HStack(spacing: 12) {
                if pane.isConnecting { ProgressView().controlSize(.small).accessibilityLabel("Connecting") }
                Spacer()
                Button("Cancel", action: pane.cancelConnect)
                    .buttonStyle(ActionStyle(.secondary))
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier(side.identifier("cancel"))
                Button(issue == nil ? "Connect" : "Try Again") { pane.connect(preferThunderbolt: preferThunderbolt) }
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier(side.identifier("connect"))
                    .buttonStyle(ActionStyle())
                    .disabled(pane.hostInput.isEmpty || pane.isConnecting)
            }
            .frame(height: 72)
            .padding(.horizontal, 28)
            .background(Ink.surface)
        }
        .font(.system(size: 14))
        .foregroundStyle(Ink.text)
        .frame(width: 574)
        .background(Ink.canvas)
        .clipShape(.rect(cornerRadius: 22))
        .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(Ink.edge.opacity(0.7)) }
        .shadow(color: .black.opacity(0.2), radius: 24, y: 12)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .onChange(of: pane.connectError) {
            showDetails = false
            if let issue = pane.connectError {
                focus.wrappedValue = .address(side)
                announce(issue.localizedDescription)
            }
        }
    }

    private var address: some View {
        @Bindable var pane = pane
        return VStack(alignment: .leading, spacing: 10) {
            Text("SSH host or alias").font(.system(size: 13, weight: .semibold))
            HStack(spacing: 12) {
                Image(systemName: "terminal").foregroundStyle(Ink.link).accessibilityHidden(true)
                TextField("user@host or SSH alias", text: $pane.hostInput)
                    .font(.system(size: 15))
                    .textFieldStyle(.plain)
                    .focused(focus, equals: .address(side))
                    .accessibilityLabel("SSH address, \(side.rawValue) pane")
                    .accessibilityIdentifier(side.identifier("address"))
                    .task {
                        await Task.yield()
                        if !Task.isCancelled { focus.wrappedValue = .address(side) }
                    }
                    .onSubmit { if !pane.hostInput.isEmpty { pane.connect(preferThunderbolt: preferThunderbolt) } }
                    .disabled(pane.isConnecting)
            }
            .padding(.horizontal, 14)
            .frame(height: 42)
            .background(Ink.surface, in: .rect(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Ink.edge)
                    .allowsHitTesting(false)
                FocusOutline(active: focus.wrappedValue == .address(side), radius: 10, inset: 0)
            }
        }
    }
}
