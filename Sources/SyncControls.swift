import SwiftUI

struct SyncControls: View {
    @EnvironmentObject var theme: ThemeManager
    @ObservedObject var leftBrowser: FileBrowserViewModel
    @ObservedObject var rightBrowser: FileBrowserViewModel
    @EnvironmentObject var syncManager: SyncManager
    @Binding var direction: SyncDirection

    @State private var confirmingFolderSync = false
    @State private var pendingMode: SyncMode?
    @State private var syncError: String?

    var body: some View {
        VStack(spacing: 20) {
            Spacer()

            VStack(spacing: 6) {
                Text("SYNC")
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .tracking(1.5)
                    .foregroundColor(theme.textMuted.opacity(0.7))

                DirectionToggle(direction: $direction)
            }

            ForEach(SyncMode.allCases, id: \.self) { mode in
                SyncButton(mode: mode, direction: direction, isLoading: syncManager.isSyncing) { start(mode) }
            }

            Spacer()

            Button {
                withAnimation { syncManager.showingLog.toggle() }
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: syncManager.showingLog ? "chevron.down" : "chevron.up")
                        .font(.system(size: 9, weight: .semibold))
                    Text("Log")
                        .font(.system(size: 9))
                }
                .foregroundColor(theme.textMuted)
                .frame(width: 38, height: 38)
                .background(RoundedRectangle(cornerRadius: 6).fill(theme.hoverBg))
            }
            .buttonStyle(.plain)

            Spacer().frame(height: 16)
        }
        .frame(width: 90)
        .onReceive(NotificationCenter.default.publisher(for: .syncRequested)) { note in
            if let request = note.object as? SyncRequest {
                direction = request.direction
                start(request.mode)
            }
        }
        .alert("Sync Entire Folder?", isPresented: $confirmingFolderSync, presenting: pendingMode) { mode in
            Button("Cancel", role: .cancel) {}
            Button("Preview") { run(mode, dryRun: true) }
            Button(mode == .force ? "Mirror" : "Copy All", role: mode == .force ? .destructive : nil) { run(mode) }
        } message: { mode in
            let (source, destination) = browsers
            let from = (source.path as NSString).lastPathComponent, to = (destination.path as NSString).lastPathComponent
            Text(mode == .force
                 ? "Nothing is selected, so \"\(to)\" will be made an exact copy of \"\(from)\". Files in \"\(to)\" that aren't in \"\(from)\" will be deleted.\n\nPreview shows what would change without changing anything."
                 : "Nothing is selected, so everything in \"\(from)\" will be copied into \"\(to)\".")
        }
        .alert("Can't Sync", isPresented: Binding(get: { syncError != nil }, set: { if !$0 { syncError = nil } })) {
            Button("OK") {}
        } message: {
            Text(syncError ?? "")
        }
    }

    /// (source, destination) for the current direction.
    private var browsers: (FileBrowserViewModel, FileBrowserViewModel) {
        direction == .leftToRight ? (leftBrowser, rightBrowser) : (rightBrowser, leftBrowser)
    }

    /// Syncs the selection, or asks first when nothing is selected (the whole folder).
    private func start(_ mode: SyncMode) {
        guard !syncManager.isSyncing else { return }
        // What run() will actually sync: selected items still in the listing.
        if browsers.0.selectedItems.isEmpty {
            pendingMode = mode
            confirmingFolderSync = true
        } else {
            run(mode)
        }
    }

    private func run(_ mode: SyncMode, dryRun: Bool = false) {
        let (source, destination) = browsers
        let items = source.selectedItems.map(\.path)
        do {
            let arguments = try rsyncArguments(mode: mode, from: source.endpoint, items: items,
                                               to: destination.endpoint, dryRun: dryRun)
            let what = items.isEmpty ? "entire folder" : items.count == 1 ? "1 item" : "\(items.count) items"
            let title = "\(mode.rawValue) \(direction.arrow) \(what)" + (dryRun ? " (preview, nothing changes)" : "")
            syncManager.run(arguments, title: title) { _ in
                if !dryRun { destination.refresh() }
            }
        } catch {
            syncError = error.localizedDescription
        }
    }
}

struct DirectionToggle: View {
    @EnvironmentObject var theme: ThemeManager
    @Binding var direction: SyncDirection
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 0) {
            Image(systemName: "arrow.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(direction == .leftToRight ? .white : theme.textMuted)
                .frame(width: 32, height: 28)
                .background(
                    direction == .leftToRight
                        ? AnyView(LinearGradient(colors: [.cyan, .blue], startPoint: .topLeading, endPoint: .bottomTrailing))
                        : AnyView(Color.clear)
                )

            Image(systemName: "arrow.left")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(direction == .rightToLeft ? .white : theme.textMuted)
                .frame(width: 32, height: 28)
                .background(
                    direction == .rightToLeft
                        ? AnyView(LinearGradient(colors: [.cyan, .blue], startPoint: .topLeading, endPoint: .bottomTrailing))
                        : AnyView(Color.clear)
                )
        }
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .background(RoundedRectangle(cornerRadius: 6).fill(theme.hoverBg))
        .scaleEffect(isHovered ? 1.05 : 1.0)
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(.easeInOut(duration: 0.15)) {
                direction = (direction == .leftToRight) ? .rightToLeft : .leftToRight
            }
        }
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.1)) {
                isHovered = hovering
            }
        }
    }
}

struct SyncButton: View {
    let mode: SyncMode
    let direction: SyncDirection
    let isLoading: Bool
    let action: () -> Void
    @State private var isHovered = false

    private var colors: [Color] { mode == .force ? [.orange, .red] : [.cyan, .blue] }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                if isLoading {
                    ProgressView().scaleEffect(0.55).tint(.white)
                } else {
                    Image(systemName: mode.icon)
                        .font(.system(size: 14, weight: .semibold))
                    Text("\(mode.rawValue) \(direction.arrow)")
                        .font(.system(size: 10, weight: .semibold))
                }
            }
            .foregroundColor(.white)
            .frame(width: 66, height: 58)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(LinearGradient(colors: colors.map { $0.opacity(isHovered ? 1 : 0.75) }, startPoint: .topLeading, endPoint: .bottomTrailing))
                    .shadow(color: colors[0].opacity(isHovered ? 0.45 : 0.25), radius: isHovered ? 10 : 6, y: 3)
            )
            .scaleEffect(isHovered ? 1.04 : 1)
        }
        .buttonStyle(.plain)
        .disabled(isLoading)
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.15)) { isHovered = hovering }
        }
    }
}
