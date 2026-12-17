import Quartz
import SwiftUI

struct FilePreviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    let request: FilePreview
    @State private var confirmed = false
    @State private var file: PreviewFile?
    @State private var failure: String?

    private var asking: Bool { request.needsConsent && !confirmed }

    private var info: String {
        "\(request.item.size.formattedFileSize)  ·  \(request.endpoint.host?.name.displayPath ?? "This Mac")"
    }

    var body: some View {
        Group {
            if asking {
                downloadPrompt
            } else {
                preview
            }
        }
        .foregroundStyle(Ink.text)
        .background(Ink.canvas)
        .onExitCommand(perform: close)
        .task(id: confirmed) {
            guard !asking else { return }
            do {
                let result = try await request.load(allowLargeDownload: confirmed)
                try Task.checkCancellation()
                file = result
            } catch is CancellationError {
                return
            } catch {
                failure = error.localizedDescription
            }
        }
        .onDisappear { file?.discardTemporaryCopy() }
    }

    private var downloadPrompt: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 16) {
                    SheetIcon(symbol: "square.and.arrow.down", tone: .neutral)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Download for Quick Look?")
                            .font(.system(size: 20, weight: .semibold))
                            .accessibilityAddTraits(.isHeader)
                        Text("\(request.item.name.displayPath)  ·  \(info)")
                            .foregroundStyle(Ink.secondary)
                            .lineLimit(2).truncationMode(.middle)
                            .help(request.item.size.exactFileSize)
                            .accessibilityIdentifier("quicklook.name")
                    }
                }
                Hairline()
                Text("Download a temporary copy of this remote file? PairSync removes the copy when Quick Look closes.")
                    .font(.system(size: 14)).fixedSize(horizontal: false, vertical: true)
            }
            .padding(27)
            SheetFooter {
                Spacer()
                Button("Cancel", action: close)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("quicklook.close")
                    .buttonStyle(ActionStyle(.secondary))
                Button("Download") { confirmed = true }
                    .accessibilityIdentifier("quicklook.download")
                    .buttonStyle(ActionStyle())
            }
        }
        .frame(width: 524)
    }

    private var preview: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                FileIcon(fileName: request.item.name, size: 34)
                VStack(alignment: .leading, spacing: 4) {
                    Text(request.item.name.displayPath)
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(request.item.path.displayPath)
                        .accessibilityIdentifier("quicklook.name")
                    Text(info).foregroundStyle(Ink.secondary).lineLimit(1).truncationMode(.middle)
                        .help(request.item.size.exactFileSize)
                }
                Spacer()
                Button(file != nil || failure != nil ? "Done" : "Cancel", action: close)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("quicklook.close")
                    .buttonStyle(ActionStyle(.secondary, height: 32))
            }
            .padding(.horizontal, 20)
            .frame(height: 68)
            .background(ChromeBar())
            Hairline()
            if let failure {
                ContentUnavailableView("Can’t preview this file", systemImage: "eye.slash",
                                       description: Text(failure))
            } else if let file {
                QuickLookView(url: file.url)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView(request.endpoint.host == nil ? "Opening preview…" : "Downloading a temporary copy…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: 760, height: 550)
    }

    private func close() {
        file?.discardTemporaryCopy()
        dismiss()
    }
}

private struct QuickLookView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> NSView {
        guard let preview = QLPreviewView(frame: .zero, style: .normal) else {
            return NSTextField(labelWithString: "Quick Look is unavailable.")
        }
        preview.shouldCloseWithWindow = false
        preview.autostarts = false
        preview.previewItem = url as NSURL
        preview.setAccessibilityIdentifier("quicklook.content")
        return preview
    }

    func updateNSView(_ view: NSView, context: Context) {}

    static func dismantleNSView(_ view: NSView, coordinator: ()) {
        (view as? QLPreviewView)?.close()
    }
}
