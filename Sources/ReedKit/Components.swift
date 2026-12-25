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
                RoundedRectangle(cornerRadius: ReedTheme.Radius.panel, style: .continuous)
                    .fill(ReedTheme.panel)
            )
            .overlay(
                RoundedRectangle(cornerRadius: ReedTheme.Radius.panel, style: .continuous)
                    .stroke(ReedTheme.border, lineWidth: ReedTheme.Stroke.ui)
            )
    }
}

public struct ReedSectionHeader<Accessory: View>: View {
    public let title: String
    private let accessory: Accessory

    public init(_ title: String, @ViewBuilder accessory: () -> Accessory) {
        self.title = title
        self.accessory = accessory()
    }

    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(ReedTheme.Fonts.sectionHeader)
                .foregroundStyle(ReedTheme.ink)
            Spacer(minLength: 8)
            accessory
                .font(ReedTheme.Fonts.caption)
                .foregroundStyle(ReedTheme.secondaryInk)
        }
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension ReedSectionHeader where Accessory == EmptyView {
    public init(_ title: String) {
        self.init(title) { EmptyView() }
    }
}

public struct ReedSection<Accessory: View, Content: View>: View {
    private let title: String
    private let accessory: Accessory
    private let content: Content

    public init(
        _ title: String,
        @ViewBuilder accessory: () -> Accessory,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.accessory = accessory()
        self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ReedSectionHeader(title) { accessory }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension ReedSection where Accessory == EmptyView {
    public init(_ title: String, @ViewBuilder content: () -> Content) {
        self.init(title, accessory: { EmptyView() }, content: content)
    }
}

public struct ReedControlVisualState: OptionSet, Sendable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let hovered = ReedControlVisualState(rawValue: 1 << 0)
    public static let pressed = ReedControlVisualState(rawValue: 1 << 1)
    public static let focused = ReedControlVisualState(rawValue: 1 << 2)
    public static let disabled = ReedControlVisualState(rawValue: 1 << 3)
}

private struct ReedForcedControlStateKey: EnvironmentKey {
    static let defaultValue: ReedControlVisualState? = nil
}

extension EnvironmentValues {
    public var reedForcedControlState: ReedControlVisualState? {
        get { self[ReedForcedControlStateKey.self] }
        set { self[ReedForcedControlStateKey.self] = newValue }
    }
}

struct ReedInputWell: ViewModifier {
    let isFocused: Bool
    let isEnabled: Bool

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: ReedTheme.Radius.control, style: .continuous)
                    .fill(isEnabled ? ReedTheme.controlFill : ReedTheme.controlDisabledFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: ReedTheme.Radius.control, style: .continuous)
                    .strokeBorder(
                        isEnabled ? ReedTheme.controlStroke : ReedTheme.border,
                        lineWidth: ReedTheme.Stroke.ui
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: ReedTheme.Radius.control + 4, style: .continuous)
                    .strokeBorder(ReedTheme.accent, lineWidth: ReedTheme.Stroke.focus)
                    .padding(-4)
                    .allowsHitTesting(false)
                    .opacity(isFocused && isEnabled ? 1 : 0)
            )
    }
}

extension View {
    func reedInputWell(isFocused: Bool = false, isEnabled: Bool = true) -> some View {
        modifier(ReedInputWell(isFocused: isFocused, isEnabled: isEnabled))
    }
}

struct ReedBadge<Content: View>: View {
    private let fill: Color
    private let stroke: Color
    private let foreground: Color
    private let content: Content

    init(
        fill: Color = ReedTheme.panelSoft,
        stroke: Color = ReedTheme.border,
        foreground: Color = ReedTheme.secondaryInk,
        @ViewBuilder content: () -> Content
    ) {
        self.fill = fill
        self.stroke = stroke
        self.foreground = foreground
        self.content = content()
    }

    var body: some View {
        content
            .font(ReedTheme.Fonts.badge)
            .foregroundStyle(foreground)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(Capsule(style: .circular).fill(fill))
            .overlay(Capsule(style: .circular).stroke(stroke, lineWidth: ReedTheme.Stroke.ui))
    }
}

public struct CategoryBadge: View {
    public let category: MistakeCategory

    public init(category: MistakeCategory) {
        self.category = category
    }

    public var body: some View {
        ReedBadge {
            HStack(spacing: 4) {
                Image(systemName: category.symbolName)
                    .font(ReedTheme.Fonts.captionMedium)
                Text(category.title)
                    .font(ReedTheme.Fonts.captionMedium)
            }
        }
    }
}

private struct ReedButtonChrome: View {
    let configuration: ButtonStyleConfiguration
    let variant: ReedButtonVariant
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isFocused) private var isFocused
    @Environment(\.reedForcedControlState) private var forcedState
    @State private var isHovering = false

    private var effectiveEnabled: Bool {
        if let forcedState { return !forcedState.contains(.disabled) }
        return isEnabled
    }

    private var effectiveHovering: Bool {
        if let forcedState { return forcedState.contains(.hovered) }
        return isHovering
    }

    private var effectivePressed: Bool {
        if let forcedState { return forcedState.contains(.pressed) }
        return configuration.isPressed
    }

    private var effectiveFocused: Bool {
        if let forcedState { return forcedState.contains(.focused) }
        return isFocused
    }

    var body: some View {
        configuration.label
            .font(font)
            .foregroundStyle(foreground)
            .lineLimit(1)
            .padding(.horizontal, horizontalPadding)
            .frame(width: fixedWidth, height: 32)
            .frame(maxWidth: expandsWidth ? CGFloat.infinity : nil)
            .background(shape.fill(fill))
            .overlay(shape.strokeBorder(stroke, lineWidth: ReedTheme.Stroke.ui))
            .overlay(focusRing)
            .contentShape(shape)
            .onHover { isHovering = $0 }
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: ReedTheme.Radius.control, style: .continuous)
    }

    @ViewBuilder private var focusRing: some View {
        if isNavigation {
            shape
                .strokeBorder(ReedTheme.accent, lineWidth: ReedTheme.Stroke.focus)
                .allowsHitTesting(false)
                .opacity(effectiveFocused && effectiveEnabled ? 1 : 0)
        } else {
            RoundedRectangle(cornerRadius: ReedTheme.Radius.control + 4, style: .continuous)
                .strokeBorder(ReedTheme.accent, lineWidth: ReedTheme.Stroke.focus)
                .padding(-4)
                .allowsHitTesting(false)
                .opacity(effectiveFocused && effectiveEnabled ? 1 : 0)
        }
    }

    private var font: Font {
        ReedTheme.Fonts.control
    }

    private var foreground: Color {
        if !effectiveEnabled {
            return ReedTheme.tertiaryInk
        }
        switch variant {
        case .primary:
            return ReedTheme.accentContrast
        case .secondary:
            return ReedTheme.ink
        case .destructive:
            return ReedTheme.removed
        case .quiet, .icon, .navigation:
            return effectiveHovering || effectivePressed ? ReedTheme.ink : ReedTheme.secondaryInk
        case .toggleChip(let isOn):
            return isOn || effectiveHovering || effectivePressed ? ReedTheme.ink : ReedTheme.secondaryInk
        }
    }

    private var fill: Color {
        if !effectiveEnabled {
            switch variant {
            case .primary, .secondary, .destructive, .toggleChip:
                return ReedTheme.controlDisabledFill
            case .quiet, .icon, .navigation:
                return Color.clear
            }
        }
        let pressed = effectivePressed && effectiveEnabled
        let hovering = effectiveHovering && effectiveEnabled
        switch variant {
        case .primary:
            return ReedTheme.accent.opacity(pressed ? 0.82 : hovering ? 0.92 : 1)
        case .secondary:
            return pressed ? ReedTheme.controlPressed : hovering ? ReedTheme.rowHover : ReedTheme.controlFill
        case .destructive:
            if pressed { return ReedTheme.removedWashPressed }
            if hovering { return ReedTheme.removedWashHover }
            return ReedTheme.removedWash
        case .quiet, .icon:
            return pressed ? ReedTheme.controlPressed : hovering ? ReedTheme.rowHover : Color.clear
        case .navigation:
            return pressed ? ReedTheme.controlPressed : hovering ? ReedTheme.rowHover : Color.clear
        case .toggleChip(let isOn):
            if isOn {
                return pressed
                    ? ReedTheme.accentWashPressed
                    : hovering
                        ? ReedTheme.accentWashHover
                        : ReedTheme.accentWash
            }
            return pressed ? ReedTheme.controlPressed : hovering ? ReedTheme.rowHover : ReedTheme.controlFill
        }
    }

    private var stroke: Color {
        if !effectiveEnabled {
            switch variant {
            case .primary, .secondary, .destructive, .toggleChip:
                return ReedTheme.border
            case .quiet, .icon, .navigation:
                return Color.clear
            }
        }
        switch variant {
        case .primary, .quiet, .icon, .navigation:
            return Color.clear
        case .secondary:
            return ReedTheme.controlStroke
        case .destructive:
            return ReedTheme.removed.opacity(0.35)
        case .toggleChip(let isOn):
            return isOn ? ReedTheme.accent : ReedTheme.controlStroke
        }
    }

    private var horizontalPadding: CGFloat {
        switch variant {
        case .icon, .navigation:
            return 0
        case .primary, .secondary, .destructive:
            return 16
        case .quiet, .toggleChip:
            return 12
        }
    }

    private var fixedWidth: CGFloat? {
        switch variant {
        case .icon:
            return 32
        default:
            return nil
        }
    }

    private var expandsWidth: Bool {
        isNavigation
    }

    private var isNavigation: Bool {
        if case .navigation = variant { return true }
        return false
    }
}

private enum ReedButtonVariant {
    case primary
    case secondary
    case destructive
    case quiet
    case toggleChip(isOn: Bool)
    case icon
    case navigation
}

public struct ReedPrimaryButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        ReedButtonChrome(configuration: configuration, variant: .primary)
    }
}

public struct ReedSecondaryButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        ReedButtonChrome(configuration: configuration, variant: .secondary)
    }
}

public struct ReedDestructiveButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        ReedButtonChrome(configuration: configuration, variant: .destructive)
    }
}

public struct ReedQuietButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        ReedButtonChrome(configuration: configuration, variant: .quiet)
    }
}

public struct ReedQuietIconButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        ReedButtonChrome(configuration: configuration, variant: .icon)
    }
}

public struct ReedToggleChipButtonStyle: ButtonStyle {
    public let isOn: Bool

    public init(isOn: Bool) {
        self.isOn = isOn
    }

    public func makeBody(configuration: Configuration) -> some View {
        ReedButtonChrome(configuration: configuration, variant: .toggleChip(isOn: isOn))
    }
}

public struct ReedNavigationButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        ReedButtonChrome(configuration: configuration, variant: .navigation)
    }
}

public struct ReedRowButtonStyle: ButtonStyle {
    public enum Kind {
        case sidebar
        case archive
    }

    public let kind: Kind
    public let selected: Bool

    public init(kind: Kind, selected: Bool) {
        self.kind = kind
        self.selected = selected
    }

    public func makeBody(configuration: Configuration) -> some View {
        ReedRowButtonChrome(configuration: configuration, kind: kind, selected: selected)
    }
}

private struct ReedRowButtonChrome: View {
    let configuration: ButtonStyleConfiguration
    let kind: ReedRowButtonStyle.Kind
    let selected: Bool
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isFocused) private var isFocused
    @Environment(\.reedForcedControlState) private var forcedState
    @State private var isHovering = false

    private var effectiveEnabled: Bool {
        if let forcedState { return !forcedState.contains(.disabled) }
        return isEnabled
    }

    private var effectiveHovering: Bool {
        if let forcedState { return forcedState.contains(.hovered) }
        return isHovering
    }

    private var effectivePressed: Bool {
        if let forcedState { return forcedState.contains(.pressed) }
        return configuration.isPressed
    }

    private var effectiveFocused: Bool {
        if let forcedState { return forcedState.contains(.focused) }
        return isFocused
    }

    var body: some View {
        configuration.label
            .font(font)
            .foregroundStyle(rowForeground)
            .padding(.horizontal, horizontalPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(minHeight: minHeight, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: ReedTheme.Radius.control, style: .continuous)
                    .fill(fill)
            )
            .overlay(selectedStroke)
            .overlay(focusRing)
            .contentShape(RoundedRectangle(cornerRadius: ReedTheme.Radius.control, style: .continuous))
            .onHover { isHovering = $0 }
    }

    private var rowForeground: Color {
        if !effectiveEnabled {
            return ReedTheme.tertiaryInk
        }
        if case .sidebar = kind, !selected {
            return effectiveHovering || effectivePressed ? ReedTheme.ink : ReedTheme.secondaryInk
        }
        return ReedTheme.ink
    }

    private var font: Font {
        switch kind {
        case .sidebar:
            return selected ? ReedTheme.Fonts.sidebarItemSelected : ReedTheme.Fonts.sidebarItem
        case .archive:
            return selected ? ReedTheme.Fonts.rowTitleMedium : ReedTheme.Fonts.rowTitle
        }
    }

    private var horizontalPadding: CGFloat {
        switch kind {
        case .sidebar:
            return 8
        case .archive:
            return 16
        }
    }

    private var minHeight: CGFloat {
        switch kind {
        case .sidebar:
            return 40
        case .archive:
            return 44
        }
    }

    private var fill: Color {
        if !effectiveEnabled {
            return ReedTheme.controlDisabledFill
        }
        if selected {
            switch kind {
            case .sidebar:
                if effectivePressed { return ReedTheme.sidebarSelectionPressed }
                return effectiveHovering ? ReedTheme.sidebarSelectionHover : ReedTheme.sidebarSelection
            case .archive:
                if effectivePressed { return ReedTheme.accentWashPressed }
                return effectiveHovering ? ReedTheme.accentWashHover : ReedTheme.accentWash
            }
        }
        if effectivePressed { return ReedTheme.controlPressed }
        return effectiveHovering ? ReedTheme.rowHover : Color.clear
    }

    @ViewBuilder private var selectedStroke: some View {
        if !effectiveEnabled {
            RoundedRectangle(cornerRadius: ReedTheme.Radius.control, style: .continuous)
                .strokeBorder(ReedTheme.border, lineWidth: ReedTheme.Stroke.ui)
        } else if case .archive = kind, selected {
            RoundedRectangle(cornerRadius: ReedTheme.Radius.control, style: .continuous)
                .strokeBorder(ReedTheme.accent.opacity(0.35), lineWidth: ReedTheme.Stroke.ui)
        }
    }

    private var focusRing: some View {
        RoundedRectangle(cornerRadius: ReedTheme.Radius.control + 4, style: .continuous)
            .strokeBorder(ReedTheme.accent, lineWidth: ReedTheme.Stroke.focus)
            .padding(-4)
            .allowsHitTesting(false)
            .opacity(effectiveFocused && effectiveEnabled ? 1 : 0)
    }
}

private struct ReedSegmentButtonChrome: View {
    let configuration: ButtonStyleConfiguration
    let isSelected: Bool
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isFocused) private var isFocused
    @Environment(\.reedForcedControlState) private var forcedState
    @State private var isHovering = false

    private var effectiveEnabled: Bool {
        if let forcedState { return !forcedState.contains(.disabled) }
        return isEnabled
    }

    private var effectiveHovering: Bool {
        if let forcedState { return forcedState.contains(.hovered) }
        return isHovering
    }

    private var effectivePressed: Bool {
        if let forcedState { return forcedState.contains(.pressed) }
        return configuration.isPressed
    }

    private var effectiveFocused: Bool {
        if let forcedState { return forcedState.contains(.focused) }
        return isFocused
    }

    var body: some View {
        configuration.label
            .font(ReedTheme.Fonts.control)
            .foregroundStyle(foreground)
            .lineLimit(1)
            .frame(width: 104, height: 28)
            .background(
                RoundedRectangle(cornerRadius: ReedTheme.Radius.inner, style: .continuous)
                    .fill(fill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: ReedTheme.Radius.inner, style: .continuous)
                    .strokeBorder(isSelected ? ReedTheme.border : Color.clear, lineWidth: ReedTheme.Stroke.ui)
            )
            .overlay(
                RoundedRectangle(cornerRadius: ReedTheme.Radius.inner, style: .continuous)
                    .strokeBorder(ReedTheme.accent, lineWidth: ReedTheme.Stroke.focus)
                    .allowsHitTesting(false)
                    .opacity(effectiveFocused && effectiveEnabled ? 1 : 0)
            )
            .contentShape(RoundedRectangle(cornerRadius: ReedTheme.Radius.inner, style: .continuous))
            .onHover { isHovering = $0 }
    }

    private var foreground: Color {
        if !effectiveEnabled {
            return ReedTheme.tertiaryInk
        }
        if isSelected || effectiveHovering || effectivePressed {
            return ReedTheme.ink
        }
        return ReedTheme.secondaryInk
    }

    private var fill: Color {
        if !effectiveEnabled {
            return isSelected ? ReedTheme.controlDisabledFill : Color.clear
        }
        if isSelected {
            return effectivePressed ? ReedTheme.controlPressed : ReedTheme.segmentSelected
        }
        if effectivePressed { return ReedTheme.segmentPressed }
        return effectiveHovering ? ReedTheme.segmentHover : Color.clear
    }
}

public struct ReedSegmentButtonStyle: ButtonStyle {
    public let isSelected: Bool

    public init(isSelected: Bool) {
        self.isSelected = isSelected
    }

    public func makeBody(configuration: Configuration) -> some View {
        ReedSegmentButtonChrome(configuration: configuration, isSelected: isSelected)
    }
}

public struct ReedSegmentedControl: View {
    @Binding public var selection: InsightRange

    public init(selection: Binding<InsightRange>) {
        self._selection = selection
    }

    public var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(InsightRange.allCases.enumerated()), id: \.offset) { _, range in
                Button {
                    selection = range
                } label: {
                    Text(range.title)
                }
                .buttonStyle(ReedSegmentButtonStyle(isSelected: selection == range))
                .accessibilityLabel(range.title)
                .accessibilityIdentifier("insights.range.\(range.rawValue)")
                .accessibilityAddTraits(selection == range ? [.isSelected] : [])
            }
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: ReedTheme.Radius.control, style: .continuous)
                .fill(ReedTheme.segmentTrack)
        )
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Time range")
    }
}

public struct ReedSearchField: View {
    @Binding public var text: String
    public var placeholder: String = "Search history"
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.reedForcedControlState) private var forcedState
    @FocusState private var isFocused: Bool

    public init(text: Binding<String>, placeholder: String = "Search history") {
        self._text = text
        self.placeholder = placeholder
    }

    private var effectiveEnabled: Bool {
        if let forcedState { return !forcedState.contains(.disabled) }
        return isEnabled
    }

    private var effectiveFocused: Bool {
        if let forcedState { return forcedState.contains(.focused) }
        return isFocused
    }

    public var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(ReedTheme.Fonts.bodyMedium)
                .foregroundStyle(effectiveEnabled ? ReedTheme.secondaryInk : ReedTheme.tertiaryInk)
            ZStack(alignment: .leading) {
                if text.isEmpty {
                    Text(placeholder)
                        .font(ReedTheme.Fonts.controlRegular)
                        .foregroundStyle(effectiveEnabled ? ReedTheme.secondaryInk : ReedTheme.tertiaryInk)
                        .lineLimit(1)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                TextField("", text: $text)
                    .textFieldStyle(.plain)
                    .font(ReedTheme.Fonts.controlRegular)
                    .foregroundStyle(effectiveEnabled ? ReedTheme.ink : ReedTheme.tertiaryInk)
                    .focused($isFocused)
                    .accessibilityLabel(placeholder)
                    .accessibilityIdentifier("insights.searchField")
            }
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(ReedTheme.Fonts.captionMedium)
                }
                .buttonStyle(ReedQuietIconButtonStyle())
                .environment(\.reedForcedControlState, nil)
                .accessibilityLabel("Clear search")
                .accessibilityIdentifier("insights.clearSearchButton")
            }
        }
        .padding(.horizontal, 12)
        .frame(width: 220, height: 32)
        .reedInputWell(isFocused: effectiveFocused, isEnabled: effectiveEnabled)
    }
}

struct ReedCategoryHeader: View {
    let category: MistakeCategory

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: category.symbolName)
                .font(ReedTheme.Fonts.bodyMedium)
                .foregroundStyle(ReedTheme.accent)
                .frame(width: ReedTheme.Layout.iconColumn, height: 16, alignment: .center)
            Text(category.title)
                .font(ReedTheme.Fonts.sectionHeader)
                .foregroundStyle(ReedTheme.secondaryInk)
        }
    }
}

struct ReedLockFooter: View {
    let text: String
    var trailing: String?
    var symbol: String

    init(text: String, trailing: String? = nil, symbol: String = "lock") {
        self.text = text
        self.trailing = trailing
        self.symbol = symbol
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol)
                .font(ReedTheme.Fonts.captionMedium)
                .frame(width: ReedTheme.Layout.iconColumn, height: 16, alignment: .center)
            Text(text)
                .font(ReedTheme.Fonts.caption)
                .foregroundStyle(ReedTheme.secondaryInk)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if let trailing {
                Text(trailing)
                    .font(ReedTheme.Fonts.caption)
                    .foregroundStyle(ReedTheme.secondaryInk)
                    .lineLimit(1)
            }
        }
        .foregroundStyle(ReedTheme.secondaryInk)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

public struct ReedEmptyState<Action: View>: View {
    public let icon: String
    public let title: String
    public let message: String
    private let titleIdentifier: String
    private let action: Action

    public init(
        icon: String,
        title: String,
        message: String,
        titleIdentifier: String = "reed.emptyState.title",
        @ViewBuilder action: () -> Action
    ) {
        self.icon = icon
        self.title = title
        self.message = message
        self.titleIdentifier = titleIdentifier
        self.action = action()
    }

    public var body: some View {
        VStack(spacing: 16) {
            ZStack {
                RoundedRectangle(cornerRadius: ReedTheme.Radius.control, style: .continuous)
                    .fill(ReedTheme.accentWash)
                    .frame(width: 32, height: 32)
                Image(systemName: icon)
                    .font(ReedTheme.Fonts.iconTile)
                    .foregroundStyle(ReedTheme.accent)
            }
            Text(title)
                .font(ReedTheme.Fonts.paneTitle)
                .foregroundStyle(ReedTheme.ink)
                .multilineTextAlignment(.center)
                .accessibilityIdentifier(titleIdentifier)
            Text(message)
                .font(ReedTheme.Fonts.body)
                .foregroundStyle(ReedTheme.secondaryInk)
                .multilineTextAlignment(.center)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 340)
            action
        }
        .frame(maxWidth: .infinity)
        .multilineTextAlignment(.center)
    }
}

extension ReedEmptyState where Action == EmptyView {
    public init(
        icon: String,
        title: String,
        message: String,
        titleIdentifier: String = "reed.emptyState.title"
    ) {
        self.init(icon: icon, title: title, message: message, titleIdentifier: titleIdentifier) {
            EmptyView()
        }
    }
}

public struct ReedDiffText: View {
    private let attributedText: NSAttributedString

    public init(segments: [DiffSegment]) {
        self.attributedText = SuggestionCardBuilder.attributedDiff(segments: segments)
    }

    public var body: some View {
        WavyDiffView(attributedText: attributedText)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

public struct StatusDot: View {
    public let color: Color
    public var size: CGFloat = 8

    public init(color: Color, size: CGFloat = 8) {
        self.color = color
        self.size = size
    }

    public var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .overlay(
                Circle()
                    .stroke(color.opacity(0.25), lineWidth: ReedTheme.Stroke.ui)
            )
    }
}

struct ReedListMarker: View {
    var body: some View {
        Circle()
            .fill(ReedTheme.secondaryInk)
            .frame(width: 4, height: 4)
            .frame(width: ReedTheme.Layout.iconColumn, alignment: .center)
            .padding(.top, 8)
    }
}
