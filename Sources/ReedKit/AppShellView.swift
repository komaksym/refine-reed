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
        HStack(spacing: 10) {
            TitlebarNavigationPill(model: model)
            Text(model.section.title)
                .font(ReedTheme.Fonts.paneTitle)
                .foregroundStyle(ReedTheme.secondaryInk)
                .accessibilityIdentifier("titlebar.sectionTitle")
            Spacer(minLength: 8)
            titlebarAction
        }
        .padding(.leading, 16)
        .padding(.trailing, 16)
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
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 12, weight: .medium))
                    Text("Generate report")
                }
            }
            .buttonStyle(ReedSecondaryButtonStyle())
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
                .frame(width: 1, height: 18)
            navigationButton(
                symbol: "chevron.right",
                label: "Forward",
                identifier: "titlebar.forwardButton",
                enabled: model.canGoForward
            ) {
                model.goForward()
            }
        }
        .frame(width: 80, height: 34)
        .background(
            Capsule()
                .fill(ReedTheme.panel)
        )
        .overlay(
            Capsule()
                .stroke(ReedTheme.border, lineWidth: 0.5)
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
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(enabled ? ReedTheme.secondaryInk : ReedTheme.tertiaryInk.opacity(0.55))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
            .padding(.horizontal, 10)
            .padding(.top, 4)

            Spacer(minLength: 16)

            sidebarFooter
        }
        .frame(width: 220)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(ReedTheme.sidebar)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(ReedTheme.sidebarBorder)
                .frame(width: 1)
        }
    }

    private func sidebarGroup(_ title: String, sections: [AppSection]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(ReedTheme.Fonts.sidebarSection)
                .foregroundStyle(ReedTheme.secondaryInk)
                .padding(.horizontal, 10)
            VStack(spacing: 2) {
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
                .fill(ReedTheme.sidebarDivider)
                .frame(height: 1)

            HStack(spacing: 6) {
                StatusDot(color: model.needsAttention ? ReedTheme.butter : ReedTheme.accent, size: 6)
                Text("v1.0.0 · Local history")
                    .font(ReedTheme.Fonts.sidebarFooter)
                    .foregroundStyle(ReedTheme.secondaryInk)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct SidebarButton: View {
    let section: AppSection
    let selected: Bool
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: section.symbolName)
                    .font(.system(size: 15.5, weight: .medium))
                    .symbolVariant(.fill)
                    .foregroundStyle(ReedTheme.ink)
                    .frame(width: 20)
                Text(section.title)
                    .font(selected ? ReedTheme.Fonts.sidebarItemSelected : ReedTheme.Fonts.sidebarItem)
                    .foregroundStyle(selected ? ReedTheme.ink : ReedTheme.secondaryInk)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 38)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(rowBackground)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityLabel(section.title)
        .accessibilityIdentifier("sidebar.\(section.rawValue)")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private var rowBackground: Color {
        if selected { return ReedTheme.sidebarSelection }
        return isHovering ? ReedTheme.rowHover : Color.clear
    }
}
