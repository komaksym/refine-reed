import AppKit
import Foundation
import ReedCore
import ReedKit
import SwiftUI

@main
struct ReedSnapshotsMain {
    static func main() async throws {
        let outputPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "artifacts/verification"
        let outputURL = URL(fileURLWithPath: outputPath, isDirectory: true)
        try await MainActor.run {
            try ReedSnapshotRenderer.renderAll(to: outputURL)
        }
    }
}

private final class SnapshotLaunchAtLogin: LaunchAtLoginControlling {
    var isEnabled: Bool
    var statusDescription: String { isEnabled ? "On" : "Off" }

    init(enabled: Bool) {
        isEnabled = enabled
    }

    func setEnabled(_ enabled: Bool) throws {
        isEnabled = enabled
    }
}

private final class SnapshotConfigStore: ConfigStore {
    var config: AppConfig

    init(config: AppConfig) {
        self.config = config
    }

    func load() -> AppConfig { config }
    func save(_ config: AppConfig) { self.config = config }
}

private final class SnapshotSecretStore: SecretStore {
    var key: String?

    init(key: String?) {
        self.key = key
    }

    func readAPIKey() throws -> String? { key }
    func writeAPIKey(_ key: String) throws { self.key = key }
    func deleteAPIKey() throws { key = nil }
}

@MainActor
private final class SnapshotSurface: TextEditingSurface {
    func currentSnapshot() -> FieldSnapshot? { nil }
    func replaceText(with newText: String, selection: NSRange) -> Bool { false }
}

private struct SnapshotClient: SuggestionCompleting {
    func suggest(
        config: AppConfig,
        apiKey: String,
        text: String,
        language: ProofreadingLanguage
    ) async throws -> SuggestionPayload? {
        nil
    }
}

private final class SnapshotWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

enum SnapshotError: Error {
    case bitmapFailed
    case pngFailed
}

@MainActor
enum ReedSnapshotRenderer {
    private static let calendar = fixedCalendar()

    private static func fixedCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Warsaw") ?? TimeZone(secondsFromGMT: 3600)!
        calendar.locale = Locale(identifier: "en_US")
        return calendar
    }

    private static func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        components.second = 0
        return calendar.date(from: components)!
    }

    static func renderAll(to directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let now = date(2026, 12, 23, 12, 0)
        let store = try HistoryStore(path: ":memory:")

        let seeds: [(Date, String, String, MistakeCategory, String, ProofreadingLanguage)] = [
            (
                date(2026, 12, 17, 9, 15),
                "Lubie kawe.",
                "Lubię kawę.",
                .spelling,
                "Added the missing diacritics in \"Lubię\" and \"kawę\".",
                .polish
            ),
            (
                date(2026, 12, 17, 14, 30),
                "Dzień dobry , jak się masz ?",
                "Dzień dobry, jak się masz?",
                .punctuation,
                "Removed spaces before punctuation and kept the comma.",
                .polish
            ),
            (
                date(2026, 12, 18, 8, 40),
                "Wczoraj poszłem do sklepu po chleb.",
                "Wczoraj poszedłem do sklepu po chleb.",
                .inflection,
                "The first-person past form of \"pójść\" is \"poszedłem\".",
                .polish
            ),
            (
                date(2026, 12, 18, 16, 5),
                "The launch depend from the final review.",
                "The launch depends on the final review.",
                .inflection,
                "Used third-person singular \"depends\" and the preposition \"on\".",
                .english
            ),
            (
                date(2026, 12, 19, 11, 20),
                "To jest bardzo dobre rozwiązanie.",
                "To jest świetne rozwiązanie.",
                .style,
                "Tightened \"bardzo dobre\" into the more direct \"świetne\".",
                .polish
            ),
            (
                date(2026, 12, 20, 10, 10),
                "Wczoraj poszłem do sklepu po chleb.",
                "Wczoraj poszedłem do sklepu po chleb.",
                .inflection,
                "The first-person past form of \"pójść\" is \"poszedłem\".",
                .polish
            ),
            (
                date(2026, 12, 20, 18, 45),
                "Dziś kota widziałem w ogrodzie.",
                "Dziś widziałem kota w ogrodzie.",
                .syntax,
                "Moved \"widziałem\" before its object for natural Polish word order.",
                .polish
            ),
            (
                date(2026, 12, 21, 9, 5),
                "Lubie kawe.",
                "Lubię kawę.",
                .spelling,
                "Added the missing diacritics in \"Lubię\" and \"kawę\".",
                .polish
            ),
            (
                date(2026, 12, 21, 13, 15),
                "I sent report to Łukasz yesterday.",
                "I sent the report to Łukasz yesterday.",
                .inflection,
                "Added the missing article \"the\" and kept the name Łukasz intact.",
                .english
            ),
            (
                date(2026, 12, 22, 8, 50),
                "Lubie kawe.",
                "Lubię kawę.",
                .spelling,
                "Added the missing diacritics in \"Lubię\" and \"kawę\".",
                .polish
            ),
            (
                date(2026, 12, 22, 15, 40),
                "Wczoraj poszłem do sklepu po chleb.",
                "Wczoraj poszedłem do sklepu po chleb.",
                .inflection,
                "The first-person past form of \"pójść\" is \"poszedłem\".",
                .polish
            ),
            (
                date(2026, 12, 23, 9, 30),
                "Dzień dobry , jak się masz ?",
                "Dzień dobry, jak się masz?",
                .punctuation,
                "Removed spaces before punctuation and kept the comma.",
                .polish
            ),
            (
                date(2026, 12, 12, 10, 0),
                "Stare zdanie",
                "Stare zdanie.",
                .punctuation,
                "Added the missing closing period.",
                .polish
            ),
        ]

        for (timestamp, original, suggestion, category, explanation, language) in seeds {
            try store.recordAccepted(
                original: original,
                suggestion: suggestion,
                explanation: explanation,
                category: category,
                edits: TextDiff.edits(original: original, suggestion: suggestion),
                appBundleID: "com.apple.TextEdit",
                language: language,
                at: timestamp
            )
            try store.recordActivity(.sentencesChecked, count: 1, language: language, at: timestamp)
            let words = WordCounter.count(in: original)
            if words > 0 {
                try store.recordActivity(.wordsChecked, count: words, language: language, at: timestamp)
            }
        }

        let extraChecks: [(Date, sentences: Int, words: Int, dismissed: Int)] = [
            (date(2026, 12, 17, 10, 0), 3, 19, 0),
            (date(2026, 12, 18, 12, 0), 2, 15, 1),
            (date(2026, 12, 19, 14, 0), 2, 13, 0),
            (date(2026, 12, 20, 15, 0), 3, 22, 1),
            (date(2026, 12, 21, 11, 0), 4, 27, 0),
            (date(2026, 12, 22, 13, 0), 3, 18, 1),
            (date(2026, 12, 23, 10, 0), 2, 12, 0),
        ]
        for item in extraChecks {
            try store.recordActivity(.sentencesChecked, count: item.sentences, at: item.0)
            try store.recordActivity(.wordsChecked, count: item.words, at: item.0)
            if item.dismissed > 0 {
                try store.recordActivity(.suggestionsDismissed, count: item.dismissed, at: item.0)
            }
        }

        let scheduledDate = date(2026, 12, 20, 19, 5)
        let scheduledReport = CoachingReportGenerator.generate(
            corrections: try store.fetchCorrections(range: .allTime, now: scheduledDate, calendar: calendar),
            generatedAt: scheduledDate,
            trigger: .scheduled,
            calendar: calendar
        )
        _ = try store.saveReport(scheduledReport)
        let onDemandReport = CoachingReportGenerator.generate(
            corrections: try store.fetchCorrections(range: .allTime, now: now, calendar: calendar),
            generatedAt: now,
            trigger: .onDemand,
            calendar: calendar
        )
        _ = try store.saveReport(onDemandReport)

        let config = AppConfig(
            modelID: "google/gemma-4-26b-a4b-it",
            promptOverride: "Prefer concise, neutral Polish. Keep product names and job titles unchanged.",
            englishPromptOverride: "Fix grammar and clear calques. Keep US/UK spelling consistent.",
            languageMode: .auto,
            excludedBundleIDs: ExclusionPolicy.defaultExcludedBundleIDs,
            launchAtLogin: true
        )
        let configStore = SnapshotConfigStore(config: config)
        let secretStore = SnapshotSecretStore(key: "fixture-key-not-real")
        let coordinator = SuggestionCoordinator(
            client: SnapshotClient(),
            configProvider: { configStore.load() },
            apiKeyProvider: { try secretStore.readAPIKey() },
            surface: SnapshotSurface(),
            history: store,
            now: { now }
        )
        let model = AppModel(
            historyStore: store,
            configStore: configStore,
            secretStore: secretStore,
            coordinator: coordinator,
            launchAtLoginController: SnapshotLaunchAtLogin(enabled: true),
            calendar: calendar,
            now: { now },
            accessibilityProvider: { true }
        )
        model.refreshAll()

        let windowSize = CGSize(width: 800, height: 735)
        let insightsWindowSize = CGSize(width: 800, height: 992)
        let insightsFullSize = CGSize(width: 800, height: 3000)
        let coachingFullSize = CGSize(width: 800, height: 2600)
        let settingsFullSize = CGSize(width: 800, height: 2400)
        let insightsErrorMessage = HistoryStoreError.sqlite("database disk image is malformed").message

        model.openSection(.insights)
        try render(
            AppShellView(model: model),
            size: insightsWindowSize,
            scheme: .dark,
            opaque: true,
            to: directory.appendingPathComponent("insights.png")
        )
        try renderWindow(
            AppShellView(model: model),
            size: insightsWindowSize,
            scheme: .dark,
            title: "Refine Reed",
            to: directory.appendingPathComponent("insights-window-dark.png")
        )
        try render(
            AppShellView(model: model),
            size: insightsFullSize,
            scheme: .dark,
            opaque: true,
            to: directory.appendingPathComponent("insights-full-dark.png")
        )
        try render(
            AppShellView(model: model),
            size: insightsFullSize,
            scheme: .dark,
            opaque: true,
            afterAppear: { model.insightsError = insightsErrorMessage },
            to: directory.appendingPathComponent("insights-error-dark.png")
        )
        model.insightsError = nil

        model.openSection(.coaching)
        try render(
            AppShellView(model: model),
            size: windowSize,
            scheme: .dark,
            opaque: true,
            to: directory.appendingPathComponent("coaching.png")
        )
        try render(
            AppShellView(model: model),
            size: windowSize,
            scheme: .light,
            opaque: true,
            to: directory.appendingPathComponent("coaching-light.png")
        )
        try render(
            AppShellView(model: model),
            size: coachingFullSize,
            scheme: .dark,
            opaque: true,
            to: directory.appendingPathComponent("coaching-full-dark.png")
        )
        try render(
            AppShellView(model: model),
            size: coachingFullSize,
            scheme: .light,
            opaque: true,
            to: directory.appendingPathComponent("coaching-full-light.png")
        )

        model.openSection(.settings)
        try render(
            AppShellView(model: model),
            size: windowSize,
            scheme: .dark,
            opaque: true,
            to: directory.appendingPathComponent("settings.png")
        )
        try render(
            AppShellView(model: model),
            size: windowSize,
            scheme: .dark,
            opaque: true,
            to: directory.appendingPathComponent("settings-dark.png")
        )
        try render(
            AppShellView(model: model),
            size: windowSize,
            scheme: .light,
            opaque: true,
            to: directory.appendingPathComponent("settings-light.png")
        )
        try renderWindow(
            AppShellView(model: model),
            size: windowSize,
            scheme: .light,
            title: "Refine Reed",
            to: directory.appendingPathComponent("settings-window-light.png")
        )
        try render(
            AppShellView(model: model),
            size: settingsFullSize,
            scheme: .dark,
            opaque: true,
            to: directory.appendingPathComponent("settings-full-dark.png")
        )
        try render(
            AppShellView(model: model),
            size: settingsFullSize,
            scheme: .light,
            opaque: true,
            to: directory.appendingPathComponent("settings-full-light.png")
        )

        model.openSection(.insights)
        try render(
            AppShellView(model: model),
            size: insightsWindowSize,
            scheme: .light,
            opaque: true,
            to: directory.appendingPathComponent("insights-light.png")
        )
        try render(
            AppShellView(model: model),
            size: insightsFullSize,
            scheme: .light,
            opaque: true,
            to: directory.appendingPathComponent("insights-full-light.png")
        )
        try render(
            AppShellView(model: model),
            size: insightsFullSize,
            scheme: .light,
            opaque: true,
            afterAppear: { model.insightsError = insightsErrorMessage },
            to: directory.appendingPathComponent("insights-error-light.png")
        )
        model.insightsError = nil

        let collapsedSuggestion = Suggestion(
            original: "Lubie kawe.",
            suggested: "Lubię kawę.",
            explanation: "Added the missing diacritics in \"Lubię\" and \"kawę\".",
            category: .spelling,
            edits: TextDiff.edits(original: "Lubie kawe.", suggestion: "Lubię kawę."),
            selection: NSRange(location: 11, length: 0),
            revision: 1
        )
        let collapsed = SuggestionCardBuilder.build(
            suggestion: collapsedSuggestion,
            enabledEditIDs: Set(collapsedSuggestion.edits.map(\.id)),
            showWhy: false
        )
        let collapsedEditor = SuggestionCardBuilder.attributedEditorText(
            original: collapsedSuggestion.original,
            edits: collapsedSuggestion.edits.filter { collapsed.enabledEditIDs.contains($0.id) }
        )
        try render(
            CardScenarioView(
                presentation: collapsed,
                editorText: collapsedEditor,
                canvasHeight: 620,
                scheme: .light
            ),
            size: CGSize(width: 860, height: 620),
            scheme: .light,
            opaque: false,
            to: directory.appendingPathComponent("card.png")
        )
        try render(
            CardScenarioView(
                presentation: collapsed,
                editorText: collapsedEditor,
                canvasHeight: 620,
                scheme: .dark
            ),
            size: CGSize(width: 860, height: 620),
            scheme: .dark,
            opaque: false,
            to: directory.appendingPathComponent("card-dark.png")
        )

        let explainedSuggestion = Suggestion(
            original: "The launch depend from the final review.",
            suggested: "The launch depends on the final review.",
            explanation:
                "Used third-person singular \"depends\" to agree with \"The launch\".\nReplaced the calque \"from\" with \"on\".",
            category: .inflection,
            edits: TextDiff.edits(
                original: "The launch depend from the final review.",
                suggestion: "The launch depends on the final review."
            ),
            selection: NSRange(location: 40, length: 0),
            revision: 2,
            language: .english
        )
        let explained = SuggestionCardBuilder.build(
            suggestion: explainedSuggestion,
            enabledEditIDs: Set(explainedSuggestion.edits.map(\.id)),
            showWhy: true
        )
        let explainedEditor = SuggestionCardBuilder.attributedEditorText(
            original: explainedSuggestion.original,
            edits: explainedSuggestion.edits.filter { explained.enabledEditIDs.contains($0.id) }
        )
        try render(
            CardScenarioView(
                presentation: explained,
                editorText: explainedEditor,
                canvasHeight: 680,
                scheme: .light,
                documentTitle: "Launch note.md",
                languageLabel: "English"
            ),
            size: CGSize(width: 860, height: 680),
            scheme: .light,
            opaque: false,
            to: directory.appendingPathComponent("card-why.png")
        )
        try render(
            CardScenarioView(
                presentation: explained,
                editorText: explainedEditor,
                canvasHeight: 680,
                scheme: .dark,
                documentTitle: "Launch note.md",
                languageLabel: "English"
            ),
            size: CGSize(width: 860, height: 680),
            scheme: .dark,
            opaque: false,
            to: directory.appendingPathComponent("card-why-dark.png")
        )

        let longOriginal =
            "Wczoraj koło południa poszłem z moim starszym bratem do nowo otwartego sklepu na rogu ulicy i kupilem świeży chleb, masło oraz kawe."
        let longSuggested =
            "Wczoraj koło południa poszedłem z moim starszym bratem do nowo otwartego sklepu na rogu ulicy i kupiłem świeży chleb, masło oraz kawę."
        let longSuggestion = Suggestion(
            original: longOriginal,
            suggested: longSuggested,
            explanation: "Fixed verb forms and diacritics across a longer sentence.",
            category: .inflection,
            edits: TextDiff.edits(original: longOriginal, suggestion: longSuggested),
            selection: NSRange(location: longOriginal.utf16.count, length: 0),
            revision: 3
        )
        let longPresentation = SuggestionCardBuilder.build(
            suggestion: longSuggestion,
            enabledEditIDs: Set(longSuggestion.edits.map(\.id)),
            showWhy: false
        )
        let longEditor = SuggestionCardBuilder.attributedEditorText(
            original: longSuggestion.original,
            edits: longSuggestion.edits.filter { longPresentation.enabledEditIDs.contains($0.id) }
        )
        try render(
            CardScenarioView(
                presentation: longPresentation,
                editorText: longEditor,
                canvasHeight: 680,
                scheme: .light
            ),
            size: CGSize(width: 860, height: 680),
            scheme: .light,
            opaque: false,
            to: directory.appendingPathComponent("card-long.png")
        )
        try render(
            CardScenarioView(
                presentation: longPresentation,
                editorText: longEditor,
                canvasHeight: 680,
                scheme: .dark
            ),
            size: CGSize(width: 860, height: 680),
            scheme: .dark,
            opaque: false,
            to: directory.appendingPathComponent("card-long-dark.png")
        )
        let multilineLongOriginal =
            "Yesterday i went to the market and buyed fresh bread for the dinner. "
            + "The baker was very kind and gave us an extra loaf for free. "
            + "We walked back home along the river and enjoyed the morning sun.\n\n"
            + "My freind asked me too bring a bottle of water, but i forgot it at home. "
            + "She laughed and handed me her spare bottle before we left. "
            + "The walk to the office took only ten minutes today.\n\n"
            + "We sat outside becuase the weather was beautyfull, and we definately enjoyed planning our next trip. "
            + "Everyone agreed that the weekend had been calm and productive. "
            + "We decided to meet again next Friday after work."
        let multilineLongSuggested =
            "Yesterday I went to the market and bought fresh bread for dinner. "
            + "The baker was very kind and gave us an extra loaf for free. "
            + "We walked back home along the river and enjoyed the morning sun.\n\n"
            + "My friend asked me to bring a bottle of water, but I forgot it at home. "
            + "She laughed and handed me her spare bottle before we left. "
            + "The walk to the office took only ten minutes today.\n\n"
            + "We sat outside because the weather was beautiful, and we definitely enjoyed planning our next trip. "
            + "Everyone agreed that the weekend had been calm and productive. "
            + "We decided to meet again next Friday after work."
        let multilineLongSuggestion = Suggestion(
            original: multilineLongOriginal,
            suggested: multilineLongSuggested,
            explanation: "Fixed spelling, grammar, and punctuation across three paragraphs.",
            category: .spelling,
            edits: TextDiff.edits(original: multilineLongOriginal, suggestion: multilineLongSuggested),
            selection: NSRange(location: (multilineLongOriginal as NSString).length, length: 0),
            revision: 4,
            language: .english
        )
        let multilineLongPresentation = SuggestionCardBuilder.build(
            suggestion: multilineLongSuggestion,
            enabledEditIDs: Set(multilineLongSuggestion.edits.map(\.id)),
            showWhy: false
        )
        let multilineLongEditor = SuggestionCardBuilder.attributedEditorText(
            original: multilineLongSuggestion.original,
            edits: multilineLongSuggestion.edits.filter { multilineLongPresentation.enabledEditIDs.contains($0.id) }
        )
        try render(
            CardScenarioView(
                presentation: multilineLongPresentation,
                editorText: multilineLongEditor,
                canvasHeight: 820,
                scheme: .light,
                documentTitle: "Morning note.md",
                languageLabel: "English",
                maxDiffHeight: SuggestionCardLayout.maxDiffHeight,
                maxChipsHeight: SuggestionCardLayout.maxChipsHeight,
                editorHeight: 280
            ),
            size: CGSize(width: 860, height: 820),
            scheme: .light,
            opaque: false,
            to: directory.appendingPathComponent("card-multiline-long.png")
        )
        try render(
            CardScenarioView(
                presentation: multilineLongPresentation,
                editorText: multilineLongEditor,
                canvasHeight: 820,
                scheme: .dark,
                documentTitle: "Morning note.md",
                languageLabel: "English",
                maxDiffHeight: SuggestionCardLayout.maxDiffHeight,
                maxChipsHeight: SuggestionCardLayout.maxChipsHeight,
                editorHeight: 280
            ),
            size: CGSize(width: 860, height: 820),
            scheme: .dark,
            opaque: false,
            to: directory.appendingPathComponent("card-multiline-long-dark.png")
        )
        try render(
            ErrorCardScenarioView(scheme: .light),
            size: CGSize(width: 860, height: 360),
            scheme: .light,
            opaque: false,
            to: directory.appendingPathComponent("card-error.png")
        )
        try render(
            ErrorCardScenarioView(scheme: .dark),
            size: CGSize(width: 860, height: 360),
            scheme: .dark,
            opaque: false,
            to: directory.appendingPathComponent("card-error-dark.png")
        )
        try render(
            StatusCardScenarioView(scheme: .light) {
                SuggestionPendingCardView(cardWidth: SuggestionCardLayout.compactWidth)
            },
            size: CGSize(width: 860, height: 180),
            scheme: .light,
            opaque: true,
            to: directory.appendingPathComponent("card-pending.png")
        )
        try render(
            StatusCardScenarioView(scheme: .dark) {
                SuggestionPendingCardView(cardWidth: SuggestionCardLayout.compactWidth)
            },
            size: CGSize(width: 860, height: 180),
            scheme: .dark,
            opaque: true,
            to: directory.appendingPathComponent("card-pending-dark.png")
        )
        try render(
            StatusCardScenarioView(scheme: .light) {
                SuggestionCleanCardView(cardWidth: SuggestionCardLayout.compactWidth)
            },
            size: CGSize(width: 860, height: 180),
            scheme: .light,
            opaque: true,
            to: directory.appendingPathComponent("card-clean.png")
        )
        try render(
            StatusCardScenarioView(scheme: .dark) {
                SuggestionCleanCardView(cardWidth: SuggestionCardLayout.compactWidth)
            },
            size: CGSize(width: 860, height: 180),
            scheme: .dark,
            opaque: true,
            to: directory.appendingPathComponent("card-clean-dark.png")
        )

        let disabledPresentation = SuggestionCardBuilder.build(
            suggestion: collapsedSuggestion,
            enabledEditIDs: [],
            showWhy: false
        )
        let disabledEditor = SuggestionCardBuilder.attributedEditorText(
            original: collapsedSuggestion.original,
            edits: []
        )
        try render(
            CardScenarioView(
                presentation: disabledPresentation,
                editorText: disabledEditor,
                canvasHeight: 620,
                scheme: .light
            ),
            size: CGSize(width: 860, height: 620),
            scheme: .light,
            opaque: false,
            to: directory.appendingPathComponent("card-disabled-light.png")
        )
        try render(
            CardScenarioView(
                presentation: disabledPresentation,
                editorText: disabledEditor,
                canvasHeight: 620,
                scheme: .dark
            ),
            size: CGSize(width: 860, height: 620),
            scheme: .dark,
            opaque: false,
            to: directory.appendingPathComponent("card-disabled-dark.png")
        )

        var firstRunAccessibilityTrusted = false
        let firstRunStore = try HistoryStore(path: ":memory:")
        let firstRunConfigStore = SnapshotConfigStore(config: AppConfig(modelID: config.modelID))
        let firstRunSecretStore = SnapshotSecretStore(key: nil)
        let firstRunCoordinator = SuggestionCoordinator(
            client: SnapshotClient(),
            configProvider: { firstRunConfigStore.load() },
            apiKeyProvider: { try firstRunSecretStore.readAPIKey() },
            surface: SnapshotSurface(),
            history: firstRunStore,
            now: { now }
        )
        let firstRunModel = AppModel(
            historyStore: firstRunStore,
            configStore: firstRunConfigStore,
            secretStore: firstRunSecretStore,
            coordinator: firstRunCoordinator,
            launchAtLoginController: SnapshotLaunchAtLogin(enabled: false),
            calendar: calendar,
            now: { now },
            accessibilityProvider: { firstRunAccessibilityTrusted }
        )
        firstRunModel.openSection(.settings)
        let minimumWindowSize = CGSize(width: 760, height: 620)
        try render(
            AppShellView(model: firstRunModel),
            size: minimumWindowSize,
            scheme: .dark,
            opaque: true,
            to: directory.appendingPathComponent("first-run.png")
        )
        try render(
            AppShellView(model: firstRunModel),
            size: minimumWindowSize,
            scheme: .light,
            opaque: true,
            to: directory.appendingPathComponent("first-run-light.png")
        )
        firstRunAccessibilityTrusted = true
        firstRunModel.refreshAccessibilityStatus()
        try render(
            AppShellView(model: firstRunModel),
            size: minimumWindowSize,
            scheme: .dark,
            opaque: true,
            to: directory.appendingPathComponent("first-run-granted.png")
        )
        try render(
            AppShellView(model: firstRunModel),
            size: minimumWindowSize,
            scheme: .light,
            opaque: true,
            to: directory.appendingPathComponent("first-run-granted-light.png")
        )

        try render(
            ControlsStatesSheetView(),
            size: CGSize(width: 1400, height: 860),
            scheme: .dark,
            opaque: true,
            to: directory.appendingPathComponent("controls-states-dark.png")
        )
        try render(
            ControlsStatesSheetView(),
            size: CGSize(width: 1400, height: 860),
            scheme: .light,
            opaque: true,
            to: directory.appendingPathComponent("controls-states-light.png")
        )

        let summary = """
            Snapshots: insights.png, insights-light.png, insights-window-dark.png, coaching.png, coaching-light.png, settings.png, settings-dark.png, settings-light.png, settings-window-light.png, card.png, card-dark.png, card-why.png, card-why-dark.png, card-long.png, card-long-dark.png, card-multiline-long.png, card-multiline-long-dark.png, card-error.png, card-error-dark.png, card-pending.png, card-pending-dark.png, card-clean.png, card-clean-dark.png, first-run.png, first-run-light.png, first-run-granted.png, first-run-granted-light.png, insights-full-dark.png, insights-full-light.png, coaching-full-dark.png, coaching-full-light.png, settings-full-dark.png, settings-full-light.png, card-disabled-dark.png, card-disabled-light.png, insights-error-dark.png, insights-error-light.png, controls-states-dark.png, controls-states-light.png
            Window: 800x735pt (insights 800x992pt, first-run 760x620pt, full 800x3000pt / 800x2600pt / 800x2400pt, controls 1400x860pt) · Sidebar: 220pt · Model: \(config.modelID)
            """
        try summary.write(
            to: directory.appendingPathComponent("snapshots.txt"),
            atomically: true,
            encoding: .utf8
        )
    }

    private static func renderWindow<V: View>(
        _ view: V,
        size: CGSize,
        scheme: ColorScheme,
        title: String,
        to url: URL
    ) throws {
        let root =
            view
            .frame(width: size.width, height: size.height)
            .environment(\.colorScheme, scheme)
        let hosting = NSHostingView(rootView: root)
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.autoresizingMask = [.width, .height]
        hosting.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)

        let contentRect = NSRect(x: -30_000, y: -30_000, width: size.width, height: size.height)
        let window = NSWindow(
            contentRect: contentRect,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = title
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 760, height: 620)
        window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        window.setAccessibilityTitle(title)
        window.contentView = hosting
        window.makeKeyAndOrderFront(nil)
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.16))
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        guard let frameView = window.contentView?.superview else {
            window.orderOut(nil)
            window.close()
            throw SnapshotError.bitmapFailed
        }
        frameView.layoutSubtreeIfNeeded()
        frameView.displayIfNeeded()
        guard let rep = frameView.bitmapImageRepForCachingDisplay(in: frameView.bounds) else {
            window.orderOut(nil)
            window.close()
            throw SnapshotError.bitmapFailed
        }
        frameView.cacheDisplay(in: frameView.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else {
            window.orderOut(nil)
            window.close()
            throw SnapshotError.pngFailed
        }
        try png.write(to: url, options: .atomic)
        window.orderOut(nil)
        window.close()
    }

    private static func render<V: View>(
        _ view: V,
        size: CGSize,
        scheme: ColorScheme,
        opaque: Bool,
        afterAppear: (() -> Void)? = nil,
        to url: URL
    ) throws {
        let root =
            view
            .frame(width: size.width, height: size.height)
            .environment(\.colorScheme, scheme)
        let hosting = NSHostingView(rootView: root)
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)

        let window = SnapshotWindow(
            contentRect: NSRect(x: -30_000, y: -30_000, width: size.width, height: size.height),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.backgroundColor =
            opaque
            ? (scheme == .dark ? NSColor(calibratedWhite: 0.11, alpha: 1) : NSColor(calibratedWhite: 0.95, alpha: 1))
            : NSColor.clear
        window.isOpaque = opaque
        window.contentView = hosting
        window.orderFrontRegardless()
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.16))
        if let afterAppear {
            afterAppear()
            RunLoop.main.run(until: Date().addingTimeInterval(0.16))
        }
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else {
            window.orderOut(nil)
            window.close()
            throw SnapshotError.bitmapFailed
        }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else {
            window.orderOut(nil)
            window.close()
            throw SnapshotError.pngFailed
        }
        try png.write(to: url, options: .atomic)
        window.orderOut(nil)
        window.close()
    }
}

private struct CardScenarioView: View {
    let presentation: SuggestionCardPresentation
    let editorText: NSAttributedString
    let canvasHeight: CGFloat
    let scheme: ColorScheme
    var documentTitle: String = "List do Ani.md"
    var languageLabel: String = "Polish"
    var maxDiffHeight: CGFloat? = nil
    var maxChipsHeight: CGFloat? = nil
    var editorHeight: CGFloat = 196

    private var cardBorder: Color {
        Color(nsColor: ReedTheme.borderNS)
    }

    private var editorChrome: Color {
        scheme == .dark
            ? Color(red: 0.18, green: 0.19, blue: 0.19)
            : Color(red: 0.93, green: 0.95, blue: 0.97)
    }

    private var editorBody: Color {
        scheme == .dark
            ? Color(red: 0.13, green: 0.14, blue: 0.14)
            : Color.white
    }

    private var chromeText: Color {
        scheme == .dark
            ? Color(white: 0.72)
            : Color(red: 0.38, green: 0.43, blue: 0.48)
    }

    private var footerText: Color {
        scheme == .dark
            ? Color(white: 0.58)
            : Color(red: 0.50, green: 0.55, blue: 0.60)
    }

    var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(
                colors: [
                    Color(red: 0.16, green: 0.38, blue: 0.55),
                    Color(red: 0.29, green: 0.58, blue: 0.68),
                    Color(red: 0.93, green: 0.62, blue: 0.43),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Circle()
                .fill(Color.white.opacity(0.10))
                .frame(width: 380, height: 380)
                .offset(x: 520, y: -150)
            Circle()
                .fill(Color(red: 0.98, green: 0.72, blue: 0.48).opacity(0.55))
                .frame(width: 340, height: 340)
                .offset(x: -130, y: 280)

            VStack(spacing: 12) {
                SuggestionCardView(
                    presentation: presentation,
                    maxDiffHeight: maxDiffHeight,
                    maxChipsHeight: maxChipsHeight,
                    onApply: {},
                    onDismiss: {},
                    onToggleWhy: {},
                    onToggleEdit: { _ in }
                )
                .background(
                    RoundedRectangle(cornerRadius: ReedTheme.Radius.panel, style: .continuous)
                        .fill(ReedTheme.panel)
                )
                .clipShape(RoundedRectangle(cornerRadius: ReedTheme.Radius.panel, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: ReedTheme.Radius.panel, style: .continuous)
                        .stroke(Color(nsColor: ReedTheme.borderNS), lineWidth: ReedTheme.Stroke.ui)
                )
                .shadow(color: Color.black.opacity(0.26), radius: 24, x: 0, y: 12)
                .environment(\.colorScheme, scheme)

                editorWindow
            }
            .frame(width: 560)
            .padding(.top, 40)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(width: 860, height: canvasHeight)
        .clipped()
    }

    private var editorWindow: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Circle().fill(Color(red: 0.98, green: 0.45, blue: 0.42)).frame(width: 8, height: 8)
                Circle().fill(Color(red: 0.98, green: 0.76, blue: 0.32)).frame(width: 8, height: 8)
                Circle().fill(Color(red: 0.28, green: 0.80, blue: 0.45)).frame(width: 8, height: 8)
                Spacer()
                Text(documentTitle)
                    .font(ReedTheme.Fonts.captionMedium)
                    .foregroundStyle(chromeText)
                Spacer()
                Text(languageLabel)
                    .font(ReedTheme.Fonts.caption)
                    .foregroundStyle(footerText)
            }
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(editorChrome)
            Rectangle()
                .fill(cardBorder)
                .frame(height: ReedTheme.Stroke.ui)
            VStack(alignment: .leading, spacing: 8) {
                WavyDiffView(attributedText: editorText)
                    .frame(width: 488, alignment: .leading)
                Spacer(minLength: 0)
                Text("On-demand · Press ⌃⇧Space · Tab applies, Esc dismisses")
                    .font(ReedTheme.Fonts.caption)
                    .foregroundStyle(footerText)
            }
            .padding(16)
        }
        .frame(width: 520, height: editorHeight)
        .background(editorBody)
        .clipShape(RoundedRectangle(cornerRadius: ReedTheme.Radius.panel, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: ReedTheme.Radius.panel, style: .continuous)
                .stroke(cardBorder, lineWidth: ReedTheme.Stroke.ui)
        )
        .shadow(color: Color.black.opacity(0.22), radius: 24, x: 0, y: 12)
        .environment(\.colorScheme, scheme)
    }
}

private struct ErrorCardScenarioView: View {
    let scheme: ColorScheme

    var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(
                colors: [
                    Color(red: 0.16, green: 0.38, blue: 0.55),
                    Color(red: 0.29, green: 0.58, blue: 0.68),
                    Color(red: 0.93, green: 0.62, blue: 0.43),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            SuggestionErrorCardView(
                message: "OpenRouter could not check this sentence. Check your connection and try again.",
                isMissingKey: false,
                onDismiss: {},
                onRetry: {},
                onOpenSettings: {}
            )
            .background(
                RoundedRectangle(cornerRadius: ReedTheme.Radius.panel, style: .continuous)
                    .fill(ReedTheme.panel)
            )
            .clipShape(RoundedRectangle(cornerRadius: ReedTheme.Radius.panel, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: ReedTheme.Radius.panel, style: .continuous)
                    .stroke(Color(nsColor: ReedTheme.borderNS), lineWidth: ReedTheme.Stroke.ui)
            )
            .shadow(color: Color.black.opacity(0.26), radius: 24, x: 0, y: 12)
            .environment(\.colorScheme, scheme)
            .padding(.top, 40)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(width: 860, height: 360)
        .clipped()
    }
}

private struct StatusCardScenarioView<Card: View>: View {
    let scheme: ColorScheme
    let card: Card

    init(scheme: ColorScheme, @ViewBuilder card: () -> Card) {
        self.scheme = scheme
        self.card = card()
    }

    var body: some View {
        card
            .background(
                RoundedRectangle(cornerRadius: ReedTheme.Radius.panel, style: .continuous)
                    .fill(ReedTheme.panel)
            )
            .clipShape(RoundedRectangle(cornerRadius: ReedTheme.Radius.panel, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: ReedTheme.Radius.panel, style: .continuous)
                    .stroke(Color(nsColor: ReedTheme.borderNS), lineWidth: ReedTheme.Stroke.ui)
            )
            .shadow(color: Color.black.opacity(0.26), radius: 24, x: 0, y: 12)
            .environment(\.colorScheme, scheme)
            .padding(.top, 40)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .frame(width: 860, height: 180)
            .background(ReedTheme.canvas)
    }
}

private struct ControlStateSpec: Identifiable {
    let id: String
    let title: String
    let state: ReedControlVisualState

    static let all: [ControlStateSpec] = [
        ControlStateSpec(id: "default", title: "Default", state: []),
        ControlStateSpec(id: "hover", title: "Hover", state: [.hovered]),
        ControlStateSpec(id: "pressed", title: "Pressed", state: [.pressed]),
        ControlStateSpec(id: "focus", title: "Focus (2pt ring)", state: [.focused]),
        ControlStateSpec(id: "disabled", title: "Disabled", state: [.disabled]),
    ]
}

private struct ControlsStatesSheetView: View {
    private let labelColumnWidth: CGFloat = 160
    private let stateColumnWidth: CGFloat = 220
    private let columnSpacing: CGFloat = 12

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("ReedKit Control States")
                    .font(ReedTheme.Fonts.paneTitle)
                    .foregroundStyle(ReedTheme.ink)
                Text("All interactive controls rendered on ReedTheme.panel across five states.")
                    .font(ReedTheme.Fonts.caption)
                    .foregroundStyle(ReedTheme.secondaryInk)
            }

            ReedPanel {
                VStack(alignment: .leading, spacing: 0) {
                    headerRow
                    rowDivider
                    controlRow("Primary") { spec in
                        Button("Apply (Tab)") {}
                            .buttonStyle(ReedPrimaryButtonStyle())
                            .modifier(ForcedStateModifier(state: spec.state))
                    }
                    rowDivider
                    controlRow("Secondary") { spec in
                        Button("Reset defaults") {}
                            .buttonStyle(ReedSecondaryButtonStyle())
                            .modifier(ForcedStateModifier(state: spec.state))
                    }
                    rowDivider
                    controlRow("Destructive") { spec in
                        Button("Remove key") {}
                            .buttonStyle(ReedDestructiveButtonStyle())
                            .modifier(ForcedStateModifier(state: spec.state))
                    }
                    rowDivider
                    controlRow("Quiet") { spec in
                        Button(action: {}) {
                            HStack(spacing: 8) {
                                Image(systemName: "trash")
                                    .font(ReedTheme.Fonts.bodyMedium)
                                Text("Dismiss (Esc)")
                            }
                        }
                        .buttonStyle(ReedQuietButtonStyle())
                        .modifier(ForcedStateModifier(state: spec.state))
                    }
                    rowDivider
                    controlRow("Toggle Chip (Off)") { spec in
                        Button(action: {}) {
                            HStack(spacing: 8) {
                                Image(systemName: "sparkles")
                                    .font(ReedTheme.Fonts.bodyMedium)
                                Text("Why")
                            }
                        }
                        .buttonStyle(ReedToggleChipButtonStyle(isOn: false))
                        .modifier(ForcedStateModifier(state: spec.state))
                    }
                    rowDivider
                    controlRow("Toggle Chip (On)") { spec in
                        Button(action: {}) {
                            HStack(spacing: 8) {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(ReedTheme.Fonts.bodyMedium)
                                    .foregroundStyle(
                                        spec.state.contains(.disabled) ? ReedTheme.tertiaryInk : ReedTheme.accent
                                    )
                                Text("kawe → kawę")
                            }
                        }
                        .buttonStyle(ReedToggleChipButtonStyle(isOn: true))
                        .modifier(ForcedStateModifier(state: spec.state))
                    }
                    rowDivider
                    controlRow("Nav Pill") { spec in
                        navPillSample(state: spec.state)
                    }
                    rowDivider
                    controlRow("Sidebar Row (Idle)", verticalPadding: 6) { spec in
                        sidebarRowSample(title: "Coaching", symbol: "sparkles", selected: false, state: spec.state)
                    }
                    rowDivider
                    controlRow("Sidebar Row (Active)", verticalPadding: 6) { spec in
                        sidebarRowSample(title: "Insights", symbol: "chart.bar", selected: true, state: spec.state)
                    }
                    rowDivider
                    controlRow("Archive Row (Active)", verticalPadding: 8) { spec in
                        archiveRowSample(state: spec.state)
                    }
                    rowDivider
                    controlRow("Time Range") { spec in
                        segmentedSample(state: spec.state)
                    }
                    rowDivider
                    controlRow("Text Field") { spec in
                        ReedSearchField(text: .constant(""), placeholder: "Search history")
                            .modifier(ForcedStateModifier(state: spec.state))
                    }
                }
                .padding(16)
            }
        }
        .padding(24)
        .frame(width: 1400, height: 860, alignment: .topLeading)
        .background(ReedTheme.canvas)
    }

    private var headerRow: some View {
        HStack(spacing: columnSpacing) {
            Text("Control")
                .font(ReedTheme.Fonts.sidebarSection)
                .foregroundStyle(ReedTheme.secondaryInk)
                .frame(width: labelColumnWidth, alignment: .leading)
            ForEach(ControlStateSpec.all) { spec in
                Text(spec.title)
                    .font(ReedTheme.Fonts.sidebarSection)
                    .foregroundStyle(ReedTheme.secondaryInk)
                    .frame(width: stateColumnWidth, alignment: .leading)
            }
        }
        .padding(.bottom, 8)
    }

    private func controlRow<Cell: View>(
        _ title: String,
        verticalPadding: CGFloat = 10,
        @ViewBuilder cell: @escaping (ControlStateSpec) -> Cell
    ) -> some View {
        HStack(alignment: .center, spacing: columnSpacing) {
            Text(title)
                .font(ReedTheme.Fonts.captionMedium)
                .foregroundStyle(ReedTheme.secondaryInk)
                .frame(width: labelColumnWidth, alignment: .leading)
            ForEach(ControlStateSpec.all) { spec in
                cell(spec)
                    .frame(width: stateColumnWidth, alignment: .leading)
            }
        }
        .padding(.vertical, verticalPadding)
    }

    private func navPillSample(state: ReedControlVisualState) -> some View {
        let rightState: ReedControlVisualState = state.contains(.disabled) ? [.disabled] : []
        return HStack(spacing: 0) {
            Button(action: {}) {
                Image(systemName: "chevron.left")
                    .font(ReedTheme.Fonts.bodyMedium)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .buttonStyle(ReedNavigationButtonStyle())
            .modifier(ForcedStateModifier(state: state))
            Rectangle()
                .fill(ReedTheme.border)
                .frame(width: ReedTheme.Stroke.ui, height: 16)
            Button(action: {}) {
                Image(systemName: "chevron.right")
                    .font(ReedTheme.Fonts.bodyMedium)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .buttonStyle(ReedNavigationButtonStyle())
            .modifier(ForcedStateModifier(state: rightState))
        }
        .frame(width: 80, height: 32)
        .background(
            RoundedRectangle(cornerRadius: ReedTheme.Radius.control, style: .continuous)
                .fill(ReedTheme.panel)
        )
        .overlay(
            RoundedRectangle(cornerRadius: ReedTheme.Radius.control, style: .continuous)
                .stroke(ReedTheme.border, lineWidth: ReedTheme.Stroke.ui)
        )
    }

    private func sidebarRowSample(
        title: String,
        symbol: String,
        selected: Bool,
        state: ReedControlVisualState
    ) -> some View {
        Button(action: {}) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(ReedTheme.Fonts.iconTile)
                    .symbolVariant(.fill)
                    .frame(width: ReedTheme.Layout.iconColumn, alignment: .leading)
                Text(title)
                    .font(selected ? ReedTheme.Fonts.sidebarItemSelected : ReedTheme.Fonts.sidebarItem)
                Spacer(minLength: 0)
            }
        }
        .buttonStyle(ReedRowButtonStyle(kind: .sidebar, selected: selected))
        .modifier(ForcedStateModifier(state: state))
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .frame(width: stateColumnWidth)
        .background(
            RoundedRectangle(cornerRadius: ReedTheme.Radius.control, style: .continuous)
                .fill(ReedTheme.sidebar)
        )
    }

    private func archiveRowSample(state: ReedControlVisualState) -> some View {
        let disabled = state.contains(.disabled)
        return Button(action: {}) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(ReedTheme.Fonts.bodyMedium)
                    .foregroundStyle(disabled ? ReedTheme.tertiaryInk : ReedTheme.accent)
                    .frame(width: 16)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Dec 23")
                        .font(ReedTheme.Fonts.rowTitleMedium)
                        .foregroundStyle(disabled ? ReedTheme.tertiaryInk : ReedTheme.ink)
                        .lineLimit(1)
                    Text("On demand")
                        .font(ReedTheme.Fonts.caption)
                        .foregroundStyle(disabled ? ReedTheme.tertiaryInk : ReedTheme.secondaryInk)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Text("13 fixes")
                    .font(ReedTheme.Fonts.captionDigit)
                    .foregroundStyle(disabled ? ReedTheme.tertiaryInk : ReedTheme.secondaryInk)
                    .lineLimit(1)
                Image(systemName: "checkmark")
                    .font(ReedTheme.Fonts.bodyMedium)
                    .foregroundStyle(disabled ? ReedTheme.tertiaryInk : ReedTheme.accent)
                    .frame(width: 16, alignment: .center)
            }
        }
        .buttonStyle(ReedRowButtonStyle(kind: .archive, selected: true))
        .modifier(ForcedStateModifier(state: state))
    }

    private func segmentedSample(state: ReedControlVisualState) -> some View {
        let selectedState: ReedControlVisualState =
            state.contains(.hovered) ? [] : state
        let unselectedState: ReedControlVisualState =
            state.contains(.disabled) ? [.disabled] : (state.contains(.hovered) ? [.hovered] : [])
        return HStack(spacing: 4) {
            Button("7 days") {}
                .buttonStyle(ReedSegmentButtonStyle(isSelected: true))
                .modifier(ForcedStateModifier(state: selectedState))
            Button("30 days") {}
                .buttonStyle(ReedSegmentButtonStyle(isSelected: false))
                .modifier(ForcedStateModifier(state: unselectedState))
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: ReedTheme.Radius.control, style: .continuous)
                .fill(ReedTheme.segmentTrack)
        )
        .fixedSize()
    }

    private var rowDivider: some View {
        Rectangle()
            .fill(ReedTheme.border)
            .frame(height: ReedTheme.Stroke.ui)
    }
}

private struct ForcedStateModifier: ViewModifier {
    let state: ReedControlVisualState

    func body(content: Content) -> some View {
        content
            .disabled(state.contains(.disabled))
            .environment(\.reedForcedControlState, state)
    }
}
