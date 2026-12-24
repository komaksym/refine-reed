import AppKit
import SwiftUI

public enum ReedTheme {
    private static func hex(_ value: UInt32, alpha: CGFloat = 1) -> NSColor {
        NSColor(
            srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
            green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255,
            alpha: alpha
        )
    }

    public static func dynamicNSColor(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            let best = appearance.bestMatch(from: [.darkAqua, .aqua])
            return best == .darkAqua ? dark : light
        }
    }

    public static func dynamic(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: dynamicNSColor(light: light, dark: dark))
    }

    public static let accent = dynamic(light: hex(0x1F7A66), dark: hex(0x6EB7AF))
    public static let accentContrast = dynamic(light: hex(0xFFFFFF), dark: hex(0x10201C))
    public static let accentWash = dynamic(light: hex(0xDCEFE8), dark: hex(0x243B35))
    public static let canvas = dynamic(light: hex(0xF4F3EF), dark: hex(0x2A2722))
    public static let sidebar = dynamic(light: hex(0xECEAE5), dark: hex(0x292929))
    public static let sidebarSelection = dynamic(light: hex(0xE1DED8), dark: hex(0x373737))
    public static let panel = dynamic(light: hex(0xFFFFFF), dark: hex(0x3A3731))
    public static let panelSoft = dynamic(light: hex(0xF7F5F1), dark: hex(0x423F39))
    public static let border = dynamic(light: hex(0xDDD9D2), dark: hex(0x484642))
    public static let ink = dynamic(light: hex(0x201E1B), dark: hex(0xECEAE5))
    public static let secondaryInk = dynamic(light: hex(0x625E58), dark: hex(0xA6A5A2))
    public static let tertiaryInk = dynamic(light: hex(0x77726B), dark: hex(0x8C8984))
    public static let removed = dynamic(light: hex(0xB43A2F), dark: hex(0xF29488))
    public static let removedWash = dynamic(light: hex(0xF9E7E3), dark: hex(0x472B28))
    public static let inserted = dynamic(light: hex(0x1B7A5F), dark: hex(0x7BD4B4))
    public static let insertedWash = dynamic(light: hex(0xE0F2EA), dark: hex(0x1E3B32))
    public static let butter = dynamic(light: hex(0xB58625), dark: hex(0xE6BE6B))
    public static let butterWash = dynamic(light: hex(0xFBF1D9), dark: hex(0x3C3321))
    public static let chartBar = dynamic(light: hex(0x4F7F75), dark: hex(0x4A615A))
    public static let chartBarSoft = dynamic(light: hex(0xDDDCD7), dark: hex(0x43413B))
    public static let chartLine = dynamic(light: hex(0x6F72A3), dark: hex(0xA4A6C8))
    public static let chartGrid = dynamic(light: hex(0xE8E4DD), dark: hex(0x423F39))
    public static let errorWash = dynamic(light: hex(0xFBEDEA), dark: hex(0x3E2926))
    public static let sidebarBorder = dynamic(light: hex(0xD8D4CD), dark: hex(0x434343))
    public static let sidebarDivider = dynamic(light: hex(0xD9D5CE), dark: hex(0x393939))
    public static let rowHover = dynamic(light: hex(0xE5E2DC), dark: hex(0x313131))
    public static let hairline = dynamic(light: hex(0xE8E4DE), dark: hex(0x43413B))
    public static let segmentTrack = dynamic(light: hex(0xEAE7E1), dark: hex(0x484642))
    public static let segmentSelected = dynamic(light: hex(0xFFFFFF), dark: hex(0x605D59))

    public static let removedNS = dynamicNSColor(light: hex(0xB43A2F), dark: hex(0xF29488))
    public static let removedWashNS = dynamicNSColor(light: hex(0xF9E7E3), dark: hex(0x472B28))
    public static let insertedNS = dynamicNSColor(light: hex(0x1B7A5F), dark: hex(0x7BD4B4))
    public static let insertedWashNS = dynamicNSColor(light: hex(0xE0F2EA), dark: hex(0x1E3B32))
    public static let inkNS = dynamicNSColor(light: hex(0x201E1B), dark: hex(0xECEAE5))
    public static let secondaryInkNS = dynamicNSColor(light: hex(0x625E58), dark: hex(0xA6A5A2))

    public enum Fonts {
        public static func display(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
            .system(size: size, weight: weight)
        }

        public static func body(_ size: CGFloat = 13, weight: Font.Weight = .regular) -> Font {
            .system(size: size, weight: weight)
        }

        public static func label(_ size: CGFloat = 12, weight: Font.Weight = .medium) -> Font {
            .system(size: size, weight: weight)
        }

        public static func mono(_ size: CGFloat = 12, weight: Font.Weight = .regular) -> Font {
            .system(size: size, weight: weight, design: .monospaced)
        }
    }
}

extension NSAttributedString.Key {
    public static let reedWavyUnderline = NSAttributedString.Key("ReedWavyUnderline")
}
