import AppKit
import Combine
import ReedCore
import SwiftUI

final class SettingsLocalState: ObservableObject {
    @Published var showDeleteConfirmation = false
}

public struct SettingsView: View {
    @ObservedObject public var model: AppModel
    @StateObject private var localState = SettingsLocalState()

    public init(model: AppModel) {
        self.model = model
    }

    public var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 10) {
                ReedCardSection("OpenRouter API key") {
                    apiKeyPanel
                }
                ReedCardSection("Accessibility") {
                    permissionPanel
                }
                ReedCardSection("Model") {
                    modelPanel
                }
                ReedCardSection("Prompt override") {
                    promptPanel
                }
                ReedCardSection("Open at login") {
                    launchAtLoginPanel
                }
                ReedCardSection("App exclusion list") {
                    exclusionPanel
                }
                ReedCardSection("Privacy & history") {
                    privacyPanel
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(ReedTheme.canvas)
        .onAppear {
            model.refreshAPIKeyStatus()
            model.refreshAccessibilityStatus()
        }
        .onDisappear {
            model.clearAPIKeyDraft()
        }
    }

    private var apiKeyPanel: some View {
        ReedPanel {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    SecureField("Paste a new key", text: $model.apiKeyDraft)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .foregroundStyle(ReedTheme.ink)
                        .padding(.horizontal, 10)
                        .frame(height: 32)
                        .reedInputWell(cornerRadius: 7)
                        .accessibilityLabel("OpenRouter API key")
                        .accessibilityIdentifier("settings.apiKeyField")
                        .onSubmit { model.saveAPIKey() }
                    Button(model.hasAPIKey ? "Replace key" : "Save key") {
                        model.saveAPIKey()
                    }
                    .buttonStyle(ReedPrimaryButtonStyle())
                    .disabled(model.apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("settings.saveKeyButton")
                    if model.hasAPIKey {
                        Button("Remove") {
                            model.removeAPIKey()
                        }
                        .buttonStyle(ReedDestructiveButtonStyle())
                        .accessibilityIdentifier("settings.removeKeyButton")
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    keyStatusBadge
                    if let message = model.keyMessage {
                        Text(message)
                            .font(ReedTheme.Fonts.helper)
                            .foregroundStyle(model.keyMessageIsError ? ReedTheme.removed : ReedTheme.accent)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("settings.keyMessage")
                    }
                    Spacer(minLength: 0)
                }
                Text(
                    "Stored in the macOS Keychain and sent only to openrouter.ai. Never written to history or logs."
                )
                .font(ReedTheme.Fonts.helper)
                .foregroundStyle(ReedTheme.secondaryInk)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
        }
    }

    private var keyStatusBadge: some View {
        HStack(spacing: 5) {
            Image(systemName: model.hasAPIKey ? "key.fill" : "key")
                .font(.system(size: 10, weight: .medium))
            Text(model.hasAPIKey ? "Saved in Keychain" : "No key saved")
                .font(.system(size: 11, weight: .medium))
        }
        .foregroundStyle(model.hasAPIKey ? ReedTheme.accent : ReedTheme.secondaryInk)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(
            Capsule(style: .continuous)
                .fill(model.hasAPIKey ? ReedTheme.accentWash : ReedTheme.panelSoft)
        )
        .overlay(
            Capsule(style: .continuous)
                .stroke(model.hasAPIKey ? Color.clear : ReedTheme.border, lineWidth: 0.5)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.hasAPIKey ? "API key saved in Keychain" : "No API key saved")
        .accessibilityIdentifier("settings.keyStatusBadge")
    }

    private var permissionPanel: some View {
        let permission = model.accessibilityPermission
        return ReedPanel {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: permission.symbolName)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(permission.isTrusted ? ReedTheme.accent : ReedTheme.butter)
                        .frame(width: 20, height: 20)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(permission.title)
                            .font(ReedTheme.Fonts.rowTitleMedium)
                            .foregroundStyle(ReedTheme.ink)
                            .accessibilityIdentifier("settings.accessibilityTitle")
                        Text(permission.detail)
                            .font(ReedTheme.Fonts.helper)
                            .foregroundStyle(ReedTheme.secondaryInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                if !permission.isTrusted {
                    HStack(spacing: 8) {
                        if permission.showsRequestAction {
                            Button("Request access") {
                                model.requestAccessibilityPermission()
                            }
                            .buttonStyle(ReedPrimaryButtonStyle())
                            .accessibilityIdentifier("settings.requestAccessButton")
                        }
                        if permission.showsSystemSettingsAction {
                            Button("System Settings") {
                                model.openAccessibilitySettings()
                            }
                            .buttonStyle(ReedSecondaryButtonStyle())
                            .accessibilityIdentifier("settings.systemSettingsButton")
                        }
                        Button("Re-check") {
                            model.recheckAccessibilityStatus()
                        }
                        .buttonStyle(ReedSecondaryButtonStyle())
                        .accessibilityIdentifier("settings.recheckAccessibilityButton")
                        Spacer(minLength: 0)
                    }
                    if let recoveryHint = permission.recoveryHint {
                        Text(recoveryHint)
                            .font(ReedTheme.Fonts.helper)
                            .foregroundStyle(ReedTheme.secondaryInk)
                            .lineSpacing(1.5)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("settings.recoveryHint")
                    }
                }
                if let feedback = model.accessibilityCheckFeedback {
                    Text(feedback)
                        .font(ReedTheme.Fonts.helper)
                        .foregroundStyle(permission.isTrusted ? ReedTheme.accent : ReedTheme.ink)
                        .lineSpacing(1.5)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("settings.accessibilityFeedback")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, permission.isTrusted ? 12 : 14)
        }
    }

    private var modelPanel: some View {
        ReedPanel {
            VStack(alignment: .leading, spacing: 8) {
                Text("OpenRouter model ID")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(ReedTheme.secondaryInk)
                TextField(
                    "google/gemma-4-26b-a4b-it",
                    text: Binding(
                        get: { model.config.modelID },
                        set: { model.updateModelID($0) }
                    )
                )
                .textFieldStyle(.plain)
                .font(ReedTheme.Fonts.monoInput)
                .foregroundStyle(ReedTheme.ink)
                .padding(.horizontal, 10)
                .frame(height: 32)
                .reedInputWell(cornerRadius: 7)
                .accessibilityLabel("OpenRouter model ID")
                .accessibilityIdentifier("settings.modelIDField")
                if model.config.normalizedModelID.isEmpty {
                    Text("Model ID cannot be empty. Checks fail locally until you enter one.")
                        .font(ReedTheme.Fonts.helper)
                        .foregroundStyle(ReedTheme.removed)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Used for every proofreading request.")
                        .font(ReedTheme.Fonts.helper)
                        .foregroundStyle(ReedTheme.secondaryInk)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
        }
    }

    private var promptPanel: some View {
        ReedPanel {
            VStack(alignment: .leading, spacing: 8) {
                Text(
                    "Use neutral Polish. Replace stray English or Ukrainian words without adding new content."
                )
                .font(ReedTheme.Fonts.helper)
                .foregroundStyle(ReedTheme.secondaryInk)
                .fixedSize(horizontal: false, vertical: true)
                ZStack(alignment: .topLeading) {
                    ReedPlainTextEditor(
                        text: Binding(
                            get: { model.config.promptOverride },
                            set: { model.updatePromptOverride($0) }
                        ),
                        font: .systemFont(ofSize: 13.5),
                        accessibilityLabel: "Prompt override",
                        accessibilityIdentifier: "settings.promptOverrideEditor"
                    )
                    .padding(9)
                    .frame(minHeight: 96, maxHeight: 140)
                    .reedInputWell(cornerRadius: 7)
                    if model.config.promptOverride.isEmpty {
                        Text("Leave empty to use the built-in proofreading prompt.")
                            .font(ReedTheme.Fonts.helper)
                            .foregroundStyle(ReedTheme.tertiaryInk)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .allowsHitTesting(false)
                    }
                }
                HStack(alignment: .center, spacing: 8) {
                    Text(promptStatusLabel)
                        .font(ReedTheme.Fonts.helper)
                        .foregroundStyle(ReedTheme.secondaryInk)
                        .accessibilityIdentifier("settings.promptStatus")
                    Spacer(minLength: 8)
                    Button("Reset to built-in") {
                        model.resetPromptOverride()
                    }
                    .buttonStyle(ReedSecondaryButtonStyle())
                    .disabled(model.config.promptOverride.isEmpty)
                    .opacity(model.config.promptOverride.isEmpty ? 0.45 : 1)
                    .accessibilityIdentifier("settings.resetPromptButton")
                }
                if let message = model.promptOverrideMessage {
                    Text(message)
                        .font(ReedTheme.Fonts.helper)
                        .foregroundStyle(ReedTheme.accent)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("settings.promptFeedback")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
        }
    }

    private var promptStatusLabel: String {
        if model.config.promptOverride.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Using built-in prompt"
        }
        return "Custom prompt saved"
    }

    private var launchAtLoginPanel: some View {
        ReedPanel {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 12) {
                    Text("Start Refine Reed when you sign in.")
                        .font(ReedTheme.Fonts.rowTitle)
                        .foregroundStyle(ReedTheme.ink)
                    Spacer(minLength: 8)
                    Toggle(
                        "",
                        isOn: Binding(
                            get: { model.launchAtLoginEnabled },
                            set: { model.setLaunchAtLogin($0) }
                        )
                    )
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(ReedTheme.accent)
                    .accessibilityLabel("Open Refine Reed at login")
                    .accessibilityIdentifier("settings.launchAtLoginToggle")
                }
                if let message = model.launchAtLoginMessage {
                    Text(message)
                        .font(ReedTheme.Fonts.helper)
                        .foregroundStyle(model.launchAtLoginMessageIsError ? ReedTheme.butter : ReedTheme.accent)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("settings.launchAtLoginMessage")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
    }

    private var exclusionPanel: some View {
        ReedPanel {
            VStack(alignment: .leading, spacing: 8) {
                Text(
                    "One bundle ID or prefix* per line. Empty restores defaults. Sensitive fields are always skipped."
                )
                .font(ReedTheme.Fonts.helper)
                .foregroundStyle(ReedTheme.secondaryInk)
                .fixedSize(horizontal: false, vertical: true)
                ZStack(alignment: .topLeading) {
                    ReedPlainTextEditor(
                        text: Binding(
                            get: { model.excludedBundleIDsText() },
                            set: { model.updateExcludedBundleIDs(text: $0) }
                        ),
                        font: .monospacedSystemFont(ofSize: 13, weight: .regular),
                        accessibilityLabel: "Excluded app bundle identifiers",
                        accessibilityIdentifier: "settings.exclusionEditor"
                    )
                    .padding(9)
                    .frame(minHeight: 100, maxHeight: 170)
                    .reedInputWell(cornerRadius: 7)
                    if model.config.excludedBundleIDs.isEmpty {
                        Text("Empty list uses the default exclusions.")
                            .font(ReedTheme.Fonts.helper)
                            .foregroundStyle(ReedTheme.tertiaryInk)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .allowsHitTesting(false)
                    }
                }
                HStack(alignment: .center) {
                    Text("\(model.config.excludedBundleIDs.count) entries")
                        .font(ReedTheme.Fonts.helper)
                        .foregroundStyle(ReedTheme.secondaryInk)
                        .accessibilityIdentifier("settings.exclusionCount")
                    Spacer()
                    Button("Reset defaults") {
                        model.resetExcludedBundleIDs()
                    }
                    .buttonStyle(ReedSecondaryButtonStyle())
                    .accessibilityIdentifier("settings.resetExclusionsButton")
                }
                if let message = model.exclusionMessage {
                    Text(message)
                        .font(ReedTheme.Fonts.helper)
                        .foregroundStyle(ReedTheme.accent)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("settings.exclusionFeedback")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
        }
    }

    private var privacyPanel: some View {
        ReedPanel {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    privacyRow(
                        symbol: "waveform.path.ecg",
                        text:
                            "Event-driven Accessibility value notifications only. No keystroke logging, no screen capture."
                    )
                    .padding(.vertical, 6)
                    privacyDivider
                    privacyRow(
                        symbol: "eye.slash",
                        text:
                            "Pure English, pure Ukrainian, code, excluded apps, and sensitive fields never leave this Mac."
                    )
                    .padding(.vertical, 6)
                    privacyDivider
                    privacyRow(
                        symbol: "lock",
                        text:
                            "Accepted corrections and coaching reports live in local SQLite. The API key lives in Keychain."
                    )
                    .padding(.vertical, 6)
                    privacyDivider
                    privacyRow(
                        symbol: "text.badge.checkmark",
                        text:
                            "Tab applies the enabled edits; Esc dismisses. Both work only while the floating card is visible."
                    )
                    .padding(.vertical, 6)
                }
                privacyDivider
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Local history")
                            .font(ReedTheme.Fonts.rowTitle)
                            .foregroundStyle(ReedTheme.ink)
                        Text(
                            "Delete accepted corrections and coaching reports from this Mac. Settings and API key stay."
                        )
                        .font(ReedTheme.Fonts.helper)
                        .foregroundStyle(ReedTheme.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Button("Delete history and reports…") {
                        localState.showDeleteConfirmation = true
                    }
                    .buttonStyle(ReedDestructiveButtonStyle())
                    .accessibilityIdentifier("settings.deleteHistoryButton")
                }
                .padding(.vertical, 10)
                if let message = model.historyMessage {
                    Text(message)
                        .font(ReedTheme.Fonts.helper)
                        .foregroundStyle(ReedTheme.secondaryInk)
                        .padding(.bottom, 4)
                        .accessibilityIdentifier("settings.historyMessage")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .confirmationDialog(
            "Delete all local history?",
            isPresented: $localState.showDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button("Delete history and reports", role: .destructive) {
                model.clearHistory()
            }
            .accessibilityIdentifier("settings.confirmDeleteHistoryButton")
            Button("Cancel", role: .cancel) {}
                .accessibilityIdentifier("settings.cancelDeleteHistoryButton")
        } message: {
            Text(
                "Accepted corrections and coaching reports will be removed from this Mac. Settings and API key stay."
            )
        }
    }

    private var privacyDivider: some View {
        Rectangle()
            .fill(ReedTheme.hairline)
            .frame(height: 1)
    }

    private func privacyRow(symbol: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(ReedTheme.accent)
                .frame(width: 16)
                .padding(.top, 1)
            Text(text)
                .font(ReedTheme.Fonts.helper)
                .foregroundStyle(ReedTheme.ink)
                .lineSpacing(1.5)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct ReedPlainTextEditor: NSViewRepresentable {
    @Binding var text: String
    let font: NSFont
    let accessibilityLabel: String
    let accessibilityIdentifier: String?

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay

        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        textView.delegate = context.coordinator
        textView.drawsBackground = false
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isEditable = true
        textView.isSelectable = true
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.textContainerInset = NSSize(width: 0, height: 0)
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(
            width: 0,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.font = font
        textView.textColor = ReedTheme.inkNS
        textView.string = text
        textView.setAccessibilityLabel(accessibilityLabel)
        textView.setAccessibilityIdentifier(accessibilityIdentifier)
        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? NSTextView else { return }
        if textView.string != text {
            textView.string = text
        }
        textView.font = font
        textView.textColor = ReedTheme.inkNS
        textView.setAccessibilityLabel(accessibilityLabel)
        textView.setAccessibilityIdentifier(accessibilityIdentifier)
        let width = max(1, scrollView.contentSize.width)
        if abs(textView.frame.width - width) > 0.5 {
            textView.setFrameSize(NSSize(width: width, height: max(100, textView.frame.height)))
        }
        if abs((textView.textContainer?.containerSize.width ?? 0) - width) > 0.5 {
            textView.textContainer?.containerSize = NSSize(
                width: width,
                height: CGFloat.greatestFiniteMagnitude
            )
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ReedPlainTextEditor

        init(_ parent: ReedPlainTextEditor) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            if parent.text != textView.string {
                parent.text = textView.string
            }
        }
    }
}
