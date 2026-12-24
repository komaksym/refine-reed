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
        HStack(spacing: 12) {
            TitlebarNavigationPill(model: model)
            Text(model.section.title)
                .font(ReedTheme.Fonts.paneTitle)
                .foregroundStyle(ReedTheme.ink)
                .accessibilityIdentifier("titlebar.sectionTitle")
            Spacer(minLength: 8)
            titlebarAction
        }
        .padding(.horizontal, 16)
        .frame(height: 52)
        .frame(maxWidth: .infinity)
        .background(ReedTheme.canvas)
    }

    @ViewBuilder
    private var titlebarAction: some View {
        switch model.section {
        case .insights, .settings:
            EmptyView()
        case .coaching:
            Button {
                model.generateCoachingNow()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "sparkles")
                        .font(ReedTheme.Fonts.bodyMedium)
                    Text("Generate report")
                }
            }
            .buttonStyle(ReedPrimaryButtonStyle())
            .accessibilityLabel("Generate report")
            .accessibilityIdentifier("titlebar.generateReportButton")
        }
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
                .frame(width: ReedTheme.Stroke.ui, height: 16)
            navigationButton(
                symbol: "chevron.right",
                label: "Forward",
                identifier: "titlebar.forwardButton",
                enabled: model.canGoForward
            ) {
                model.goForward()
            }
        }
        .frame(width: 80, height: 32)
        .background(
            RoundedRectangle(cornerRadius: ReedTheme.Radius.control, style: .continuous)
                .fill(ReedTheme.panel)
        )
        .overlay(
            RoundedRectangle(cornerRadius: ReedTheme.Radius.control, style: .continuous)
                .stroke(ReedTheme.border, lineWidth: ReedTheme.Stroke.ui)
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
            Spacer().frame(height: 52)

            VStack(alignment: .leading, spacing: 24) {
                sidebarGroup("Workspace", sections: [.insights, .coaching])
                sidebarGroup("Preferences", sections: [.settings])
            }
            .padding(.horizontal, 8)
            .padding(.top, 8)

            Spacer(minLength: 16)

            sidebarFooter
        }
        .frame(width: 220)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(ReedTheme.sidebar)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(ReedTheme.border)
                .frame(width: ReedTheme.Stroke.ui)
        }
    }

    private func sidebarGroup(_ title: String, sections: [AppSection]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(ReedTheme.Fonts.sidebarSection)
                .foregroundStyle(ReedTheme.secondaryInk)
                .padding(.horizontal, 8)
            VStack(spacing: 4) {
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
            Rectangle()
                .fill(ReedTheme.border)
                .frame(height: ReedTheme.Stroke.ui)

            HStack(spacing: 8) {
                StatusDot(color: model.needsAttention ? ReedTheme.butter : ReedTheme.accent, size: 8)
                Text("v1.0.0 · Local history")
                    .font(ReedTheme.Fonts.caption)
                    .foregroundStyle(ReedTheme.secondaryInk)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct SidebarButton: View {
    let section: AppSection
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: section.symbolName)
                    .font(ReedTheme.Fonts.iconTile)
                    .symbolVariant(.fill)
                    .foregroundStyle(selected ? ReedTheme.ink : ReedTheme.secondaryInk)
                    .frame(width: 20, alignment: .leading)
                Text(section.title)
                    .font(selected ? ReedTheme.Fonts.sidebarItemSelected : ReedTheme.Fonts.sidebarItem)
                    .foregroundStyle(selected ? ReedTheme.ink : ReedTheme.secondaryInk)
                Spacer(minLength: 0)
            }
        }
        .buttonStyle(ReedRowButtonStyle(kind: .sidebar, selected: selected))
        .accessibilityLabel(section.title)
        .accessibilityIdentifier("sidebar.\(section.rawValue)")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}
