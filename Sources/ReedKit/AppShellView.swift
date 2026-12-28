import ReedCore
import SwiftUI

public struct AppShellView: View {
    @ObservedObject public var model: AppModel

    public init(model: AppModel) {
        self.model = model
    }

    public var body: some View {
        HStack(spacing: 0) {
            SidebarView(model: model)
            VStack(spacing: 0) {
                DetailTitlebar(model: model)
                Group {
                    switch model.section {
                    case .insights:
                        InsightsView(model: model)
                    case .coaching:
                        CoachingView(model: model)
                    case .settings:
                        SettingsView(model: model)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(ReedTheme.canvas)
        }
        .frame(minWidth: 760, minHeight: 620)
        .background(ReedTheme.canvas)
    }
}

struct DetailTitlebar: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(spacing: ReedTheme.Spacing.md) {
            TitlebarNavigationPill(model: model)
            Text(model.section.title)
                .font(ReedTheme.Fonts.paneTitle)
                .foregroundStyle(ReedTheme.ink)
                .accessibilityIdentifier("titlebar.sectionTitle")
            Spacer(minLength: ReedTheme.Spacing.sm)
        }
        .padding(.horizontal, ReedTheme.Spacing.pageHorizontal)
        .frame(height: ReedTheme.Size.titlebarHeight)
        .frame(maxWidth: .infinity)
        .background(ReedTheme.canvas)
    }
}

private struct TitlebarNavigationPill: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(spacing: 0) {
            navigationButton(
                symbol: "chevron.left",
                label: "Back",
                identifier: "titlebar.backButton",
                enabled: model.canGoBack
            ) {
                model.goBack()
            }
            Rectangle()
                .fill(ReedTheme.border)
                .frame(width: ReedTheme.Stroke.ui, height: ReedTheme.Spacing.lg)
            navigationButton(
                symbol: "chevron.right",
                label: "Forward",
                identifier: "titlebar.forwardButton",
                enabled: model.canGoForward
            ) {
                model.goForward()
            }
        }
        .frame(width: ReedTheme.Size.navPillWidth, height: ReedTheme.Size.controlHeight)
        .background(
            RoundedRectangle(cornerRadius: ReedTheme.Radius.control, style: .continuous)
                .fill(ReedTheme.panel)
        )
        .overlay(
            RoundedRectangle(cornerRadius: ReedTheme.Radius.control, style: .continuous)
                .strokeBorder(ReedTheme.border, lineWidth: ReedTheme.Stroke.ui)
        )
    }

    private func navigationButton(
        symbol: String,
        label: String,
        identifier: String,
        enabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(ReedTheme.Fonts.bodyMedium)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(ReedNavigationButtonStyle())
        .disabled(!enabled)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }
}

struct SidebarView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer().frame(height: ReedTheme.Size.titlebarHeight)

            VStack(alignment: .leading, spacing: ReedTheme.Spacing.sidebarGroupGap) {
                sidebarGroup("Workspace", sections: [.insights, .coaching])
                sidebarGroup("Preferences", sections: [.settings])
            }
            .padding(.horizontal, ReedTheme.Spacing.sm)
            .padding(.top, ReedTheme.Spacing.sm)

            Spacer(minLength: ReedTheme.Spacing.lg)

            sidebarFooter
        }
        .frame(width: ReedTheme.Size.sidebarWidth)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(ReedTheme.sidebar)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(ReedTheme.border)
                .frame(width: ReedTheme.Stroke.ui)
        }
    }

    private func sidebarGroup(_ title: String, sections: [AppSection]) -> some View {
        VStack(alignment: .leading, spacing: ReedTheme.Spacing.sm) {
            Text(title)
                .font(ReedTheme.Fonts.sidebarSection)
                .foregroundStyle(ReedTheme.secondaryInk)
                .padding(.horizontal, ReedTheme.Spacing.sm)
            VStack(spacing: ReedTheme.Spacing.xs) {
                ForEach(sections) { section in
                    SidebarButton(
                        section: section,
                        selected: model.section == section
                    ) {
                        model.openSection(section)
                    }
                }
            }
        }
    }

    private var sidebarFooter: some View {
        VStack(alignment: .leading, spacing: 0) {
            ReedDivider(inset: .full)

            if model.needsAttention {
                Button {
                    model.openSection(.settings)
                } label: {
                    HStack(spacing: ReedTheme.Spacing.sm) {
                        StatusDot(color: ReedTheme.butter, size: ReedTheme.Spacing.sm)
                        Text(model.statusText)
                            .font(ReedTheme.Fonts.caption)
                            .foregroundStyle(ReedTheme.ink)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(ReedTheme.Fonts.captionMedium)
                            .foregroundStyle(ReedTheme.secondaryInk)
                            .accessibilityHidden(true)
                    }
                }
                .buttonStyle(ReedRowButtonStyle(kind: .sidebar, selected: false))
                .padding(.horizontal, ReedTheme.Spacing.sm)
                .padding(.vertical, ReedTheme.Spacing.xs)
                .accessibilityLabel("\(model.statusText). Open Settings")
                .accessibilityIdentifier("sidebar.statusButton")
            } else {
                HStack(spacing: ReedTheme.Spacing.sm) {
                    StatusDot(color: ReedTheme.accent, size: ReedTheme.Spacing.sm)
                    Text("v1.0.0 · Local history")
                        .font(ReedTheme.Fonts.caption)
                        .foregroundStyle(ReedTheme.secondaryInk)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, ReedTheme.Spacing.lg)
                .padding(.vertical, ReedTheme.Spacing.md)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

struct SidebarButton: View {
    let section: AppSection
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: ReedTheme.Spacing.sm) {
                Image(systemName: section.symbolName)
                    .font(ReedTheme.Fonts.iconTile)
                    .symbolVariant(.fill)
                    .frame(width: ReedTheme.Size.iconColumn, alignment: .leading)
                Text(section.title)
                    .font(selected ? ReedTheme.Fonts.sidebarItemSelected : ReedTheme.Fonts.sidebarItem)
                Spacer(minLength: 0)
            }
        }
        .buttonStyle(ReedRowButtonStyle(kind: .sidebar, selected: selected))
        .accessibilityLabel(section.title)
        .accessibilityIdentifier("sidebar.\(section.rawValue)")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}
