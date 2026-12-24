import ReedCore
import SwiftUI

public struct SuggestionCardView: View {
    public let presentation: SuggestionCardPresentation
    public let cardWidth: CGFloat
    public let maxDiffHeight: CGFloat?
    public let onApply: () -> Void
    public let onDismiss: () -> Void
    public let onToggleWhy: () -> Void
    public let onToggleEdit: (Int) -> Void

    public init(
        presentation: SuggestionCardPresentation,
        cardWidth: CGFloat = 420,
        maxDiffHeight: CGFloat? = nil,
        onApply: @escaping () -> Void,
        onDismiss: @escaping () -> Void,
        onToggleWhy: @escaping () -> Void,
        onToggleEdit: @escaping (Int) -> Void
    ) {
        self.presentation = presentation
        self.cardWidth = cardWidth
        self.maxDiffHeight = maxDiffHeight
        self.onApply = onApply
        self.onDismiss = onDismiss
        self.onToggleWhy = onToggleWhy
        self.onToggleEdit = onToggleEdit
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 8) {
                Text(presentation.headerTitle)
                    .font(ReedTheme.Fonts.control)
                    .foregroundStyle(ReedTheme.secondaryInk)
                Spacer(minLength: 8)
                Button(action: onToggleWhy) {
                    HStack(spacing: 8) {
                        Image(systemName: "sparkles")
                            .font(ReedTheme.Fonts.captionMedium)
                        Text(presentation.whyButtonTitle)
                    }
                }
                .buttonStyle(ReedToggleChipButtonStyle(isOn: presentation.explanationVisible))
                .accessibilityLabel("Why this change")
            }

            diffView

            if presentation.hasMultipleEdits {
                editToggles
            }

            if presentation.explanationVisible {
                Rectangle()
                    .fill(ReedTheme.border)
                    .frame(height: ReedTheme.Stroke.ui)
                VStack(alignment: .leading, spacing: 8) {
                    Text(presentation.explanationHeading)
                        .font(ReedTheme.Fonts.captionMedium)
                        .foregroundStyle(ReedTheme.secondaryInk)
                    ExplanationBullets(text: presentation.explanation)
                }
            }

            HStack(alignment: .center, spacing: 8) {
                Button(action: onDismiss) {
                    HStack(spacing: 8) {
                        Image(systemName: "trash")
                            .font(ReedTheme.Fonts.captionMedium)
                        Text("\(presentation.dismissTitle) (\(presentation.dismissHint))")
                    }
                }
                .buttonStyle(ReedQuietButtonStyle())
                .accessibilityLabel("Dismiss suggestion")

                Spacer(minLength: 8)

                Button(action: onApply) {
                    Text("\(presentation.applyTitle) (\(presentation.applyHint))")
                }
                .buttonStyle(ReedPrimaryButtonStyle())
                .disabled(!presentation.canApply)
                .accessibilityLabel("Apply suggestion")
            }
        }
        .padding(16)
        .frame(width: cardWidth, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: ReedTheme.Radius.panel, style: .continuous)
                .fill(ReedTheme.panel)
        )
    }

    @ViewBuilder private var diffView: some View {
        if let maxDiffHeight {
            ScrollView(.vertical, showsIndicators: true) {
                WavyDiffView(attributedText: presentation.attributedDiff)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: maxDiffHeight)
        } else {
            WavyDiffView(attributedText: presentation.attributedDiff)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var editToggles: some View {
        EditChipFlowLayout(spacing: 8) {
            ForEach(presentation.edits) { edit in
                let enabled = presentation.enabledEditIDs.contains(edit.id)
                Button {
                    onToggleEdit(edit.id)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: enabled ? "checkmark.circle.fill" : "circle")
                            .font(ReedTheme.Fonts.captionMedium)
                            .foregroundStyle(enabled ? ReedTheme.accent : ReedTheme.tertiaryInk)
                        Text(editChipLabel(edit))
                            .strikethrough(!enabled, color: ReedTheme.tertiaryInk)
                            .lineLimit(1)
                    }
                }
                .buttonStyle(ReedToggleChipButtonStyle(isOn: enabled))
                .accessibilityLabel("Toggle edit \(edit.originalText) to \(edit.replacement)")
            }
        }
    }

    private func editChipLabel(_ edit: SelectiveEdit) -> String {
        let before = edit.originalText.trimmingCharacters(in: .whitespacesAndNewlines)
        let after = edit.replacement.trimmingCharacters(in: .whitespacesAndNewlines)
        let left = before.isEmpty ? "∅" : before
        let right = after.isEmpty ? "∅" : after
        return "\(left) → \(right)"
    }
}

private struct EditChipFlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let limit = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > limit {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        let width = limit.isFinite ? min(widest, limit) : widest
        return CGSize(width: width, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

struct ExplanationBullets: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(SuggestionCardBuilder.bullets(from: text).enumerated()), id: \.offset) { _, line in
                HStack(alignment: .top, spacing: 8) {
                    Circle()
                        .fill(ReedTheme.secondaryInk)
                        .frame(width: 4, height: 4)
                        .padding(.top, 8)
                    Text(line)
                        .font(ReedTheme.Fonts.body)
                        .foregroundStyle(ReedTheme.ink)
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

public struct SuggestionErrorCardView: View {
    public let message: String
    public let isMissingKey: Bool
    public let cardWidth: CGFloat
    public let onDismiss: () -> Void
    public let onRetry: () -> Void
    public let onOpenSettings: () -> Void

    public init(
        message: String,
        isMissingKey: Bool,
        cardWidth: CGFloat = 420,
        onDismiss: @escaping () -> Void,
        onRetry: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void
    ) {
        self.message = message
        self.isMissingKey = isMissingKey
        self.cardWidth = cardWidth
        self.onDismiss = onDismiss
        self.onRetry = onRetry
        self.onOpenSettings = onOpenSettings
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: isMissingKey ? "key.horizontal" : "exclamationmark.triangle")
                    .font(ReedTheme.Fonts.bodyMedium)
                    .foregroundStyle(ReedTheme.removed)
                Text("Could not check Polish")
                    .font(ReedTheme.Fonts.rowTitleMedium)
                    .foregroundStyle(ReedTheme.ink)
            }
            Text(message)
                .font(ReedTheme.Fonts.body)
                .foregroundStyle(ReedTheme.ink)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button(action: onDismiss) {
                    HStack(spacing: 8) {
                        Image(systemName: "trash")
                            .font(ReedTheme.Fonts.captionMedium)
                        Text("Dismiss (Esc)")
                    }
                }
                .buttonStyle(ReedQuietButtonStyle())
                Spacer()
                if isMissingKey {
                    Button("Open Settings", action: onOpenSettings)
                        .buttonStyle(ReedSecondaryButtonStyle())
                } else {
                    Button("Retry", action: onRetry)
                        .buttonStyle(ReedSecondaryButtonStyle())
                }
            }
        }
        .padding(16)
        .frame(width: cardWidth, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: ReedTheme.Radius.panel, style: .continuous)
                .fill(ReedTheme.panel)
        )
    }
}

extension SuggestionCardBuilder {
    public static func bullets(from text: String) -> [String] {
        let normalized =
            text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return [] }
        var lines: [String] = []
        for rawLine in normalized.components(separatedBy: "\n") {
            var line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("- ") || line.hasPrefix("– ") || line.hasPrefix("• ") {
                line = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            }
            guard !line.isEmpty else { continue }
            if line.range(of: #"(?<=[.!?])\s+"#, options: .regularExpression) != nil {
                let parts = line.components(separatedBy: " ").reduce(into: [String]()) { partial, word in
                    if partial.isEmpty {
                        partial.append(word)
                    } else {
                        let previous = partial[partial.count - 1]
                        if previous.hasSuffix(".") || previous.hasSuffix("!") || previous.hasSuffix("?") {
                            partial.append(word)
                        } else {
                            partial[partial.count - 1] = previous + " " + word
                        }
                    }
                }
                lines.append(contentsOf: parts)
            } else {
                lines.append(line)
            }
        }
        return lines.isEmpty ? [normalized] : lines
    }
}
