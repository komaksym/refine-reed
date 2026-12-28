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

    public enum Spacing {
        public static let xxs: CGFloat = 2
        public static let xs: CGFloat = 4
        public static let sm: CGFloat = 8
        public static let md: CGFloat = 12
        public static let lg: CGFloat = 16
        public static let xl: CGFloat = 24
        public static let rowGap: CGFloat = 12
        public static let sectionGap: CGFloat = 16
        public static let pageHorizontal: CGFloat = 16
        public static let pageTop: CGFloat = 16
        public static let pageBottom: CGFloat = 24
        public static let sidebarGroupGap: CGFloat = 24
        public static let line: CGFloat = 4
    }

    public enum Size {
        public static let controlHeight: CGFloat = 32
        public static let segmentHeight: CGFloat = 28
        public static let badgeHeight: CGFloat = 24
        public static let rowMinHeight: CGFloat = 44
        public static let sidebarRowMinHeight: CGFloat = 40
        public static let titlebarHeight: CGFloat = 52
        public static let sidebarWidth: CGFloat = 220
        public static let iconColumn: CGFloat = 20
        public static let navPillWidth: CGFloat = 80
        public static let searchFieldWidth: CGFloat = 220
        public static let focusOutset: CGFloat = 4
        public static let contentMaxWidth: CGFloat = 880
        public static let proseMaxWidth: CGFloat = 560
    }

    public enum Layout {
        public static let iconColumn: CGFloat = Size.iconColumn
    }

    public static let accent = dynamic(light: hex(0x135E4E), dark: hex(0x72BEB5))
    public static let accentContrast = dynamic(light: hex(0xFFFFFF), dark: hex(0x10201C))
    public static let accentWash = dynamic(light: hex(0xE1F2EC), dark: hex(0x29433C))
    public static let accentWashHover = dynamic(light: hex(0xCBE5DC), dark: hex(0x18302A))
    public static let accentWashPressed = dynamic(light: hex(0xB5D7CB), dark: hex(0x0B1E19))
    public static let canvas = dynamic(light: hex(0xFFFFFF), dark: hex(0x292722))
    public static let sidebar = dynamic(light: hex(0xF2F2F2), dark: hex(0x292929))
    public static let sidebarSelection = dynamic(light: hex(0xDDDDDD), dark: hex(0x4A4742))
    public static let sidebarSelectionHover = dynamic(light: hex(0xCCCCCC), dark: hex(0x5B5751))
    public static let sidebarSelectionPressed = dynamic(light: hex(0xBBBBBB), dark: hex(0x6C6861))
    public static let panel = dynamic(light: hex(0xF7F7F7), dark: hex(0x393731))
    public static let panelSoft = dynamic(light: hex(0xFFFFFF), dark: hex(0x2F2C27))
    public static let border = dynamic(light: hex(0xE6E6E6), dark: hex(0x43413B))
    public static let ink = dynamic(light: hex(0x1D1D1F), dark: hex(0xECEAE5))
    public static let secondaryInk = dynamic(light: hex(0x59595E), dark: hex(0xB8B6B0))
    public static let tertiaryInk = dynamic(light: hex(0x75757A), dark: hex(0x918F89))
    public static let removed = dynamic(light: hex(0x9F2E24), dark: hex(0xF49A8E))
    public static let removedWash = dynamic(light: hex(0xFCECEA), dark: hex(0x472B28))
    public static let removedWashHover = dynamic(light: hex(0xF6D8D4), dark: hex(0x371F1C))
    public static let removedWashPressed = dynamic(light: hex(0xEFC3BD), dark: hex(0x261412))
    public static let butter = dynamic(light: hex(0x8A6008), dark: hex(0xE6BE6B))
    public static let chartBar = dynamic(light: hex(0x417066), dark: hex(0x82AE99))
    public static let chartBarSoft = dynamic(light: hex(0xE6E6E6), dark: hex(0x43413B))
    public static let chartLine = dynamic(light: hex(0x5B5E92), dark: hex(0xA4A6C8))
    public static let rowHover = dynamic(light: hex(0xEAEAEA), dark: hex(0x43413B))
    public static let segmentTrack = dynamic(light: hex(0xE5E5E3), dark: hex(0x2A2824))
    public static let segmentHover = dynamic(light: hex(0xD2D2CF), dark: hex(0x43413B))
    public static let segmentPressed = dynamic(light: hex(0xC2C2BE), dark: hex(0x57544D))
    public static let segmentSelected = dynamic(light: hex(0xFFFFFF), dark: hex(0x64615B))
    public static let controlFill = dynamic(light: hex(0xFFFFFF), dark: hex(0x2C2A26))
    public static let controlPressed = dynamic(light: hex(0xE2E2E0), dark: hex(0x57544D))
    public static let controlDisabledFill = dynamic(light: hex(0xEFEFED), dark: hex(0x35332E))
    public static let controlStroke = dynamic(light: hex(0xC7C7CC), dark: hex(0x6E6B63))

    public static let removedNS = dynamicNSColor(light: hex(0x9F2E24), dark: hex(0xF49A8E))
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
        public static let sidebarItem = Font.system(size: 14, weight: .regular)
        public static let sidebarItemSelected = Font.system(size: 14, weight: .medium)
        public static let control = Font.system(size: 13, weight: .medium)
        public static let controlRegular = Font.system(size: 13, weight: .regular)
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
