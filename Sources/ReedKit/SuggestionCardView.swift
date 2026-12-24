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
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .center, spacing: 10) {
                Text(presentation.headerTitle)
                    .font(ReedTheme.Fonts.label(13, weight: .medium))
                    .foregroundStyle(ReedTheme.secondaryInk)
                Spacer(minLength: 8)
                Button(action: onToggleWhy) {
                    HStack(spacing: 4) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 11.5, weight: .medium))
                        Text(presentation.whyButtonTitle)
                            .font(ReedTheme.Fonts.label(13, weight: .semibold))
                    }
                    .foregroundStyle(ReedTheme.ink)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(ReedTheme.ink.opacity(presentation.explanationVisible ? 0.11 : 0.055))
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Why this change")
            }

            diffView

            if presentation.hasMultipleEdits {
                editToggles
            }

            if presentation.explanationVisible {
                Divider().overlay(ReedTheme.border)
                VStack(alignment: .leading, spacing: 5) {
                    Text(presentation.explanationHeading)
                        .font(ReedTheme.Fonts.label(12, weight: .medium))
                        .foregroundStyle(ReedTheme.secondaryInk)
                    ExplanationBullets(text: presentation.explanation)
                }
            }

            HStack(alignment: .center, spacing: 8) {
                Button(action: onDismiss) {
                    HStack(spacing: 5) {
                        Image(systemName: "trash")
                            .font(.system(size: 11.5, weight: .regular))
                        Text("\(presentation.dismissTitle) (\(presentation.dismissHint))")
                            .font(ReedTheme.Fonts.body(12.5))
                    }
                    .foregroundStyle(ReedTheme.secondaryInk)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss suggestion")

                Spacer(minLength: 8)

                Button(action: onApply) {
                    HStack(spacing: 4) {
                        Text(presentation.applyTitle)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(ReedTheme.onInk)
                        Text("(\(presentation.applyHint))")
                            .font(.system(size: 12.5, weight: .regular))
                            .foregroundStyle(ReedTheme.onInk.opacity(0.72))
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(ReedTheme.ink)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .stroke(ReedTheme.ink.opacity(0.18), lineWidth: 1)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!presentation.canApply)
                .opacity(presentation.canApply ? 1 : 0.4)
                .accessibilityLabel("Apply suggestion")
            }
        }
        .padding(EdgeInsets(top: 14, leading: 16, bottom: 13, trailing: 16))
        .frame(width: cardWidth, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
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
        EditChipFlowLayout(spacing: 6) {
            ForEach(presentation.edits) { edit in
                let enabled = presentation.enabledEditIDs.contains(edit.id)
                Button {
                    onToggleEdit(edit.id)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: enabled ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(enabled ? ReedTheme.accent : ReedTheme.tertiaryInk)
                        Text(editChipLabel(edit))
                            .font(.system(size: 12.5, weight: enabled ? .medium : .regular))
                            .foregroundStyle(enabled ? ReedTheme.ink : ReedTheme.secondaryInk)
                            .strikethrough(!enabled, color: ReedTheme.tertiaryInk)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(enabled ? ReedTheme.accentWash : Color.clear)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke(enabled ? ReedTheme.accent.opacity(0.36) : ReedTheme.controlStroke, lineWidth: 1)
                    )
                    .fixedSize(horizontal: true, vertical: false)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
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
    var spacing: CGFloat = 6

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
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(SuggestionCardBuilder.bullets(from: text).enumerated()), id: \.offset) { _, line in
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text("–")
                        .font(ReedTheme.Fonts.body(13.5, weight: .medium))
                        .foregroundStyle(ReedTheme.secondaryInk)
                    Text(line)
                        .font(ReedTheme.Fonts.body(13.5))
                        .foregroundStyle(ReedTheme.ink)
                        .lineSpacing(2.5)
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
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: isMissingKey ? "key.horizontal" : "exclamationmark.triangle")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(ReedTheme.butter)
                Text("Could not check Polish")
                    .font(ReedTheme.Fonts.label(13, weight: .medium))
                    .foregroundStyle(ReedTheme.secondaryInk)
            }
            Text(message)
                .font(ReedTheme.Fonts.body(13.5))
                .foregroundStyle(ReedTheme.ink)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button(action: onDismiss) {
                    HStack(spacing: 5) {
                        Image(systemName: "trash").font(.system(size: 11))
                        Text("Dismiss (Esc)").font(ReedTheme.Fonts.body(12.5))
                    }
                    .foregroundStyle(ReedTheme.secondaryInk)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Spacer()
                if isMissingKey {
                    Button(action: onOpenSettings) {
                        Text("Open Settings")
                            .font(ReedTheme.Fonts.body(12.5, weight: .medium))
                            .foregroundStyle(ReedTheme.ink)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(ReedTheme.controlFill)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .stroke(ReedTheme.controlStroke, lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                } else {
                    Button(action: onRetry) {
                        Text("Retry")
                            .font(ReedTheme.Fonts.body(12.5, weight: .medium))
                            .foregroundStyle(ReedTheme.ink)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(ReedTheme.controlFill)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .stroke(ReedTheme.controlStroke, lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(EdgeInsets(top: 14, leading: 16, bottom: 13, trailing: 16))
        .frame(width: cardWidth, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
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
