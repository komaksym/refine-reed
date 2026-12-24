import ReedCore
import SwiftUI

public struct ReedMark: View {
    public var size: CGFloat

    public init(size: CGFloat = 28) {
        self.size = size
    }

    private static let icon: NSImage = {
        let path = Bundle.main.path(forResource: "AppIcon", ofType: "icns") ?? "assets/AppIcon.icns"
        return NSImage(contentsOfFile: path) ?? NSApplication.shared.applicationIconImage
    }()

    public var body: some View {
        Image(nsImage: Self.icon)
            .resizable()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

public struct ReedPanel<Content: View>: View {
    private let content: Content

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        content
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(ReedTheme.panel)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(ReedTheme.border, lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.035), radius: 10, x: 0, y: 4)
    }
}

public struct CategoryBadge: View {
    public let category: MistakeCategory
    public var compact: Bool = false

    public init(category: MistakeCategory, compact: Bool = false) {
        self.category = category
        self.compact = compact
    }

    public var body: some View {
        HStack(spacing: 4) {
            Image(systemName: category.symbolName)
                .font(.system(size: compact ? 9.5 : 10.5, weight: .medium))
            Text(category.title)
                .font(ReedTheme.Fonts.label(compact ? 10.5 : 11.5, weight: .medium))
        }
        .foregroundStyle(ReedTheme.secondaryInk)
        .padding(.horizontal, compact ? 6 : 8)
        .padding(.vertical, compact ? 3 : 4)
        .background(
            Capsule(style: .continuous)
                .fill(ReedTheme.panelSoft)
        )
        .overlay(
            Capsule(style: .continuous)
                .stroke(ReedTheme.border, lineWidth: 0.8)
        )
    }
}

public struct RangeSegmentedControl: View {
    @Binding public var selection: InsightRange

    public init(selection: Binding<InsightRange>) {
        self._selection = selection
    }

    public var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(InsightRange.allCases.enumerated()), id: \.element) { index, range in
                Button {
                    selection = range
                } label: {
                    Text(range.title)
                        .font(ReedTheme.Fonts.body(12.5, weight: selection == range ? .semibold : .regular))
                        .foregroundStyle(selection == range ? ReedTheme.ink : ReedTheme.secondaryInk)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(selection == range ? ReedTheme.ink.opacity(0.10) : Color.clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == range ? [.isSelected] : [])
                if index < InsightRange.allCases.count - 1 {
                    Rectangle()
                        .fill(ReedTheme.border)
                        .frame(width: 1, height: 16)
                }
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(ReedTheme.panelSoft)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(ReedTheme.border, lineWidth: 0.8)
        )
    }
}

public struct ReedSearchField: View {
    @Binding public var text: String
    public var placeholder: String = "Search history"

    public init(text: Binding<String>, placeholder: String = "Search history") {
        self._text = text
        self.placeholder = placeholder
    }

    public var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(ReedTheme.tertiaryInk)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(ReedTheme.Fonts.body(12.5))
                .foregroundStyle(ReedTheme.ink)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(ReedTheme.tertiaryInk)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 9)
        .frame(width: 206, height: 30)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(ReedTheme.panel)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(ReedTheme.border, lineWidth: 0.9)
        )
    }
}

public struct ReedPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(ReedTheme.Fonts.body(13, weight: .semibold))
            .foregroundStyle(ReedTheme.accentContrast)
            .padding(.horizontal, 13)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(ReedTheme.accent.opacity(configuration.isPressed ? 0.78 : 1))
            )
            .opacity(isEnabled ? 1 : 0.48)
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

public struct ReedSecondaryButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(ReedTheme.Fonts.body(12.5, weight: .medium))
            .foregroundStyle(ReedTheme.ink)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(configuration.isPressed ? ReedTheme.panelSoft : ReedTheme.panel)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(ReedTheme.border, lineWidth: 0.9)
            )
    }
}

public struct ReedDestructiveButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(ReedTheme.Fonts.body(12.5, weight: .medium))
            .foregroundStyle(ReedTheme.removed)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        configuration.isPressed
                            ? ReedTheme.removedWash.opacity(0.9) : ReedTheme.removedWash.opacity(0.5))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(ReedTheme.removed.opacity(0.28), lineWidth: 0.9)
            )
    }
}

public struct StatusDot: View {
    public let color: Color
    public var size: CGFloat = 7

    public init(color: Color, size: CGFloat = 7) {
        self.color = color
        self.size = size
    }

    public var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .overlay(
                Circle()
                    .stroke(color.opacity(0.25), lineWidth: 3)
            )
    }
}

public enum DiffTextBuilder {
    public static func text(from segments: [DiffSegment], fontSize: CGFloat = 13) -> Text {
        segments.reduce(Text("")) { partial, segment in
            switch segment {
            case .equal(let value):
                return partial
                    + Text(value)
                    .font(ReedTheme.Fonts.body(fontSize))
                    .foregroundColor(ReedTheme.ink)
            case .removed(let value):
                return partial
                    + Text(value)
                    .font(ReedTheme.Fonts.body(fontSize))
                    .foregroundColor(ReedTheme.removed)
                    .strikethrough(true, color: ReedTheme.removed)
            case .inserted(let value):
                return partial
                    + Text(value)
                    .font(ReedTheme.Fonts.body(fontSize, weight: .medium))
                    .foregroundColor(ReedTheme.inserted)
                    .underline(true, color: ReedTheme.inserted)
            }
        }
    }
}
