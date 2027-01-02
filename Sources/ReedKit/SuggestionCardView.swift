import ReedCore
import SwiftUI

public struct SuggestionCardView: View {
    public let presentation: SuggestionCardPresentation
    public let cardWidth: CGFloat
    public let maxDiffHeight: CGFloat?
    public let maxChipsHeight: CGFloat?
    public let maxExplanationHeight: CGFloat?
    public let onApply: () -> Void
    public let onDismiss: () -> Void
    public let onToggleWhy: () -> Void
    public let onToggleEdit: (Int) -> Void

    public init(
        presentation: SuggestionCardPresentation,
        cardWidth: CGFloat = 420,
        maxDiffHeight: CGFloat? = nil,
        maxChipsHeight: CGFloat? = nil,
        maxExplanationHeight: CGFloat? = nil,
        onApply: @escaping () -> Void,
        onDismiss: @escaping () -> Void,
        onToggleWhy: @escaping () -> Void,
        onToggleEdit: @escaping (Int) -> Void
    ) {
        self.presentation = presentation
        self.cardWidth = cardWidth
        self.maxDiffHeight = maxDiffHeight
        self.maxChipsHeight = maxChipsHeight
        self.maxExplanationHeight = maxExplanationHeight
        self.onApply = onApply
        self.onDismiss = onDismiss
        self.onToggleWhy = onToggleWhy
        self.onToggleEdit = onToggleEdit
    }

    private var headerText: String {
        guard presentation.edits.count > 1 else { return presentation.headerTitle }
        return "\(presentation.headerTitle) · \(presentation.edits.count) edits"
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: ReedTheme.Spacing.rowGap) {
            HStack(alignment: .center, spacing: ReedTheme.Spacing.sm) {
                Text(headerText)
                    .font(ReedTheme.Fonts.captionMedium)
                    .foregroundStyle(ReedTheme.secondaryInk)
                Spacer(minLength: ReedTheme.Spacing.sm)
                Button(action: onToggleWhy) {
                    HStack(spacing: ReedTheme.Spacing.sm) {
                        Image(systemName: "sparkles")
                            .font(ReedTheme.Fonts.bodyMedium)
                        Text(presentation.whyButtonTitle)
                    }
                }
                .buttonStyle(ReedToggleChipButtonStyle(isOn: presentation.explanationVisible))
                .accessibilityLabel("Why this change")
                .accessibilityIdentifier("card.whyButton")
            }

            diffView

            if presentation.hasMultipleEdits {
                editToggles
            }

            if !presentation.canApply {
                Text("Select an edit to apply")
                    .font(ReedTheme.Fonts.caption)
                    .foregroundStyle(ReedTheme.secondaryInk)
                    .accessibilityIdentifier("card.selectEditHint")
            }

            if presentation.explanationVisible {
                ReedDivider(inset: .full)
                VStack(alignment: .leading, spacing: ReedTheme.Spacing.sm) {
                    Text(presentation.explanationHeading)
                        .font(ReedTheme.Fonts.captionMedium)
                        .foregroundStyle(ReedTheme.secondaryInk)
                    explanationContent
                }
            }

            HStack(alignment: .center, spacing: ReedTheme.Spacing.sm) {
                Button(action: onDismiss) {
                    HStack(spacing: ReedTheme.Spacing.sm) {
                        Image(systemName: "trash")
                            .font(ReedTheme.Fonts.bodyMedium)
                        Text(presentation.dismissTitle)
                        ReedKeycap(label: presentation.dismissHint)
                    }
                }
                .buttonStyle(ReedQuietButtonStyle())
                .accessibilityLabel("Dismiss suggestion")
                .accessibilityIdentifier("card.dismissButton")

                Spacer(minLength: ReedTheme.Spacing.sm)

                Button(action: onApply) {
                    HStack(spacing: ReedTheme.Spacing.sm) {
                        Text(presentation.applyTitle)
                        ReedKeycap(
                            label: presentation.applyHint,
                            style: presentation.canApply ? .onPrimary : .disabled
                        )
                    }
                }
                .buttonStyle(ReedPrimaryButtonStyle())
                .disabled(!presentation.canApply)
                .accessibilityLabel("Apply suggestion")
                .accessibilityIdentifier("card.applyButton")
            }
        }
        .padding(ReedTheme.Spacing.lg)
        .frame(width: cardWidth, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: ReedTheme.Radius.panel, style: .continuous)
                .fill(ReedTheme.panel)
        )
        .accessibilityIdentifier("card.suggestion")
    }

    private var effectiveDiffCap: CGFloat {
        maxDiffHeight ?? SuggestionCardLayout.maxDiffHeight
    }

    private var diffExceedsCap: Bool {
        let contentWidth = max(1, cardWidth - 2 * ReedTheme.Spacing.lg)
        return WavyContainerView.fittingHeight(
            for: presentation.attributedDiff,
            width: contentWidth
        ) > effectiveDiffCap
    }

    @ViewBuilder private var diffView: some View {
        if diffExceedsCap {
            ScrollView(.vertical, showsIndicators: true) {
                WavyDiffView(attributedText: presentation.attributedDiff)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: effectiveDiffCap)
        } else {
            WavyDiffView(attributedText: presentation.attributedDiff)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var explanationExceedsCap: Bool {
        guard let maxExplanationHeight else { return false }
        let contentWidth = max(1, cardWidth - 2 * ReedTheme.Spacing.lg)
        return SuggestionCardLayout.explanationHeight(
            for: presentation.explanation,
            availableWidth: contentWidth
        ) > maxExplanationHeight
    }

    @ViewBuilder private var explanationContent: some View {
        if let maxExplanationHeight, explanationExceedsCap {
            ScrollView(.vertical, showsIndicators: true) {
                ExplanationBullets(text: presentation.explanation)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: maxExplanationHeight)
        } else {
            ExplanationBullets(text: presentation.explanation)
        }
    }

    private var effectiveChipsCap: CGFloat {
        maxChipsHeight ?? SuggestionCardLayout.maxChipsHeight
    }

    private var chipsOverflowCap: Bool {
        let contentWidth = max(1, cardWidth - 2 * ReedTheme.Spacing.lg)
        return SuggestionCardLayout.chipFlowHeight(
            labels: presentation.edits.map { editChipLabel($0) },
            availableWidth: contentWidth
        ) > effectiveChipsCap
    }

    @ViewBuilder private var editToggles: some View {
        if chipsOverflowCap {
            ScrollView(.vertical, showsIndicators: true) {
                editChipFlow
            }
            .frame(maxHeight: effectiveChipsCap)
        } else {
            editChipFlow
        }
    }

    private var editChipFlow: some View {
        EditChipFlowLayout(spacing: ReedTheme.Spacing.sm) {
            ForEach(presentation.edits) { edit in
                let enabled = presentation.enabledEditIDs.contains(edit.id)
                Button {
                    onToggleEdit(edit.id)
                } label: {
                    HStack(spacing: ReedTheme.Spacing.sm) {
                        Image(systemName: enabled ? "checkmark.circle.fill" : "circle")
                            .font(ReedTheme.Fonts.bodyMedium)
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

public struct SuggestionPendingCardView: View {
    public let cardWidth: CGFloat

    public init(cardWidth: CGFloat = SuggestionCardLayout.compactWidth) {
        self.cardWidth = cardWidth
    }

    public var body: some View {
        HStack(spacing: ReedTheme.Spacing.sm) {
            ProgressView()
                .controlSize(.small)
                .tint(ReedTheme.accent)
            Text("Checking…")
                .font(ReedTheme.Fonts.bodyMedium)
                .foregroundStyle(ReedTheme.ink)
                .accessibilityIdentifier("card.checkingStatus")
            Spacer(minLength: ReedTheme.Spacing.sm)
            ReedKeycap(label: "Esc")
        }
        .padding(.vertical, ReedTheme.Spacing.md)
        .padding(.horizontal, ReedTheme.Spacing.lg)
        .frame(width: cardWidth, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: ReedTheme.Radius.panel, style: .continuous)
                .fill(ReedTheme.panel)
        )
        .accessibilityIdentifier("card.pending")
    }
}

public struct SuggestionCleanCardView: View {
    public let cardWidth: CGFloat

    public init(cardWidth: CGFloat = SuggestionCardLayout.compactWidth) {
        self.cardWidth = cardWidth
    }

    public var body: some View {
        HStack(spacing: ReedTheme.Spacing.sm) {
            Image(systemName: "checkmark.circle.fill")
                .font(ReedTheme.Fonts.bodyMedium)
                .foregroundStyle(ReedTheme.accent)
            Text("Looks good")
                .font(ReedTheme.Fonts.bodyMedium)
                .foregroundStyle(ReedTheme.ink)
                .accessibilityIdentifier("card.cleanStatus")
            Spacer(minLength: ReedTheme.Spacing.sm)
            ReedKeycap(label: "Esc")
        }
        .padding(.vertical, ReedTheme.Spacing.md)
        .padding(.horizontal, ReedTheme.Spacing.lg)
        .frame(width: cardWidth, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: ReedTheme.Radius.panel, style: .continuous)
                .fill(ReedTheme.panel)
        )
        .accessibilityIdentifier("card.clean")
    }
}

public struct SuggestionNoticeCardView: View {
    public let message: String
    public let cardWidth: CGFloat

    public init(message: String, cardWidth: CGFloat = SuggestionCardLayout.compactWidth) {
        self.message = message
        self.cardWidth = cardWidth
    }

    public var body: some View {
        HStack(spacing: ReedTheme.Spacing.sm) {
            Image(systemName: "info.circle")
                .font(ReedTheme.Fonts.bodyMedium)
                .foregroundStyle(ReedTheme.secondaryInk)
            Text(message)
                .font(ReedTheme.Fonts.bodyMedium)
                .foregroundStyle(ReedTheme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.9)
                .accessibilityIdentifier("card.noticeStatus")
            Spacer(minLength: ReedTheme.Spacing.sm)
            ReedKeycap(label: "Esc")
        }
        .padding(.vertical, ReedTheme.Spacing.md)
        .padding(.horizontal, ReedTheme.Spacing.lg)
        .frame(width: cardWidth, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: ReedTheme.Radius.panel, style: .continuous)
                .fill(ReedTheme.panel)
        )
        .accessibilityIdentifier("card.notice")
    }
}

private struct EditChipFlowLayout: Layout {
    var spacing: CGFloat = ReedTheme.Spacing.sm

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
        VStack(alignment: .leading, spacing: ReedTheme.Spacing.sm) {
            ForEach(Array(SuggestionCardBuilder.bullets(from: text).enumerated()), id: \.offset) { _, line in
                HStack(alignment: .top, spacing: ReedTheme.Spacing.sm) {
                    ReedListMarker()
                    Text(line)
                        .font(ReedTheme.Fonts.body)
                        .foregroundStyle(ReedTheme.ink)
                        .lineSpacing(ReedTheme.Spacing.line)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

public struct SuggestionErrorCardView: View {
    public static let checkTitle = "Could not check text"
    public static let replaceTitle = "Could not replace text"

    public static func title(for error: WatcherError) -> String {
        if case .applyFailed = error {
            return replaceTitle
        }
        return checkTitle
    }

    public let title: String
    public let message: String
    public let isMissingKey: Bool
    public let cardWidth: CGFloat
    public let onDismiss: () -> Void
    public let onRetry: () -> Void
    public let onOpenSettings: () -> Void

    public init(
        title: String = SuggestionErrorCardView.checkTitle,
        message: String,
        isMissingKey: Bool,
        cardWidth: CGFloat = 420,
        onDismiss: @escaping () -> Void,
        onRetry: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void
    ) {
        self.title = title
        self.message = message
        self.isMissingKey = isMissingKey
        self.cardWidth = cardWidth
        self.onDismiss = onDismiss
        self.onRetry = onRetry
        self.onOpenSettings = onOpenSettings
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: ReedTheme.Spacing.rowGap) {
            HStack(spacing: ReedTheme.Spacing.sm) {
                Image(systemName: isMissingKey ? "key.horizontal" : "exclamationmark.triangle.fill")
                    .font(ReedTheme.Fonts.bodyMedium)
                    .foregroundStyle(ReedTheme.removed)
                Text(title)
                    .font(ReedTheme.Fonts.rowTitleMedium)
                    .foregroundStyle(ReedTheme.ink)
            }
            Text(message)
                .font(ReedTheme.Fonts.body)
                .foregroundStyle(ReedTheme.ink)
                .lineSpacing(ReedTheme.Spacing.line)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: ReedTheme.Spacing.sm) {
                Button(action: onDismiss) {
                    HStack(spacing: ReedTheme.Spacing.sm) {
                        Image(systemName: "trash")
                            .font(ReedTheme.Fonts.bodyMedium)
                        Text("Dismiss")
                        ReedKeycap(label: "Esc")
                    }
                }
                .buttonStyle(ReedQuietButtonStyle())
                .accessibilityLabel("Dismiss suggestion")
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
        .padding(ReedTheme.Spacing.lg)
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
