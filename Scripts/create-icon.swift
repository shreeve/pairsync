#!/usr/bin/env swift

import AppKit
import Foundation

struct IconError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// Allocate the exact pixel count requested, independent of the current screen.
@MainActor
func renderIcon(pixels: Int) throws -> Data {
    guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
          let context = NSGraphicsContext(bitmapImageRep: bitmap),
          let gradient = NSGradient(colors: [
              NSColor(red: 0.18, green: 0.22, blue: 0.28, alpha: 1),
              NSColor(red: 0.10, green: 0.13, blue: 0.17, alpha: 1)
          ]) else { throw IconError("Can't prepare the \(pixels)-pixel artwork.") }

    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = context

    let size = CGFloat(pixels)
    let rect = NSRect(x: 0, y: 0, width: size, height: size)
    let radius = size * 0.22
    let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
    gradient.draw(in: path, angle: -45)

    let highlight = NSRect(x: size * 0.04, y: size * 0.85, width: size * 0.92, height: size * 0.12)
    NSColor(white: 1, alpha: 0.06).setFill()
    NSBezierPath(roundedRect: highlight, xRadius: radius, yRadius: size * 0.06).fill()

    let cyan = NSColor(red: 0.13, green: 0.83, blue: 0.93, alpha: 1)
    let config = NSImage.SymbolConfiguration(pointSize: size * 0.5, weight: .semibold)
        .applying(.init(paletteColors: [cyan]))
    guard let symbol = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: nil)?
        .withSymbolConfiguration(config) else { throw IconError("Can't load the sync symbol.") }
    let origin = NSPoint(x: (size - symbol.size.width) / 2, y: (size - symbol.size.height) / 2)
    symbol.draw(at: origin, from: .zero, operation: .sourceOver, fraction: 1)
    guard let png = bitmap.representation(using: .png, properties: [:]) else {
        throw IconError("Can't encode the \(pixels)-pixel icon.")
    }
    return png
}

@MainActor
func buildIcon() throws {
    let fm = FileManager.default
    let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Resources")
    let stage = fm.temporaryDirectory.appendingPathComponent("PairSync-icon-\(UUID())")
    let iconset = stage.appendingPathComponent("AppIcon.iconset")
    let generated = stage.appendingPathComponent("AppIcon.icns")
    try fm.createDirectory(at: iconset, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: stage) }

    for points in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
            try renderIcon(pixels: points * scale).write(to: iconset.appendingPathComponent(name))
        }
    }

    let tool = Process()
    tool.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
    tool.arguments = ["-c", "icns", iconset.path, "-o", generated.path]
    try tool.run()
    tool.waitUntilExit()
    guard tool.terminationStatus == 0 else { throw IconError("iconutil failed with exit \(tool.terminationStatus).") }
    let output = resources.appendingPathComponent("AppIcon.icns")
    try Data(contentsOf: generated).write(to: output, options: .atomic)
    print("Created \(output.path)")
}

do {
    try buildIcon()
} catch {
    FileHandle.standardError.write(Data("Icon generation failed. \(error.localizedDescription)\n".utf8))
    exit(1)
}
