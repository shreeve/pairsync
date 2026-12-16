import SwiftUI
import UniformTypeIdentifiers

/// Use Finder's file types without reading each item, resolving aliases,
/// downloading remote data or blocking scrolling on thumbnail generation.
struct FileIcon: View {
    var fileName: String?
    let size: CGFloat

    init(fileName: String? = nil, size: CGFloat = 40) {
        self.fileName = fileName
        self.size = size
    }

    var body: some View {
        Image(nsImage: Self.icon(for: fileName))
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    private static let folder = NSWorkspace.shared.icon(for: .folder)
    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 128
        return cache
    }()

    private static func icon(for fileName: String?) -> NSImage {
        guard let fileName else { return folder }
        let ext = (fileName as NSString).pathExtension.lowercased() as NSString
        if let image = cache.object(forKey: ext) { return image }
        let type = UTType(filenameExtension: ext as String) ?? .data
        let image = NSWorkspace.shared.icon(for: type)
        cache.setObject(image, forKey: ext)
        return image
    }
}
