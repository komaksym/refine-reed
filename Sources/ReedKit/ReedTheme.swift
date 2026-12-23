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

    public static let accent = dynamic(light: hex(0x1F7A66), dark: hex(0x6AC7AC))
    public static let accentContrast = dynamic(light: hex(0xFFFFFF), dark: hex(0x10201C))
    public static let accentWash = dynamic(light: hex(0xDCEFE8), dark: hex(0x213A33))
    public static let canvas = dynamic(light: hex(0xF1F4F0), dark: hex(0x1E211F))
    public static let sidebar = dynamic(light: hex(0xE7ECE7), dark: hex(0x181A18))
    public static let panel = dynamic(light: hex(0xFFFFFF), dark: hex(0x282B28))
    public static let panelSoft = dynamic(light: hex(0xF8FAF8), dark: hex(0x222523))
    public static let border = dynamic(light: hex(0xDCE3DC), dark: hex(0x383D39))
    public static let ink = dynamic(light: hex(0x17211E), dark: hex(0xEEF2EF))
    public static let secondaryInk = dynamic(light: hex(0x5B6863), dark: hex(0x9CA8A2))
    public static let tertiaryInk = dynamic(light: hex(0x85918C), dark: hex(0x737F79))
    public static let removed = dynamic(light: hex(0xB43A2F), dark: hex(0xF29488))
    public static let removedWash = dynamic(light: hex(0xF9E7E3), dark: hex(0x472B28))
    public static let inserted = dynamic(light: hex(0x1B7A5F), dark: hex(0x7BD4B4))
    public static let insertedWash = dynamic(light: hex(0xE0F2EA), dark: hex(0x1E3B32))
    public static let butter = dynamic(light: hex(0xB58625), dark: hex(0xE6BE6B))
    public static let butterWash = dynamic(light: hex(0xFBF1D9), dark: hex(0x3C3321))
    public static let chartBar = dynamic(light: hex(0x4F9486), dark: hex(0x5FA596))
    public static let chartBarSoft = dynamic(light: hex(0xBFDCD5), dark: hex(0x2E4A43))
    public static let chartLine = dynamic(light: hex(0xCF7466), dark: hex(0xE28C7D))
    public static let errorWash = dynamic(light: hex(0xFBEDEA), dark: hex(0x3E2926))

    public static let removedNS = dynamicNSColor(light: hex(0xB43A2F), dark: hex(0xF29488))
    public static let removedWashNS = dynamicNSColor(light: hex(0xF9E7E3), dark: hex(0x472B28))
    public static let insertedNS = dynamicNSColor(light: hex(0x1B7A5F), dark: hex(0x7BD4B4))
    public static let insertedWashNS = dynamicNSColor(light: hex(0xE0F2EA), dark: hex(0x1E3B32))
    public static let inkNS = dynamicNSColor(light: hex(0x17211E), dark: hex(0xEEF2EF))
    public static let secondaryInkNS = dynamicNSColor(light: hex(0x5B6863), dark: hex(0x9CA8A2))

    public enum Fonts {
        public static func display(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
            .system(size: size, weight: weight, design: .serif)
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
