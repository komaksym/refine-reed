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
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(ReedTheme.panel)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(ReedTheme.border, lineWidth: 1)
            )
    }
}

public struct ReedSectionHeader: View {
    public let title: String

    public init(_ title: String) {
        self.title = title
    }

    public var body: some View {
        Text(title)
            .font(ReedTheme.Fonts.sectionHeader)
            .foregroundStyle(ReedTheme.ink)
            .padding(.bottom, 7)
    }
}

public struct ReedCardSection<Content: View>: View {
    private let title: String
    private let content: Content

    public init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ReedSectionHeader(title)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ReedInputWell: ViewModifier {
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(ReedTheme.controlFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(ReedTheme.controlStroke, lineWidth: 1)
            )
    }
}

extension View {
    func reedInputWell(cornerRadius: CGFloat = 6) -> some View {
        modifier(ReedInputWell(cornerRadius: cornerRadius))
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
                .font(.system(size: compact ? 9.5 : 10, weight: .medium))
            Text(category.title)
                .font(.system(size: compact ? 10.5 : 11, weight: .medium))
        }
        .foregroundStyle(ReedTheme.secondaryInk)
        .padding(.horizontal, compact ? 6 : 7)
        .padding(.vertical, compact ? 2.5 : 3)
        .background(Capsule(style: .continuous).fill(ReedTheme.panelSoft))
        .overlay(Capsule(style: .continuous).stroke(ReedTheme.border, lineWidth: 0.5))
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
                if index > 0 && selection != range && selection != InsightRange.allCases[index - 1] {
                    Rectangle()
                        .fill(ReedTheme.border)
                        .frame(width: 1, height: 14)
                }
                Button {
                    selection = range
                } label: {
                    Text(range.title)
                        .font(ReedTheme.Fonts.control)
                        .foregroundStyle(selection == range ? ReedTheme.ink : ReedTheme.secondaryInk)
                        .padding(.horizontal, 12)
                        .frame(height: 24)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(selection == range ? ReedTheme.segmentSelected : Color.clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == range ? [.isSelected] : [])
            }
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(ReedTheme.segmentTrack)
        )
        .fixedSize()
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
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(ReedTheme.tertiaryInk)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(ReedTheme.ink)
                .accessibilityLabel(placeholder)
                .accessibilityIdentifier("insights.searchField")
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
                .accessibilityIdentifier("insights.clearSearchButton")
            }
        }
        .padding(.horizontal, 10)
        .frame(width: 220, height: 32)
        .reedInputWell(cornerRadius: 7)
    }
}

public struct ReedPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(ReedTheme.Fonts.control)
            .foregroundStyle(isEnabled ? ReedTheme.accentContrast : ReedTheme.secondaryInk)
            .padding(.horizontal, 14)
            .frame(height: 32)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(fillColor(isPressed: configuration.isPressed))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(isEnabled ? Color.clear : ReedTheme.controlStroke, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    private func fillColor(isPressed: Bool) -> Color {
        guard isEnabled else { return ReedTheme.controlFill }
        return isPressed ? ReedTheme.accent.opacity(0.82) : ReedTheme.accent
    }
}

public struct ReedSecondaryButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(ReedTheme.Fonts.control)
            .foregroundStyle(ReedTheme.ink)
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(configuration.isPressed ? ReedTheme.panelSoft : ReedTheme.controlFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(ReedTheme.controlStroke, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}

public struct ReedDestructiveButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(ReedTheme.Fonts.control)
            .foregroundStyle(ReedTheme.removed)
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(configuration.isPressed ? ReedTheme.removedWash.opacity(0.72) : ReedTheme.removedWash)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(ReedTheme.removed.opacity(0.42), lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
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
                    .stroke(color.opacity(0.25), lineWidth: 2)
            )
    }
}

public enum DiffTextBuilder {
    public static func text(from segments: [DiffSegment], fontSize: CGFloat = 13.5) -> Text {
        var output = Text("")
        for (index, segment) in segments.enumerated() {
            switch segment {
            case .equal(let value):
                output =
                    output
                    + Text(value)
                    .font(ReedTheme.Fonts.body(fontSize))
                    .foregroundColor(ReedTheme.ink)
            case .removed(let value):
                output =
                    output
                    + Text(value)
                    .font(ReedTheme.Fonts.body(fontSize))
                    .foregroundColor(ReedTheme.removed)
                    .strikethrough(true, color: ReedTheme.removed)
                if index + 1 < segments.count, case .inserted = segments[index + 1] {
                    output =
                        output
                        + Text(" ")
                        .font(ReedTheme.Fonts.body(fontSize))
                        .foregroundColor(ReedTheme.ink)
                }
            case .inserted(let value):
                output =
                    output
                    + Text(value)
                    .font(ReedTheme.Fonts.body(fontSize, weight: .medium))
                    .foregroundColor(ReedTheme.inserted)
                    .underline(true, color: ReedTheme.inserted)
            }
        }
        return output
    }
}
