import AppKit
import Combine
import ReedCore
import SwiftUI

final class SettingsLocalState: ObservableObject {
    @Published var showDeleteConfirmation = false
}

private enum SettingsField: Hashable {
    case apiKey
    case modelID
}

public struct SettingsView: View {
    @ObservedObject public var model: AppModel
    @StateObject private var localState = SettingsLocalState()
    @FocusState private var focusedField: SettingsField?
    @State private var promptEditorFocused = false
    @State private var exclusionEditorFocused = false

    public init(model: AppModel) {
        self.model = model
    }

    public var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                ReedSection("OpenRouter API key") {
                    apiKeyPanel
                }
                ReedSection("Accessibility") {
                    permissionPanel
                }
                ReedSection("Model") {
                    modelPanel
                }
                ReedSection("Prompt override") {
                    promptPanel
                }
                ReedSection("Open at login") {
                    launchAtLoginPanel
                }
                ReedSection("App exclusion list") {
                    exclusionPanel
                }
                ReedSection("Privacy") {
                    privacyPanel
                }
                ReedSection("Local history") {
                    localHistoryPanel
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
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
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("API key")
                        .font(ReedTheme.Fonts.captionMedium)
                        .foregroundStyle(ReedTheme.secondaryInk)
                    HStack(spacing: 8) {
                        ZStack(alignment: .leading) {
                            if model.apiKeyDraft.isEmpty {
                                Text("Paste a new key")
                                    .font(ReedTheme.Fonts.controlRegular)
                                    .foregroundStyle(ReedTheme.secondaryInk)
                                    .lineLimit(1)
                                    .allowsHitTesting(false)
                                    .accessibilityHidden(true)
                            }
                            SecureField("", text: $model.apiKeyDraft)
                                .textFieldStyle(.plain)
                                .focused($focusedField, equals: .apiKey)
                                .font(ReedTheme.Fonts.controlRegular)
                                .foregroundStyle(ReedTheme.ink)
                                .accessibilityLabel("OpenRouter API key")
                                .accessibilityIdentifier("settings.apiKeyField")
                                .onSubmit { model.saveAPIKey() }
                        }
                        .padding(.horizontal, 12)
                        .frame(height: 32)
                        .reedInputWell(isFocused: focusedField == .apiKey)
                        Button(model.hasAPIKey ? "Replace key" : "Save key") {
                            model.saveAPIKey()
                        }
                        .buttonStyle(ReedPrimaryButtonStyle())
                        .disabled(model.apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("settings.saveKeyButton")
                        if model.hasAPIKey {
                            Button("Remove key") {
                                model.removeAPIKey()
                            }
                            .buttonStyle(ReedDestructiveButtonStyle())
                            .accessibilityIdentifier("settings.removeKeyButton")
                        }
                    }
                }
                HStack(alignment: .center, spacing: 8) {
                    keyStatusBadge
                    if let message = model.keyMessage {
                        Text(message)
                            .font(ReedTheme.Fonts.caption)
                            .foregroundStyle(model.keyMessageIsError ? ReedTheme.removed : ReedTheme.accent)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("settings.keyMessage")
                    }
                    Spacer(minLength: 0)
                }
                Text(
                    "Stored in the macOS Keychain and sent only to openrouter.ai. Never written to history or logs."
                )
                .font(ReedTheme.Fonts.caption)
                .foregroundStyle(ReedTheme.secondaryInk)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
        }
    }

    private var keyStatusBadge: some View {
        ReedBadge(
            fill: model.hasAPIKey ? ReedTheme.accentWash : ReedTheme.panelSoft,
            stroke: model.hasAPIKey ? ReedTheme.accent.opacity(0.35) : ReedTheme.border,
            foreground: model.hasAPIKey ? ReedTheme.accent : ReedTheme.secondaryInk
        ) {
            HStack(spacing: 4) {
                Image(systemName: model.hasAPIKey ? "key.fill" : "key")
                    .font(ReedTheme.Fonts.captionMedium)
                Text(model.hasAPIKey ? "Saved in Keychain" : "No key saved")
                    .font(ReedTheme.Fonts.captionMedium)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.hasAPIKey ? "API key saved in Keychain" : "No API key saved")
        .accessibilityIdentifier("settings.keyStatusBadge")
    }

    private var permissionPanel: some View {
        let permission = model.accessibilityPermission
        return ReedPanel {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: permission.symbolName)
                        .font(ReedTheme.Fonts.iconTile)
                        .foregroundStyle(permission.isTrusted ? ReedTheme.accent : ReedTheme.butter)
                        .frame(width: 16, height: 16)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(permission.title)
                            .font(ReedTheme.Fonts.rowTitleMedium)
                            .foregroundStyle(ReedTheme.ink)
                            .accessibilityIdentifier("settings.accessibilityTitle")
                        Text(permission.detail)
                            .font(ReedTheme.Fonts.caption)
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
                            .font(ReedTheme.Fonts.caption)
                            .foregroundStyle(ReedTheme.secondaryInk)
                            .lineSpacing(4)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("settings.recoveryHint")
                    }
                }
                if let feedback = model.accessibilityCheckFeedback {
                    Text(feedback)
                        .font(ReedTheme.Fonts.caption)
                        .foregroundStyle(permission.isTrusted ? ReedTheme.accent : ReedTheme.butter)
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("settings.accessibilityFeedback")
                }
            }
            .padding(16)
        }
    }

    private var modelPanel: some View {
        ReedPanel {
            VStack(alignment: .leading, spacing: 4) {
                Text("OpenRouter model ID")
                    .font(ReedTheme.Fonts.captionMedium)
                    .foregroundStyle(ReedTheme.secondaryInk)
                ZStack(alignment: .leading) {
                    if model.config.modelID.isEmpty {
                        Text("google/gemma-4-26b-a4b-it")
                            .font(ReedTheme.Fonts.controlMono)
                            .foregroundStyle(ReedTheme.secondaryInk)
                            .lineLimit(1)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                    TextField(
                        "",
                        text: Binding(
                            get: { model.config.modelID },
                            set: { model.updateModelID($0) }
                        )
                    )
                    .textFieldStyle(.plain)
                    .focused($focusedField, equals: .modelID)
                    .font(ReedTheme.Fonts.controlMono)
                    .foregroundStyle(ReedTheme.ink)
                    .accessibilityLabel("OpenRouter model ID")
                    .accessibilityIdentifier("settings.modelIDField")
                }
                .padding(.horizontal, 12)
                .frame(height: 32)
                .reedInputWell(isFocused: focusedField == .modelID)
                if model.config.normalizedModelID.isEmpty {
                    Text("Model ID cannot be empty. Checks fail locally until you enter one.")
                        .font(ReedTheme.Fonts.caption)
                        .foregroundStyle(ReedTheme.removed)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Used for every proofreading request.")
                        .font(ReedTheme.Fonts.caption)
                        .foregroundStyle(ReedTheme.secondaryInk)
                }
            }
            .padding(16)
        }
    }

    private var promptPanel: some View {
        ReedPanel {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Override text")
                        .font(ReedTheme.Fonts.captionMedium)
                        .foregroundStyle(ReedTheme.secondaryInk)
                    ZStack(alignment: .topLeading) {
                        ReedPlainTextEditor(
                            text: Binding(
                                get: { model.config.promptOverride },
                                set: { model.updatePromptOverride($0) }
                            ),
                            font: ReedTheme.NSFonts.control,
                            accessibilityLabel: "Prompt override",
                            accessibilityIdentifier: "settings.promptOverrideEditor",
                            isFocused: $promptEditorFocused
                        )
                        .padding(12)
                        .frame(minHeight: 96, idealHeight: 120, maxHeight: 160, alignment: .topLeading)
                        .reedInputWell(isFocused: promptEditorFocused)
                        if model.config.promptOverride.isEmpty {
                            Text("Leave empty to use the built-in proofreading prompt.")
                                .font(ReedTheme.Fonts.controlRegular)
                                .foregroundStyle(ReedTheme.secondaryInk)
                                .padding(12)
                                .allowsHitTesting(false)
                        }
                    }
                    Text(
                        "Use neutral Polish. Replace stray English or Ukrainian words without adding new content."
                    )
                    .font(ReedTheme.Fonts.caption)
                    .foregroundStyle(ReedTheme.secondaryInk)
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
                }
                HStack(alignment: .center, spacing: 8) {
                    Text(promptStatusLabel)
                        .font(ReedTheme.Fonts.caption)
                        .foregroundStyle(ReedTheme.secondaryInk)
                        .accessibilityIdentifier("settings.promptStatus")
                    Spacer(minLength: 8)
                    Button("Reset to built-in") {
                        model.resetPromptOverride()
                    }
                    .buttonStyle(ReedSecondaryButtonStyle())
                    .disabled(model.config.promptOverride.isEmpty)
                    .accessibilityIdentifier("settings.resetPromptButton")
                }
                if let message = model.promptOverrideMessage {
                    Text(message)
                        .font(ReedTheme.Fonts.caption)
                        .foregroundStyle(ReedTheme.accent)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("settings.promptFeedback")
                }
            }
            .padding(16)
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
                        .font(ReedTheme.Fonts.control)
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
                        .font(ReedTheme.Fonts.caption)
                        .foregroundStyle(
                            model.launchAtLoginMessageIsError ? ReedTheme.removed : ReedTheme.accent
                        )
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("settings.launchAtLoginMessage")
                }
            }
            .padding(16)
        }
    }

    private var exclusionPanel: some View {
        ReedPanel {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Excluded bundle IDs")
                        .font(ReedTheme.Fonts.captionMedium)
                        .foregroundStyle(ReedTheme.secondaryInk)
                    ZStack(alignment: .topLeading) {
                        ReedPlainTextEditor(
                            text: Binding(
                                get: { model.excludedBundleIDsText() },
                                set: { model.updateExcludedBundleIDs(text: $0) }
                            ),
                            font: ReedTheme.NSFonts.controlMono,
                            accessibilityLabel: "Excluded app bundle identifiers",
                            accessibilityIdentifier: "settings.exclusionEditor",
                            isFocused: $exclusionEditorFocused
                        )
                        .padding(12)
                        .frame(minHeight: 96, idealHeight: 120, maxHeight: 160, alignment: .topLeading)
                        .reedInputWell(isFocused: exclusionEditorFocused)
                        if model.config.excludedBundleIDs.isEmpty {
                            Text("Empty list uses the default exclusions.")
                                .font(ReedTheme.Fonts.controlMono)
                                .foregroundStyle(ReedTheme.secondaryInk)
                                .padding(12)
                                .allowsHitTesting(false)
                        }
                    }
                    Text(
                        "One bundle ID or prefix* per line. Empty restores defaults. Sensitive fields are always skipped."
                    )
                    .font(ReedTheme.Fonts.caption)
                    .foregroundStyle(ReedTheme.secondaryInk)
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
                }
                HStack(alignment: .center, spacing: 8) {
                    Text("\(model.config.excludedBundleIDs.count) entries")
                        .font(ReedTheme.Fonts.captionDigit)
                        .foregroundStyle(ReedTheme.secondaryInk)
                        .accessibilityIdentifier("settings.exclusionCount")
                    Spacer(minLength: 8)
                    Button("Reset defaults") {
                        model.resetExcludedBundleIDs()
                    }
                    .buttonStyle(ReedSecondaryButtonStyle())
                    .accessibilityIdentifier("settings.resetExclusionsButton")
                }
                if let message = model.exclusionMessage {
                    Text(message)
                        .font(ReedTheme.Fonts.caption)
                        .foregroundStyle(ReedTheme.accent)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("settings.exclusionFeedback")
                }
            }
            .padding(16)
        }
    }

    private var privacyPanel: some View {
        ReedPanel {
            VStack(alignment: .leading, spacing: 0) {
                ReedLockFooter(
                    text:
                        "Event-driven Accessibility value notifications only. No keystroke logging, no screen capture.",
                    symbol: "waveform.path.ecg"
                )
                privacyDivider
                ReedLockFooter(
                    text:
                        "Pure English, pure Ukrainian, code, excluded apps, and sensitive fields never leave this Mac.",
                    symbol: "eye.slash"
                )
                privacyDivider
                ReedLockFooter(
                    text:
                        "Accepted corrections and coaching reports live in local SQLite. The API key lives in Keychain.",
                    symbol: "lock"
                )
                privacyDivider
                ReedLockFooter(
                    text:
                        "Tab applies the enabled edits; Esc dismisses. Both work only while the floating card is visible.",
                    symbol: "text.badge.checkmark"
                )
            }
        }
    }

    private var localHistoryPanel: some View {
        ReedPanel {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Delete accepted corrections and coaching reports from this Mac.")
                            .font(ReedTheme.Fonts.rowTitleMedium)
                            .foregroundStyle(ReedTheme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("Settings and API key stay.")
                            .font(ReedTheme.Fonts.caption)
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
                if let message = model.historyMessage {
                    Text(message)
                        .font(ReedTheme.Fonts.caption)
                        .foregroundStyle(ReedTheme.secondaryInk)
                        .accessibilityIdentifier("settings.historyMessage")
                }
            }
            .padding(16)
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
            .fill(ReedTheme.border)
            .frame(height: ReedTheme.Stroke.ui)
            .padding(.horizontal, 16)
    }
}

private struct ReedPlainTextEditor: NSViewRepresentable {
    @Binding var text: String
    let font: NSFont
    let accessibilityLabel: String
    let accessibilityIdentifier: String?
    @Binding var isFocused: Bool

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
        scrollView.automaticallyAdjustsContentInsets = false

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
        if abs(textView.frame.width - width) > 1 {
            textView.setFrameSize(NSSize(width: width, height: max(100, textView.frame.height)))
        }
        if abs((textView.textContainer?.containerSize.width ?? 0) - width) > 1 {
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

        func textDidBeginEditing(_ notification: Notification) {
            if !parent.isFocused {
                parent.isFocused = true
            }
        }

        func textDidEndEditing(_ notification: Notification) {
            if parent.isFocused {
                parent.isFocused = false
            }
        }
    }
}
