import SwiftUI

/// PairSync's sRGB palette. Resolve against the window's appearance so a
/// System/Light/Dark change updates SwiftUI and AppKit at the same time.
enum Ink {
    static let canvas = pair(0xffffff, 0x202226)
    static let chrome = pair(0xf0f4fa, 0x2b2e35)
    static let surface = pair(0xf4f6f9, 0x2a2d32)
    static let elevated = pair(0xffffff, 0x373a41)
    static let text = pair(0x171c25, 0xf3f5fa)
    static let secondary = pair(0x515f72, 0xb4bdcc)
    static let muted = pair(0x606d80, 0xa4aebf)
    static let line = pair(0xdfe4ec, 0x3b3f48, highContrast: true)
    static let edge = pair(0xc7ced9, 0x505562, highContrast: true)
    static let accent = pair(0x0065dd, 0x0a68e2)
    static let link = pair(0x005ac9, 0x7db9ff)
    static let selection = pair(0xdfeeff, 0x183b63)
    static let positive = pair(0x087457, 0x58deaf)
    static let successFill = pair(0xe2f6ef, 0x143e34)
    static let danger = pair(0xbc2635, 0xff8589)
    static let riskFill = pair(0xfff0ef, 0x49292e)
    static let caution = pair(0x935003, 0xffbe63)
    static let warningFill = pair(0xfff2d9, 0x473423)
    static let track = pair(0xdce2ea, 0x474d58)
    static let bar = gradient(pair(0xf7fcff, 0x333941), pair(0xecf0f8, 0x292d36))
    static let glass = gradient(pair(0xffffff, 0x444953), pair(0xf8faff, 0x363a41))
    static let action = gradient(pair(0x076fe8, 0x076fe8), pair(0x0058d3, 0x0058d3))
    static let quick = gradient(pair(0x13795e, 0x15775f), pair(0x086447, 0x096549))
    static let destructive = gradient(pair(0xcf3341, 0xcf3341), pair(0xb51b2c, 0xb51b2c))

    private static func gradient(_ start: Color, _ end: Color) -> LinearGradient {
        LinearGradient(colors: [start, end], startPoint: .top, endPoint: .bottom)
    }

    private static func pair(_ light: Int, _ dark: Int, highContrast: Bool = false) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let variant = appearance.bestMatch(from: [.accessibilityHighContrastDarkAqua,
                                                       .accessibilityHighContrastAqua, .darkAqua, .aqua])
            let rgb: Int
            switch variant {
            case .accessibilityHighContrastDarkAqua: rgb = highContrast ? 0xa4aebf : dark
            case .accessibilityHighContrastAqua: rgb = highContrast ? 0x606d80 : light
            case .darkAqua: rgb = dark
            default: rgb = light
            }
            return NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }
}

struct ChromeBar: View {
    @Environment(\.accessibilityReduceTransparency) private var solid

    var body: some View {
        if solid {
            Ink.chrome
        } else {
            Rectangle().fill(.bar).overlay { Ink.bar.opacity(0.92) }
        }
    }
}

struct Hairline: View {
    var body: some View { Ink.line.frame(height: 1).accessibilityHidden(true) }
}

extension View {
    func raisedCapsule() -> some View {
        background {
            Capsule(style: .circular).fill(Ink.glass)
                .overlay { Capsule(style: .circular).strokeBorder(Ink.edge.opacity(0.8)) }
                .shadow(color: .black.opacity(0.09), radius: 2, y: 2)
        }
    }
}

/// Fixed control geometry keeps adjacent items still on hover, press and focus.
struct ToolStyle: ButtonStyle {
    var tint: Color = Ink.secondary
    var height: CGFloat = 30
    var raised = false

    func makeBody(configuration: Configuration) -> some View {
        Tool(label: configuration.label, style: self, pressed: configuration.isPressed)
    }

    private struct Tool: View {
        let label: ButtonStyleConfiguration.Label
        let style: ToolStyle
        let pressed: Bool
        @Environment(\.isEnabled) private var enabled
        @State private var hovering = false

        var body: some View {
            let active = enabled && (hovering || pressed)
            label
                .foregroundStyle(active ? Ink.link : enabled ? style.tint : Ink.muted)
                .frame(minWidth: style.height, minHeight: style.height)
                .background {
                    if style.raised { Capsule(style: .circular).fill(.clear).raisedCapsule() }
                    Capsule(style: .circular).fill(active ? Ink.accent.opacity(pressed ? 0.19 : 0.1) : .clear)
                }
                .contentShape(Capsule(style: .circular))
                .overlay { FocusOutline(radius: style.height / 2 + 3) }
                .onHover { hovering = $0 }
        }
    }
}

struct ActionStyle: ButtonStyle {
    enum Kind { case primary, destructive, secondary, quick }
    let kind: Kind
    let height: CGFloat
    var preserveColorWhileLoading = false

    init(_ kind: Kind = .primary, height: CGFloat = 36, preserveColorWhileLoading: Bool = false) {
        self.kind = kind
        self.height = height
        self.preserveColorWhileLoading = preserveColorWhileLoading
    }

    func makeBody(configuration: Configuration) -> some View {
        Action(label: configuration.label, style: self, pressed: configuration.isPressed)
    }

    private struct Action: View {
        let label: ButtonStyleConfiguration.Label
        let style: ActionStyle
        let pressed: Bool
        @Environment(\.isEnabled) private var enabled
        @State private var hovering = false

        var body: some View {
            let active = enabled || style.preserveColorWhileLoading
            label
                .font(.system(size: 14, weight: .semibold))
                .lineLimit(1)
                .foregroundStyle(active ? style.kind == .secondary ? Ink.text : Color.white : Ink.secondary)
                .padding(.horizontal, 18)
                .frame(minWidth: 86, minHeight: style.height)
                .background {
                    if !active {
                        Capsule(style: .circular).fill(Ink.track)
                    } else if style.kind == .secondary {
                        Capsule(style: .circular).fill(.clear).raisedCapsule()
                    } else {
                        Capsule(style: .circular).fill(style.kind == .destructive ? Ink.destructive : style.kind == .quick ? Ink.quick : Ink.action)
                            .overlay { Capsule(style: .circular).strokeBorder(.white.opacity(0.16)) }
                    }
                    Capsule(style: .circular).fill(.black.opacity(!enabled ? 0 : pressed ? 0.2 : hovering ? 0.06 : 0))
                }
                .contentShape(Capsule(style: .circular))
                .overlay { FocusOutline(radius: style.height / 2 + 3) }
                .onHover { hovering = $0 }
        }
    }
}
