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
            .background(ReedTheme.canvas)
        }
        .frame(minWidth: 760, minHeight: 620)
        .background(ReedTheme.canvas)
    }
}

struct SidebarView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                ReedMark(size: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Refine Reed")
                        .font(ReedTheme.Fonts.display(17, weight: .semibold))
                        .foregroundStyle(ReedTheme.ink)
                    Text("Neutral Polish, always on")
                        .font(ReedTheme.Fonts.body(10.5))
                        .foregroundStyle(ReedTheme.secondaryInk)
                        .lineLimit(1)
                }
            }
            .padding(.top, 40)
            .padding(.horizontal, 16)

            Spacer().frame(height: 24)

            VStack(alignment: .leading, spacing: 20) {
                sidebarGroup("Workspace", sections: [.insights, .coaching])
                sidebarGroup("Preferences", sections: [.settings])
            }
            .padding(.horizontal, 10)

            Spacer(minLength: 16)

            sidebarFooter
                .padding(.horizontal, 10)
                .padding(.bottom, 14)
        }
        .frame(width: 220)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(ReedTheme.sidebar)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(ReedTheme.border.opacity(0.75))
                .frame(width: 1)
        }
    }

    private func sidebarGroup(_ title: String, sections: [AppSection]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(ReedTheme.Fonts.label(11.5, weight: .medium))
                .foregroundStyle(ReedTheme.tertiaryInk)
                .padding(.horizontal, 10)
            VStack(spacing: 3) {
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
        VStack(alignment: .leading, spacing: 9) {
            if !model.accessibilityTrusted {
                Button {
                    model.openSection(.settings)
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(ReedTheme.butter)
                        Text("Accessibility permission needed")
                            .font(ReedTheme.Fonts.label(11, weight: .medium))
                            .foregroundStyle(ReedTheme.ink)
                            .lineLimit(1)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            HStack(spacing: 7) {
                StatusDot(color: model.needsAttention ? ReedTheme.butter : ReedTheme.accent)
                Text(model.statusText)
                    .font(ReedTheme.Fonts.label(11.5, weight: .medium))
                    .foregroundStyle(ReedTheme.ink)
                    .lineLimit(1)
            }
            Text("History stays on this Mac")
                .font(ReedTheme.Fonts.body(10.5))
                .foregroundStyle(ReedTheme.secondaryInk)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(ReedTheme.panel.opacity(0.7))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(ReedTheme.border.opacity(0.85), lineWidth: 0.8)
        )
    }
}

struct SidebarButton: View {
    let section: AppSection
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: section.symbolName)
                    .font(.system(size: 13.5, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? ReedTheme.ink : ReedTheme.secondaryInk)
                    .frame(width: 18)
                Text(section.title)
                    .font(ReedTheme.Fonts.body(13.5, weight: selected ? .medium : .regular))
                    .foregroundStyle(selected ? ReedTheme.ink : ReedTheme.secondaryInk)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 38)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(selected ? ReedTheme.sidebarSelection : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}
