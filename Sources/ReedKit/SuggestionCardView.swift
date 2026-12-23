import ReedCore
import SwiftUI

public struct SuggestionCardView: View {
    public let presentation: SuggestionCardPresentation
    public let onApply: () -> Void
    public let onDismiss: () -> Void
    public let onToggleWhy: () -> Void
    public let onToggleEdit: (Int) -> Void

    public init(
        presentation: SuggestionCardPresentation,
        onApply: @escaping () -> Void,
        onDismiss: @escaping () -> Void,
        onToggleWhy: @escaping () -> Void,
        onToggleEdit: @escaping (Int) -> Void
    ) {
        self.presentation = presentation
        self.onApply = onApply
        self.onDismiss = onDismiss
        self.onToggleWhy = onToggleWhy
        self.onToggleEdit = onToggleEdit
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .center, spacing: 10) {
                Text(presentation.headerTitle)
                    .font(ReedTheme.Fonts.label(12.5, weight: .medium))
                    .foregroundStyle(ReedTheme.secondaryInk)
                Spacer(minLength: 8)
                Button(action: onToggleWhy) {
                    HStack(spacing: 4) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 11, weight: .medium))
                        Text(presentation.whyButtonTitle)
                            .font(ReedTheme.Fonts.label(12.5, weight: .semibold))
                    }
                    .foregroundStyle(ReedTheme.ink)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(ReedTheme.ink.opacity(presentation.explanationVisible ? 0.11 : 0.055))
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Why this change")
            }

            WavyDiffView(attributedText: presentation.attributedDiff)
                .frame(maxWidth: .infinity, alignment: .leading)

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
                            .font(.system(size: 11, weight: .regular))
                        Text("\(presentation.dismissTitle) (\(presentation.dismissHint))")
                            .font(ReedTheme.Fonts.body(12.5))
                    }
                    .foregroundStyle(ReedTheme.secondaryInk)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss suggestion")

                Spacer(minLength: 8)

                Button(action: onApply) {
                    HStack(spacing: 4) {
                        Text(presentation.applyTitle)
                            .font(ReedTheme.Fonts.body(12.5, weight: .medium))
                            .foregroundStyle(ReedTheme.ink)
                        Text("(\(presentation.applyHint))")
                            .font(ReedTheme.Fonts.body(12.5))
                            .foregroundStyle(ReedTheme.secondaryInk)
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.white.opacity(0.82))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .stroke(Color.black.opacity(0.12), lineWidth: 0.8)
                    )
                    .shadow(color: Color.black.opacity(0.08), radius: 1.5, x: 0, y: 1)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!presentation.canApply)
                .opacity(presentation.canApply ? 1 : 0.4)
                .accessibilityLabel("Apply suggestion")
            }
        }
        .padding(EdgeInsets(top: 13, leading: 15, bottom: 12, trailing: 15))
        .frame(width: 420, alignment: .leading)
    }

    private var editToggles: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(presentation.edits) { edit in
                    let enabled = presentation.enabledEditIDs.contains(edit.id)
                    Button {
                        onToggleEdit(edit.id)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: enabled ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(enabled ? ReedTheme.accent : ReedTheme.tertiaryInk)
                            Text(editChipLabel(edit))
                                .font(ReedTheme.Fonts.body(11.5, weight: enabled ? .medium : .regular))
                                .foregroundStyle(enabled ? ReedTheme.ink : ReedTheme.secondaryInk)
                                .strikethrough(!enabled, color: ReedTheme.tertiaryInk)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(enabled ? ReedTheme.accentWash : Color.clear)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .stroke(enabled ? ReedTheme.accent.opacity(0.28) : ReedTheme.border, lineWidth: 0.8)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Toggle edit \(edit.originalText) to \(edit.replacement)")
                }
            }
        }
        .frame(height: 24)
    }

    private func editChipLabel(_ edit: SelectiveEdit) -> String {
        let before = edit.originalText.trimmingCharacters(in: .whitespacesAndNewlines)
        let after = edit.replacement.trimmingCharacters(in: .whitespacesAndNewlines)
        let left = before.isEmpty ? "∅" : before
        let right = after.isEmpty ? "∅" : after
        return "\(left) → \(right)"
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
    public let onDismiss: () -> Void
    public let onRetry: () -> Void
    public let onOpenSettings: () -> Void

    public init(
        message: String,
        isMissingKey: Bool,
        onDismiss: @escaping () -> Void,
        onRetry: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void
    ) {
        self.message = message
        self.isMissingKey = isMissingKey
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
                    .font(ReedTheme.Fonts.label(12.5, weight: .medium))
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
                                    .fill(Color.white.opacity(0.82))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .stroke(Color.black.opacity(0.12), lineWidth: 0.8)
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
                                    .fill(Color.white.opacity(0.82))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .stroke(Color.black.opacity(0.12), lineWidth: 0.8)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(EdgeInsets(top: 14, leading: 15, bottom: 12, trailing: 15))
        .frame(width: 420, alignment: .leading)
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
