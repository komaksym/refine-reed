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
            VStack(alignment: .leading, spacing: 16) {
                header
                modelPanel
                apiKeyPanel
                promptPanel
                exclusionPanel
                launchAtLoginPanel
                privacyPanel
            }
            .padding(.horizontal, 26)
            .padding(.top, 42)
            .padding(.bottom, 28)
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

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Settings")
                .font(ReedTheme.Fonts.display(34))
                .foregroundStyle(ReedTheme.ink)
            Text("One OpenRouter model, one editable prompt, and local privacy controls.")
                .font(ReedTheme.Fonts.body(13))
                .foregroundStyle(ReedTheme.secondaryInk)
        }
        .padding(.bottom, 2)
    }

    private var modelPanel: some View {
        ReedPanel {
            VStack(alignment: .leading, spacing: 10) {
                sectionHeading(
                    "Model",
                    subtitle: "A single editable OpenRouter model. The provisional default stays until evaluated."
                )
                Text("OpenRouter model ID")
                    .font(ReedTheme.Fonts.label(12, weight: .semibold))
                    .foregroundStyle(ReedTheme.secondaryInk)
                TextField(
                    "google/gemma-4-26b-a4b-it",
                    text: Binding(
                        get: { model.config.modelID },
                        set: { model.updateModelID($0) }
                    )
                )
                .textFieldStyle(.plain)
                .font(ReedTheme.Fonts.mono(13))
                .foregroundStyle(ReedTheme.ink)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(ReedTheme.panelSoft))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(
                            model.config.normalizedModelID.isEmpty ? ReedTheme.removed.opacity(0.6) : ReedTheme.border,
                            lineWidth: 0.9)
                )
                if model.config.normalizedModelID.isEmpty {
                    Text("Model ID cannot be empty. Checks fail locally until you enter one.")
                        .font(ReedTheme.Fonts.body(12))
                        .foregroundStyle(ReedTheme.removed)
                } else {
                    Text(
                        "Sent as the model field on every request. Prompt, key, and model stay editable without a rebuild."
                    )
                    .font(ReedTheme.Fonts.body(12))
                    .foregroundStyle(ReedTheme.secondaryInk)
                }
            }
            .padding(17)
        }
    }

    private var apiKeyPanel: some View {
        ReedPanel {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 10) {
                    sectionHeading("OpenRouter API key", subtitle: nil)
                    Spacer()
                    HStack(spacing: 5) {
                        Image(systemName: model.hasAPIKey ? "key.fill" : "key")
                            .font(.system(size: 10.5, weight: .medium))
                        Text(model.hasAPIKey ? "Saved in Keychain" : "No key saved")
                            .font(ReedTheme.Fonts.label(11.5, weight: .medium))
                    }
                    .foregroundStyle(model.hasAPIKey ? ReedTheme.accent : ReedTheme.secondaryInk)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(model.hasAPIKey ? ReedTheme.accentWash : ReedTheme.panelSoft))
                }
                HStack(spacing: 8) {
                    SecureField("Paste a new key", text: $model.apiKeyDraft)
                        .textFieldStyle(.plain)
                        .font(ReedTheme.Fonts.body(13))
                        .foregroundStyle(ReedTheme.ink)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(ReedTheme.panelSoft))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(ReedTheme.border, lineWidth: 0.9)
                        )
                        .onSubmit { model.saveAPIKey() }
                    Button(model.hasAPIKey ? "Replace key" : "Save key") {
                        model.saveAPIKey()
                    }
                    .buttonStyle(ReedPrimaryButtonStyle())
                    .disabled(model.apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if model.hasAPIKey {
                        Button("Remove") {
                            model.removeAPIKey()
                        }
                        .buttonStyle(ReedDestructiveButtonStyle())
                    }
                }
                Text(
                    "The key lives in the macOS Keychain and is sent only to openrouter.ai. It is never written to history or logs."
                )
                .font(ReedTheme.Fonts.body(12))
                .foregroundStyle(ReedTheme.secondaryInk)
                .fixedSize(horizontal: false, vertical: true)
                if let message = model.keyMessage {
                    Text(message)
                        .font(ReedTheme.Fonts.body(12))
                        .foregroundStyle(model.keyMessageIsError ? ReedTheme.removed : ReedTheme.accent)
                }
            }
            .padding(17)
        }
    }

    private var promptPanel: some View {
        ReedPanel {
            VStack(alignment: .leading, spacing: 10) {
                sectionHeading(
                    "Prompt override",
                    subtitle:
                        "Optional instructions replace the built-in proofreading prompt. The JSON response contract is always appended."
                )
                ZStack(alignment: .topLeading) {
                    TextEditor(
                        text: Binding(
                            get: { model.config.promptOverride },
                            set: { model.updatePromptOverride($0) }
                        )
                    )
                    .font(ReedTheme.Fonts.mono(12))
                    .foregroundStyle(ReedTheme.ink)
                    .scrollContentBackground(.hidden)
                    .padding(7)
                    .frame(minHeight: 106, maxHeight: 150)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(ReedTheme.panelSoft))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(ReedTheme.border, lineWidth: 0.9)
                    )
                    if model.config.promptOverride.isEmpty {
                        Text("Leave empty to use the built-in neutral Polish proofreading prompt.")
                            .font(ReedTheme.Fonts.body(12.5))
                            .foregroundStyle(ReedTheme.tertiaryInk)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 11)
                            .allowsHitTesting(false)
                    }
                }
                HStack {
                    Text("Keep „neutral Polish”, English/Ukrainian insertions, and no added content in any override.")
                        .font(ReedTheme.Fonts.body(11.5))
                        .foregroundStyle(ReedTheme.secondaryInk)
                    Spacer(minLength: 8)
                    Button("Reset to built-in") {
                        model.resetPromptOverride()
                    }
                    .buttonStyle(ReedSecondaryButtonStyle())
                    .disabled(model.config.promptOverride.isEmpty)
                    .opacity(model.config.promptOverride.isEmpty ? 0.45 : 1)
                }
            }
            .padding(17)
        }
    }

    private var exclusionPanel: some View {
        ReedPanel {
            VStack(alignment: .leading, spacing: 10) {
                sectionHeading(
                    "App Exclusion List",
                    subtitle:
                        "One bundle ID or prefix* per line. Terminals, code editors, and password managers are excluded by default, and an empty list restores those defaults. Secure and sensitive fields are always skipped."
                )
                ZStack(alignment: .topLeading) {
                    TextEditor(
                        text: Binding(
                            get: { model.excludedBundleIDsText() },
                            set: { model.updateExcludedBundleIDs(text: $0) }
                        )
                    )
                    .font(ReedTheme.Fonts.mono(11.5))
                    .foregroundStyle(ReedTheme.ink)
                    .scrollContentBackground(.hidden)
                    .padding(7)
                    .frame(minHeight: 112, maxHeight: 190)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(ReedTheme.panelSoft))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(ReedTheme.border, lineWidth: 0.9)
                    )
                    if model.config.excludedBundleIDs.isEmpty {
                        Text("Empty list uses the default exclusions. Sensitive fields are always skipped.")
                            .font(ReedTheme.Fonts.body(12.5))
                            .foregroundStyle(ReedTheme.tertiaryInk)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 11)
                            .allowsHitTesting(false)
                    }
                }
                HStack {
                    Text("\(model.config.excludedBundleIDs.count) entries")
                        .font(ReedTheme.Fonts.body(11.5))
                        .foregroundStyle(ReedTheme.secondaryInk)
                    Spacer()
                    Button("Reset defaults") {
                        model.resetExcludedBundleIDs()
                    }
                    .buttonStyle(ReedSecondaryButtonStyle())
                }
            }
            .padding(17)
        }
    }

    private var launchAtLoginPanel: some View {
        ReedPanel {
            VStack(alignment: .leading, spacing: 9) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Open at login")
                            .font(ReedTheme.Fonts.display(18))
                            .foregroundStyle(ReedTheme.ink)
                        Text("Start Refine Reed in the menu bar after macOS sign-in.")
                            .font(ReedTheme.Fonts.body(12.5))
                            .foregroundStyle(ReedTheme.secondaryInk)
                    }
                    Spacer()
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
                }
                Text(
                    "Uses the macOS login item for the packaged app. Refine Reed runs as a menu bar accessory with no Dock icon."
                )
                .font(ReedTheme.Fonts.body(12))
                .foregroundStyle(ReedTheme.secondaryInk)
                .fixedSize(horizontal: false, vertical: true)
                if let message = model.launchAtLoginMessage {
                    Text(message)
                        .font(ReedTheme.Fonts.body(12))
                        .foregroundStyle(model.launchAtLoginMessageIsError ? ReedTheme.butter : ReedTheme.accent)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(17)
        }
    }

    private var privacyPanel: some View {
        let permission = model.accessibilityPermission
        return ReedPanel {
            VStack(alignment: .leading, spacing: 13) {
                sectionHeading(
                    "Privacy & history",
                    subtitle:
                        "Everything local stays local. Only gated Polish text reaches the single configured OpenRouter model."
                )

                VStack(alignment: .leading, spacing: 7) {
                    HStack(alignment: .center, spacing: 10) {
                        Image(systemName: permission.symbolName)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(permission.isTrusted ? ReedTheme.accent : ReedTheme.butter)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(permission.title)
                                .font(ReedTheme.Fonts.body(13, weight: .semibold))
                                .foregroundStyle(ReedTheme.ink)
                            Text(permission.detail)
                                .font(ReedTheme.Fonts.body(12))
                                .foregroundStyle(ReedTheme.secondaryInk)
                        }
                        Spacer(minLength: 8)
                        if permission.showsRequestAction {
                            Button("Request access") {
                                model.requestAccessibilityPermission()
                            }
                            .buttonStyle(ReedSecondaryButtonStyle())
                        }
                        if permission.showsSystemSettingsAction {
                            Button("System Settings") {
                                model.openAccessibilitySettings()
                            }
                            .buttonStyle(ReedSecondaryButtonStyle())
                        }
                    }
                    if let recoveryHint = permission.recoveryHint {
                        Text(recoveryHint)
                            .font(ReedTheme.Fonts.body(11.5))
                            .foregroundStyle(ReedTheme.secondaryInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Divider().overlay(ReedTheme.border)

                VStack(alignment: .leading, spacing: 9) {
                    privacyRow(
                        symbol: "waveform.path.ecg",
                        text:
                            "Event-driven Accessibility value notifications only. No keystroke logging, no screen capture."
                    )
                    privacyRow(
                        symbol: "eye.slash",
                        text:
                            "Pure English, pure Ukrainian, code, excluded apps, and sensitive fields never leave this Mac."
                    )
                    privacyRow(
                        symbol: "lock",
                        text:
                            "Accepted corrections and coaching reports live in local SQLite. The API key lives in Keychain."
                    )
                    privacyRow(
                        symbol: "text.badge.checkmark",
                        text:
                            "Tab applies the enabled edits; Esc dismisses. Both work only while the floating card is visible."
                    )
                }

                Divider().overlay(ReedTheme.border)

                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Local history")
                            .font(ReedTheme.Fonts.body(13, weight: .semibold))
                            .foregroundStyle(ReedTheme.ink)
                        Text(
                            "Delete accepted corrections and coaching reports from this Mac. Settings and API key stay."
                        )
                        .font(ReedTheme.Fonts.body(12))
                        .foregroundStyle(ReedTheme.secondaryInk)
                    }
                    Spacer(minLength: 8)
                    Button("Delete history and reports…") {
                        localState.showDeleteConfirmation = true
                    }
                    .buttonStyle(ReedDestructiveButtonStyle())
                }

                if let message = model.historyMessage {
                    Text(message)
                        .font(ReedTheme.Fonts.body(12))
                        .foregroundStyle(ReedTheme.secondaryInk)
                }
            }
            .padding(17)
        }
        .confirmationDialog(
            "Delete all local history?",
            isPresented: $localState.showDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button("Delete history and reports", role: .destructive) {
                model.clearHistory()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                "Accepted corrections and coaching reports will be removed from this Mac. Your settings and API key stay."
            )
        }
    }

    private func sectionHeading(_ title: String, subtitle: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(ReedTheme.Fonts.display(19))
                .foregroundStyle(ReedTheme.ink)
            if let subtitle {
                Text(subtitle)
                    .font(ReedTheme.Fonts.body(12.5))
                    .foregroundStyle(ReedTheme.secondaryInk)
                    .lineSpacing(1.5)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func privacyRow(symbol: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(ReedTheme.accent)
                .frame(width: 16)
                .padding(.top, 1)
            Text(text)
                .font(ReedTheme.Fonts.body(12.5))
                .foregroundStyle(ReedTheme.ink)
                .lineSpacing(1.5)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
