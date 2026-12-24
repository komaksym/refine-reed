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

    public enum Radius {
        public static let panel: CGFloat = 10
        public static let control: CGFloat = 8
        public static let inner: CGFloat = 6
    }

    public enum Stroke {
        public static let ui: CGFloat = 1
        public static let focus: CGFloat = 2
        public static let wavy: CGFloat = 1.5
    }

    public static let accent = dynamic(light: hex(0x1F7A66), dark: hex(0x6EB7AF))
    public static let accentContrast = dynamic(light: hex(0xFFFFFF), dark: hex(0x10201C))
    public static let accentWash = dynamic(light: hex(0xDCEFE8), dark: hex(0x243B35))
    public static let canvas = dynamic(light: hex(0xFFFFFF), dark: hex(0x292722))
    public static let sidebar = dynamic(light: hex(0xF2F2F2), dark: hex(0x292929))
    public static let sidebarSelection = dynamic(light: hex(0xDDDDDD), dark: hex(0x373737))
    public static let panel = dynamic(light: hex(0xF7F7F7), dark: hex(0x393731))
    public static let panelSoft = dynamic(light: hex(0xFFFFFF), dark: hex(0x2F2C27))
    public static let border = dynamic(light: hex(0xE6E6E6), dark: hex(0x43413B))
    public static let ink = dynamic(light: hex(0x1D1D1F), dark: hex(0xECEAE5))
    public static let secondaryInk = dynamic(light: hex(0x6E6E73), dark: hex(0xA6A5A2))
    public static let tertiaryInk = dynamic(light: hex(0x8E8E93), dark: hex(0x84827D))
    public static let removed = dynamic(light: hex(0xB43A2F), dark: hex(0xF29488))
    public static let removedWash = dynamic(light: hex(0xFCECEA), dark: hex(0x472B28))
    public static let inserted = dynamic(light: hex(0x1B7A5F), dark: hex(0x7BD4B4))
    public static let insertedWash = dynamic(light: hex(0xE0F2EA), dark: hex(0x1E3B32))
    public static let butter = dynamic(light: hex(0xB58625), dark: hex(0xE6BE6B))
    public static let chartBar = dynamic(light: hex(0x4F7F75), dark: hex(0x55665E))
    public static let chartBarSoft = dynamic(light: hex(0xE6E6E6), dark: hex(0x43413B))
    public static let chartLine = dynamic(light: hex(0x6F72A3), dark: hex(0xA4A6C8))
    public static let rowHover = dynamic(light: hex(0xEAEAEA), dark: hex(0x313131))
    public static let segmentTrack = dynamic(light: hex(0xEAEAEA), dark: hex(0x484642))
    public static let segmentSelected = dynamic(light: hex(0xFFFFFF), dark: hex(0x5A5752))
    public static let controlFill = dynamic(light: hex(0xFFFFFF), dark: hex(0x4A4842))
    public static let controlStroke = dynamic(light: hex(0xC7C7CC), dark: hex(0x56534E))

    public static let removedNS = dynamicNSColor(light: hex(0xB43A2F), dark: hex(0xF29488))
    public static let removedWashNS = dynamicNSColor(light: hex(0xFCECEA), dark: hex(0x472B28))
    public static let insertedNS = dynamicNSColor(light: hex(0x1B7A5F), dark: hex(0x7BD4B4))
    public static let insertedWashNS = dynamicNSColor(light: hex(0xE0F2EA), dark: hex(0x1E3B32))
    public static let inkNS = dynamicNSColor(light: hex(0x1D1D1F), dark: hex(0xECEAE5))
    public static let borderNS = dynamicNSColor(light: hex(0xE6E6E6), dark: hex(0x43413B))

    public enum Fonts {
        public static let heroMetric = Font.system(size: 28, weight: .semibold).monospacedDigit()
        public static let paneTitle = Font.system(size: 16, weight: .semibold)
        public static let iconTile = Font.system(size: 16, weight: .medium)
        public static let sectionHeader = Font.system(size: 14, weight: .semibold)
        public static let body = Font.system(size: 14, weight: .regular)
        public static let bodyMedium = Font.system(size: 14, weight: .medium)
        public static let rowTitle = Font.system(size: 14, weight: .regular)
        public static let rowTitleMedium = Font.system(size: 14, weight: .medium)
        public static let metric = Font.system(size: 14, weight: .regular).monospacedDigit()
        public static let sidebarItem = Font.system(size: 13, weight: .regular)
        public static let sidebarItemSelected = Font.system(size: 13, weight: .medium)
        public static let control = Font.system(size: 13, weight: .medium)
        public static let controlRegular = Font.system(size: 13, weight: .regular)
        public static let controlSemibold = Font.system(size: 13, weight: .semibold)
        public static let controlMono = Font.system(size: 13, weight: .regular, design: .monospaced)
        public static let caption = Font.system(size: 12, weight: .regular)
        public static let captionMedium = Font.system(size: 12, weight: .medium)
        public static let captionDigit = Font.system(size: 12, weight: .regular).monospacedDigit()
        public static let badge = Font.system(size: 12, weight: .medium)
        public static let badgeDigit = Font.system(size: 12, weight: .medium).monospacedDigit()
        public static let sidebarSection = Font.system(size: 12, weight: .semibold)
    }

    public enum NSFonts {
        public static let body = NSFont.systemFont(ofSize: 14, weight: .regular)
        public static let bodyMedium = NSFont.systemFont(ofSize: 14, weight: .medium)
        public static let control = NSFont.systemFont(ofSize: 13, weight: .regular)
        public static let controlMono = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
    }
}

extension NSAttributedString.Key {
    public static let reedWavyUnderline = NSAttributedString.Key("ReedWavyUnderline")
}
