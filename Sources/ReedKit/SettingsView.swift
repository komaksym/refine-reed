import AppKit
import Combine
import ReedCore
import SwiftUI

final class SettingsLocalState: ObservableObject {
    @Published var showDeleteConfirmation = false
    @Published var showRemoveKeyConfirmation = false
    @Published var showTroubleshooting = false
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
    @State private var englishPromptEditorFocused = false
    @State private var exclusionEditorFocused = false

    public init(model: AppModel) {
        self.model = model
    }

    public var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: ReedTheme.Spacing.sectionGap) {
                ReedSection("OpenRouter API key") {
                    apiKeyPanel
                }
                ReedSection("Accessibility") {
                    permissionPanel
                }
                ReedSection("Language mode") {
                    languageModePanel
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
            .padding(.horizontal, ReedTheme.Spacing.pageHorizontal)
            .padding(.top, ReedTheme.Spacing.pageTop)
            .padding(.bottom, ReedTheme.Spacing.pageBottom)
            .frame(maxWidth: ReedTheme.Size.contentMaxWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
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
        ReedPanel(padding: .standard) {
            VStack(alignment: .leading, spacing: ReedTheme.Spacing.rowGap) {
                VStack(alignment: .leading, spacing: ReedTheme.Spacing.sm) {
                    Text("API key")
                        .font(ReedTheme.Fonts.captionMedium)
                        .foregroundStyle(ReedTheme.secondaryInk)
                    HStack(spacing: ReedTheme.Spacing.sm) {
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
                        .padding(.horizontal, ReedTheme.Spacing.md)
                        .frame(height: ReedTheme.Size.controlHeight)
                        .reedInputWell(isFocused: focusedField == .apiKey)
                        Button(model.hasAPIKey ? "Replace key" : "Save key") {
                            model.saveAPIKey()
                        }
                        .buttonStyle(ReedPrimaryButtonStyle())
                        .disabled(model.apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("settings.saveKeyButton")
                    }
                }
                HStack(alignment: .center, spacing: ReedTheme.Spacing.sm) {
                    keyStatusBadge
                    if let message = model.keyMessage {
                        Text(message)
                            .font(ReedTheme.Fonts.caption)
                            .foregroundStyle(model.keyMessageIsError ? ReedTheme.removed : ReedTheme.accent)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("settings.keyMessage")
                    }
                    Spacer(minLength: ReedTheme.Spacing.sm)
                    if model.hasAPIKey {
                        Button("Remove key…") {
                            localState.showRemoveKeyConfirmation = true
                        }
                        .buttonStyle(ReedDestructiveButtonStyle())
                        .accessibilityLabel("Remove key")
                        .accessibilityIdentifier("settings.removeKeyButton")
                    }
                }
                Text(
                    "Stored locally (0600) in Application Support and sent only to openrouter.ai. Never written to history or logs."
                )
                .font(ReedTheme.Fonts.caption)
                .foregroundStyle(ReedTheme.secondaryInk)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .confirmationDialog(
            "Remove OpenRouter API key?",
            isPresented: $localState.showRemoveKeyConfirmation,
            titleVisibility: .visible
        ) {
            Button("Remove key", role: .destructive) {
                model.removeAPIKey()
            }
            .accessibilityIdentifier("settings.confirmRemoveKeyButton")
            Button("Cancel", role: .cancel) {}
                .accessibilityIdentifier("settings.cancelRemoveKeyButton")
        } message: {
            Text(
                "The saved key will be removed from local storage. You can add another key at any time."
            )
        }
    }

    private var keyStatusBadge: some View {
        ReedBadge(
            fill: model.hasAPIKey ? ReedTheme.accentWash : ReedTheme.panelSoft,
            stroke: model.hasAPIKey ? ReedTheme.accent.opacity(0.35) : ReedTheme.border,
            foreground: model.hasAPIKey ? ReedTheme.accent : ReedTheme.secondaryInk
        ) {
            HStack(spacing: ReedTheme.Spacing.xs) {
                Image(systemName: model.hasAPIKey ? "key.fill" : "key")
                    .font(ReedTheme.Fonts.captionMedium)
                Text(model.hasAPIKey ? "Saved locally" : "No key saved")
                    .font(ReedTheme.Fonts.captionMedium)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.hasAPIKey ? "API key saved locally" : "No API key saved")
        .accessibilityIdentifier("settings.keyStatusBadge")
    }

    private var permissionPanel: some View {
        let permission = model.accessibilityPermission
        return ReedPanel(padding: .standard) {
            VStack(alignment: .leading, spacing: ReedTheme.Spacing.rowGap) {
                HStack(alignment: .top, spacing: ReedTheme.Spacing.sm) {
                    Image(systemName: permission.symbolName)
                        .font(ReedTheme.Fonts.iconTile)
                        .foregroundStyle(permission.isTrusted ? ReedTheme.accent : ReedTheme.butter)
                        .frame(width: ReedTheme.Size.iconColumn, height: ReedTheme.Size.iconColumn)
                    VStack(alignment: .leading, spacing: ReedTheme.Spacing.xs) {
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
                    HStack(spacing: ReedTheme.Spacing.sm) {
                        if permission.showsRequestAction {
                            Button("Request access") {
                                model.requestAccessibilityPermission(openSettingsIfUntrusted: true)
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
                        DisclosureGroup("Troubleshooting", isExpanded: $localState.showTroubleshooting) {
                            Text(recoveryHint)
                                .font(ReedTheme.Fonts.caption)
                                .foregroundStyle(ReedTheme.secondaryInk)
                                .lineSpacing(ReedTheme.Spacing.line)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.top, ReedTheme.Spacing.xs)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .accessibilityIdentifier("settings.recoveryHint")
                        }
                        .font(ReedTheme.Fonts.captionMedium)
                        .foregroundStyle(ReedTheme.secondaryInk)
                        .tint(ReedTheme.secondaryInk)
                        .accessibilityIdentifier("settings.troubleshootingDisclosure")
                    }
                }
                if let feedback = model.accessibilityCheckFeedback {
                    Text(feedback)
                        .font(ReedTheme.Fonts.caption)
                        .foregroundStyle(permission.isTrusted ? ReedTheme.accent : ReedTheme.butter)
                        .lineSpacing(ReedTheme.Spacing.line)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("settings.accessibilityFeedback")
                }
            }
        }
    }

    private var languageModePanel: some View {
        ReedPanel(padding: .standard) {
            HStack(alignment: .center, spacing: ReedTheme.Spacing.lg) {
                VStack(alignment: .leading, spacing: ReedTheme.Spacing.xs) {
                    Text("Proofreading language")
                        .font(ReedTheme.Fonts.rowTitle)
                        .foregroundStyle(ReedTheme.ink)
                    Text("Press ⌃⇧Space to check Polish and English on demand.")
                        .font(ReedTheme.Fonts.caption)
                        .foregroundStyle(ReedTheme.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: ReedTheme.Spacing.sm)
                ReedOptionSegmentedControl(
                    options: ProofreadingLanguageMode.allCases,
                    selection: Binding(
                        get: { model.config.languageMode },
                        set: { model.updateLanguageMode($0) }
                    ),
                    title: { $0.title },
                    identifier: { "settings.languageMode.\($0.rawValue)" },
                    accessibilityLabel: "Proofreading language mode",
                    segmentWidth: 100
                )
            }
        }
    }

    private var modelPanel: some View {
        ReedPanel(padding: .standard) {
            VStack(alignment: .leading, spacing: ReedTheme.Spacing.sm) {
                autoSaveHeader("OpenRouter model ID")
                ZStack(alignment: .leading) {
                    if model.config.modelID.isEmpty {
                        Text(PromptBuilder.defaultModelID)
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
                .padding(.horizontal, ReedTheme.Spacing.md)
                .frame(height: ReedTheme.Size.controlHeight)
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
        }
    }

    private var promptPanel: some View {
        ReedPanel(padding: .standard) {
            VStack(alignment: .leading, spacing: ReedTheme.Spacing.lg) {
                VStack(alignment: .leading, spacing: ReedTheme.Spacing.rowGap) {
                    VStack(alignment: .leading, spacing: ReedTheme.Spacing.sm) {
                        autoSaveHeader("Polish prompt override")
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
                            .frame(minHeight: 96, idealHeight: 120, maxHeight: 160, alignment: .topLeading)
                            .reedInputWell(isFocused: promptEditorFocused)
                            if model.config.promptOverride.isEmpty {
                                Text("Leave empty to use the built-in Polish proofreading prompt.")
                                    .font(ReedTheme.Fonts.controlRegular)
                                    .foregroundStyle(ReedTheme.secondaryInk)
                                    .padding(ReedTheme.Spacing.md)
                                    .allowsHitTesting(false)
                            }
                        }
                        Text(
                            "Proofread neutral Polish. Keep foreign names and terms intact without adding new content."
                        )
                        .font(ReedTheme.Fonts.caption)
                        .foregroundStyle(ReedTheme.secondaryInk)
                        .lineSpacing(ReedTheme.Spacing.line)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(alignment: .center, spacing: ReedTheme.Spacing.sm) {
                        Text(promptStatusLabel)
                            .font(ReedTheme.Fonts.caption)
                            .foregroundStyle(ReedTheme.secondaryInk)
                            .accessibilityIdentifier("settings.promptStatus")
                        Spacer(minLength: ReedTheme.Spacing.sm)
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
                ReedDivider(inset: .full)
                VStack(alignment: .leading, spacing: ReedTheme.Spacing.rowGap) {
                    VStack(alignment: .leading, spacing: ReedTheme.Spacing.sm) {
                        autoSaveHeader("English prompt override")
                        ZStack(alignment: .topLeading) {
                            ReedPlainTextEditor(
                                text: Binding(
                                    get: { model.config.englishPromptOverride },
                                    set: { model.updateEnglishPromptOverride($0) }
                                ),
                                font: ReedTheme.NSFonts.control,
                                accessibilityLabel: "English prompt override",
                                accessibilityIdentifier: "settings.englishPromptOverrideEditor",
                                isFocused: $englishPromptEditorFocused
                            )
                            .frame(minHeight: 96, idealHeight: 120, maxHeight: 160, alignment: .topLeading)
                            .reedInputWell(isFocused: englishPromptEditorFocused)
                            if model.config.englishPromptOverride.isEmpty {
                                Text("Leave empty to use the built-in English proofreading prompt.")
                                    .font(ReedTheme.Fonts.controlRegular)
                                    .foregroundStyle(ReedTheme.secondaryInk)
                                    .padding(ReedTheme.Spacing.md)
                                    .allowsHitTesting(false)
                            }
                        }
                        Text(
                            "Fix grammar, spelling, punctuation, and clear calques while keeping US/UK variety and tone."
                        )
                        .font(ReedTheme.Fonts.caption)
                        .foregroundStyle(ReedTheme.secondaryInk)
                        .lineSpacing(ReedTheme.Spacing.line)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(alignment: .center, spacing: ReedTheme.Spacing.sm) {
                        Text(englishPromptStatusLabel)
                            .font(ReedTheme.Fonts.caption)
                            .foregroundStyle(ReedTheme.secondaryInk)
                            .accessibilityIdentifier("settings.englishPromptStatus")
                        Spacer(minLength: ReedTheme.Spacing.sm)
                        Button("Reset to built-in") {
                            model.resetEnglishPromptOverride()
                        }
                        .buttonStyle(ReedSecondaryButtonStyle())
                        .disabled(model.config.englishPromptOverride.isEmpty)
                        .accessibilityIdentifier("settings.resetEnglishPromptButton")
                    }
                    if let message = model.englishPromptOverrideMessage {
                        Text(message)
                            .font(ReedTheme.Fonts.caption)
                            .foregroundStyle(ReedTheme.accent)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("settings.englishPromptFeedback")
                    }
                }
            }
        }
    }

    private var promptStatusLabel: String {
        if model.config.promptOverride.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Using built-in prompt"
        }
        return "Custom prompt saved"
    }

    private var englishPromptStatusLabel: String {
        if model.config.englishPromptOverride.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Using built-in English prompt"
        }
        return "Custom English prompt saved"
    }

    private var launchAtLoginPanel: some View {
        ReedPanel(padding: .standard) {
            VStack(alignment: .leading, spacing: ReedTheme.Spacing.sm) {
                HStack(alignment: .center, spacing: ReedTheme.Spacing.rowGap) {
                    Text("Start Refine Reed when you sign in.")
                        .font(ReedTheme.Fonts.control)
                        .foregroundStyle(ReedTheme.ink)
                    Spacer(minLength: ReedTheme.Spacing.sm)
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
        }
    }

    private var exclusionPanel: some View {
        ReedPanel(padding: .standard) {
            VStack(alignment: .leading, spacing: ReedTheme.Spacing.rowGap) {
                VStack(alignment: .leading, spacing: ReedTheme.Spacing.sm) {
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
                        .frame(minHeight: 96, idealHeight: 120, maxHeight: 160, alignment: .topLeading)
                        .reedInputWell(isFocused: exclusionEditorFocused)
                        if model.config.excludedBundleIDs.isEmpty {
                            Text("Empty list uses the default exclusions.")
                                .font(ReedTheme.Fonts.controlMono)
                                .foregroundStyle(ReedTheme.secondaryInk)
                                .padding(ReedTheme.Spacing.md)
                                .allowsHitTesting(false)
                        }
                    }
                    Text(
                        "One bundle ID or prefix* per line. Empty restores defaults. Sensitive fields are always skipped."
                    )
                    .font(ReedTheme.Fonts.caption)
                    .foregroundStyle(ReedTheme.secondaryInk)
                    .lineSpacing(ReedTheme.Spacing.line)
                    .fixedSize(horizontal: false, vertical: true)
                }
                HStack(alignment: .center, spacing: ReedTheme.Spacing.sm) {
                    Text("\(model.config.excludedBundleIDs.count) entries")
                        .font(ReedTheme.Fonts.captionDigit)
                        .foregroundStyle(ReedTheme.secondaryInk)
                        .accessibilityIdentifier("settings.exclusionCount")
                    Spacer(minLength: ReedTheme.Spacing.sm)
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
        }
    }

    private var privacyPanel: some View {
        ReedPanel {
            VStack(alignment: .leading, spacing: 0) {
                ReedLockFooter(
                    text:
                        "Typing never uploads. Refine Reed checks text only when you press ⌃⇧Space.",
                    symbol: "waveform.path.ecg"
                )
                ReedDivider()
                ReedLockFooter(
                    text:
                        "Pure Ukrainian, code, excluded apps, sensitive fields, and disabled languages never leave this Mac.",
                    symbol: "eye.slash"
                )
                ReedDivider()
                ReedLockFooter(
                    text:
                        "Accepted corrections and coaching reports live in local SQLite. The API key lives in a local 0600 file in Application Support.",
                    symbol: "lock"
                )
                ReedDivider()
                ReedLockFooter(
                    text:
                        "Tab applies the enabled edits; Esc dismisses. Both work only while the floating card is visible.",
                    symbol: "text.badge.checkmark"
                )
            }
        }
    }

    private var localHistoryPanel: some View {
        ReedPanel(padding: .standard) {
            VStack(alignment: .leading, spacing: ReedTheme.Spacing.rowGap) {
                HStack(alignment: .center, spacing: ReedTheme.Spacing.rowGap) {
                    VStack(alignment: .leading, spacing: ReedTheme.Spacing.xs) {
                        Text("Delete accepted corrections and coaching reports from this Mac.")
                            .font(ReedTheme.Fonts.rowTitleMedium)
                            .foregroundStyle(ReedTheme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("Settings and API key stay.")
                            .font(ReedTheme.Fonts.caption)
                            .foregroundStyle(ReedTheme.secondaryInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: ReedTheme.Spacing.sm)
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

    private func autoSaveHeader(_ title: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: ReedTheme.Spacing.sm) {
            Text(title)
                .font(ReedTheme.Fonts.captionMedium)
                .foregroundStyle(ReedTheme.secondaryInk)
            Spacer(minLength: ReedTheme.Spacing.sm)
            Text("Saves automatically")
                .font(ReedTheme.Fonts.caption)
                .foregroundStyle(ReedTheme.secondaryInk)
        }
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
        textView.textContainerInset = NSSize(width: ReedTheme.Spacing.md, height: ReedTheme.Spacing.md)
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
        let containerWidth = max(1, width - 2 * ReedTheme.Spacing.md)
        if abs(textView.frame.width - width) > 1 {
            textView.setFrameSize(NSSize(width: width, height: max(100, textView.frame.height)))
        }
        if abs((textView.textContainer?.containerSize.width ?? 0) - containerWidth) > 1 {
            textView.textContainer?.containerSize = NSSize(
                width: containerWidth,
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
