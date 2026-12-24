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
            Text(model.section.title)
                .font(ReedTheme.Fonts.paneTitle)
                .foregroundStyle(ReedTheme.ink)
            Spacer(minLength: 8)
            titlebarAction
        }
        .padding(.leading, 18)
        .padding(.trailing, 16)
        .frame(height: 52)
        .frame(maxWidth: .infinity)
        .background(ReedTheme.canvas)
    }

    @ViewBuilder
    private var titlebarAction: some View {
        switch model.section {
        case .insights:
            ReedSearchField(
                text: Binding(
                    get: { model.searchText },
                    set: { model.setSearchText($0) }
                )
            )
        case .coaching:
            Button {
                model.generateCoachingNow()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 11, weight: .semibold))
                    Text("Generate report")
                }
            }
            .buttonStyle(ReedPrimaryButtonStyle())
            .accessibilityLabel("Generate coaching report now")
        case .settings:
            EmptyView()
        }
    }
}

struct SidebarView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer().frame(height: 52)

            VStack(alignment: .leading, spacing: 18) {
                sidebarGroup("Workspace", sections: [.insights, .coaching])
                sidebarGroup("Preferences", sections: [.settings])
            }
            .padding(.horizontal, 10)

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
        VStack(alignment: .leading, spacing: 4) {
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

            VStack(alignment: .leading, spacing: 4) {
                if !model.accessibilityTrusted && model.section != .settings {
                    Button {
                        model.openSection(.settings)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(ReedTheme.butter)
                            Text("Enable Accessibility")
                                .font(ReedTheme.Fonts.sidebarFooter)
                                .foregroundStyle(ReedTheme.ink)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Accessibility permission needed. Open Settings.")
                } else {
                    HStack(spacing: 6) {
                        StatusDot(color: model.needsAttention ? ReedTheme.butter : ReedTheme.accent, size: 6)
                        Text(model.statusText)
                            .font(ReedTheme.Fonts.sidebarFooter)
                            .foregroundStyle(ReedTheme.ink)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                }
                Text("History stays on this Mac")
                    .font(ReedTheme.Fonts.sidebarFooter)
                    .foregroundStyle(ReedTheme.secondaryInk)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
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
            HStack(spacing: 9) {
                Image(systemName: section.symbolName)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(selected ? ReedTheme.ink : ReedTheme.secondaryInk)
                    .frame(width: 18)
                Text(section.title)
                    .font(selected ? ReedTheme.Fonts.sidebarItemSelected : ReedTheme.Fonts.sidebarItem)
                    .foregroundStyle(selected ? ReedTheme.ink : ReedTheme.secondaryInk)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(rowBackground)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private var rowBackground: Color {
        if selected { return ReedTheme.sidebarSelection }
        return isHovering ? ReedTheme.rowHover : Color.clear
    }
}
