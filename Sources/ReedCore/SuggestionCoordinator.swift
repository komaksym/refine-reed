import Foundation

/// Strict pre-write contract for replacing a field while preserving surrounding text.
public struct TextReplacement: Equatable, Sendable {
    public let fieldID: String
    public let appBundleID: String
    public let expectedText: String
    public let expectedSelection: NSRange
    public let expectedSentence: String?
    public let sentenceRange: NSRange?
    public let newText: String
    public let selection: NSRange
    public let edits: [SelectiveEdit]

    public init(
        fieldID: String,
        appBundleID: String,
        expectedText: String,
        expectedSelection: NSRange,
        expectedSentence: String? = nil,
        sentenceRange: NSRange? = nil,
        newText: String,
        selection: NSRange,
        edits: [SelectiveEdit] = []
    ) {
        self.fieldID = fieldID
        self.appBundleID = appBundleID
        self.expectedText = expectedText
        self.expectedSelection = expectedSelection
        self.expectedSentence = expectedSentence
        self.sentenceRange = sentenceRange
        self.newText = newText
        self.selection = selection
        self.edits = edits
    }
}

/// Boundary between the coordinator and a real editable field (AX) or an NSTextView fixture.
@MainActor
public protocol TextEditingSurface: AnyObject {
    func currentSnapshot() -> FieldSnapshot?
    func captureCurrentSnapshot() -> FieldSnapshot?
    @discardableResult
    func replaceText(with newText: String, selection: NSRange) -> Bool
    @discardableResult
    func replaceText(_ replacement: TextReplacement) -> Bool
}

extension TextEditingSurface {
    /// Live frontmost-field read used by an explicit on-demand check.
    public func captureCurrentSnapshot() -> FieldSnapshot? {
        currentSnapshot()
    }

    @discardableResult
    public func replaceText(_ replacement: TextReplacement) -> Bool {
        guard let live = currentSnapshot(),
            live.fieldID == replacement.fieldID,
            live.appBundleID == replacement.appBundleID,
            live.text == replacement.expectedText,
            live.selection == replacement.expectedSelection
        else {
            return false
        }
        return replaceText(with: replacement.newText, selection: replacement.selection)
    }
}

/// Drives the typed state machine for on-demand checks, selective apply, and history.
@MainActor
public final class SuggestionCoordinator {
    public private(set) var machine = WatcherStateMachine()
    public private(set) var enabledEditIDs: Set<Int> = []
    public var onStateChange: ((WatcherPhase) -> Void)?
    public var onSuggestionApplied: ((AppliedSuggestion) -> Void)?

    public var cleanDismissNanoseconds: UInt64

    private let client: any SuggestionCompleting
    private let configProvider: () -> AppConfig
    private let apiKeyProvider: () throws -> String?
    private let surface: any TextEditingSurface
    private let history: HistoryStore
    private let now: () -> Date
    private var requestTask: Task<Void, Never>?
    private var cleanTask: Task<Void, Never>?
    private var noticeTask: Task<Void, Never>?
    private var lastSuggestionRevision: Int?

    public init(
        client: any SuggestionCompleting,
        configProvider: @escaping () -> AppConfig,
        apiKeyProvider: @escaping () throws -> String?,
        surface: any TextEditingSurface,
        history: HistoryStore,
        now: @escaping () -> Date = Date.init,
        cleanDismissNanoseconds: UInt64 = 1_200_000_000
    ) {
        self.client = client
        self.configProvider = configProvider
        self.apiKeyProvider = apiKeyProvider
        self.surface = surface
        self.history = history
        self.now = now
        self.cleanDismissNanoseconds = cleanDismissNanoseconds
    }

    public var phase: WatcherPhase { machine.phase }
    public var activeSnapshot: FieldSnapshot? { machine.active }
    public var currentSuggestion: Suggestion? { machine.phase.suggestion }
    public var lastSuppression: SuppressionReason? { machine.lastSuppression }

    public var previewEdits: [SelectiveEdit] {
        guard let suggestion = currentSuggestion else { return [] }
        return suggestion.edits.filter { enabledEditIDs.contains($0.id) }
    }

    public var previewText: String? {
        guard let suggestion = currentSuggestion else { return nil }
        return TextDiff.apply(edits: previewEdits, to: suggestion.original)
    }

    public var previewSegments: [DiffSegment] {
        guard let suggestion = currentSuggestion else { return [] }
        return TextDiff.segments(original: suggestion.original, edits: previewEdits)
    }

    public var canApply: Bool {
        currentSuggestion != nil && !enabledEditIDs.isEmpty
    }

    /// Explicit on-demand check: toggles an active card off, otherwise reads the live focused field.
    public func triggerCheck() {
        guard machine.phase == .idle else {
            dispatch(.dismissed)
            return
        }
        guard let snapshot = surface.captureCurrentSnapshot() else { return }
        dispatch(.checkRequested(snapshot))
    }

    public func fieldChanged(_ snapshot: FieldSnapshot) {
        dispatch(.fieldChanged(snapshot))
    }

    public func selectionChanged(_ range: NSRange) {
        dispatch(.selectionChanged(range))
    }

    public func focusLost() {
        dispatch(.focusLost)
    }

    public func dismiss() {
        dispatch(.dismissed)
    }

    public func dismissError() {
        dispatch(.errorDismissed)
    }

    public func toggleEdit(id: Int) {
        guard currentSuggestion != nil else { return }
        if enabledEditIDs.contains(id) {
            enabledEditIDs.remove(id)
        } else {
            enabledEditIDs.insert(id)
        }
        onStateChange?(machine.phase)
    }

    public func acceptSuggestion() {
        guard case .suggesting = machine.phase else { return }
        guard let live = surface.currentSnapshot() else {
            dispatch(
                .applyRequested(
                    editIDs: enabledEditIDs,
                    liveFieldID: "",
                    liveText: "",
                    liveSelection: NSRange(location: NSNotFound, length: 0)
                )
            )
            return
        }
        dispatch(
            .applyRequested(
                editIDs: enabledEditIDs,
                liveFieldID: live.fieldID,
                liveText: live.text,
                liveSelection: live.selection
            )
        )
    }

    /// Re-runs the last active field after an error, used by the error card's Retry action.
    public func retryLastCheck() {
        guard case .error = machine.phase, let active = machine.active else { return }
        dispatch(.dismissed)
        dispatch(.checkRequested(active))
    }

    @discardableResult
    public func dispatch(_ event: WatcherEvent) -> [WatcherEffect] {
        let previousPhase = machine.phase
        let previousRevision = machine.revision
        let activeSnapshot = machine.active
        machine.languageMode = configProvider().languageMode
        let effects = machine.handle(event)

        if let suggestion = machine.phase.suggestion {
            if lastSuggestionRevision != suggestion.revision || previousRevision != machine.revision {
                enabledEditIDs = Set(suggestion.edits.map(\.id))
                lastSuggestionRevision = suggestion.revision
            }
        } else {
            lastSuggestionRevision = nil
            enabledEditIDs = []
        }

        recordActivityIfNeeded(event: event, previousPhase: previousPhase, snapshot: activeSnapshot)
        apply(effects)
        onStateChange?(machine.phase)
        return effects
    }

    private func recordActivityIfNeeded(
        event: WatcherEvent,
        previousPhase: WatcherPhase,
        snapshot: FieldSnapshot?
    ) {
        let language = snapshot?.language ?? .polish
        switch event {
        case .dismissed where previousPhase.suggestion != nil:
            recordActivity(.suggestionsDismissed, count: 1, language: language)
        case .reply(_, _, let outcome):
            guard case .checking = previousPhase, machine.phase != .checking else { return }
            switch outcome {
            case .suggestion, .unchanged:
                guard let snapshot else { return }
                recordActivity(.sentencesChecked, count: 1, language: language)
                let words = WordCounter.count(in: snapshot.sentenceText)
                if words > 0 {
                    recordActivity(.wordsChecked, count: words, language: language)
                }
            case .failure:
                break
            }
        default:
            break
        }
    }

    private func recordActivity(_ metric: ActivityMetric, count: Int, language: ProofreadingLanguage) {
        try? history.recordActivity(metric, count: count, language: language, at: now())
    }

    private func apply(_ effects: [WatcherEffect]) {
        for effect in effects {
            switch effect {
            case .cancelPending:
                requestTask?.cancel()
                requestTask = nil
                cleanTask?.cancel()
                cleanTask = nil
                noticeTask?.cancel()
                noticeTask = nil

            case .scheduleCleanDismiss(let revision):
                cleanTask?.cancel()
                let nanoseconds = cleanDismissNanoseconds
                cleanTask = Task { @MainActor [weak self] in
                    do {
                        try await Task.sleep(nanoseconds: nanoseconds)
                    } catch {
                        return
                    }
                    guard let self, !Task.isCancelled else { return }
                    self.dispatch(.cleanElapsed(revision: revision))
                }

            case .scheduleNoticeDismiss(let revision):
                noticeTask?.cancel()
                let nanoseconds = cleanDismissNanoseconds
                noticeTask = Task { @MainActor [weak self] in
                    do {
                        try await Task.sleep(nanoseconds: nanoseconds)
                    } catch {
                        return
                    }
                    guard let self, !Task.isCancelled else { return }
                    self.dispatch(.noticeElapsed(revision: revision))
                }

            case .requestSuggestion(let revision, let snapshot):
                requestTask?.cancel()
                requestTask = Task { @MainActor [weak self] in
                    guard let self else { return }
                    let config = self.configProvider()
                    let key: String
                    do {
                        guard let value = try self.apiKeyProvider(), !value.isEmpty else {
                            throw WatcherError.missingAPIKey
                        }
                        key = value
                    } catch let error as WatcherError {
                        if Task.isCancelled { return }
                        self.dispatch(
                            .reply(revision: revision, selection: snapshot.selection, outcome: .failure(error))
                        )
                        return
                    } catch let error as SecretStoreError {
                        if Task.isCancelled { return }
                        self.dispatch(
                            .reply(
                                revision: revision,
                                selection: snapshot.selection,
                                outcome: .failure(.secretStorage(error.message))
                            )
                        )
                        return
                    } catch {
                        if Task.isCancelled { return }
                        self.dispatch(
                            .reply(
                                revision: revision,
                                selection: snapshot.selection,
                                outcome: .failure(
                                    .secretStorage("Could not read the saved API key.")
                                )
                            )
                        )
                        return
                    }
                    guard !Task.isCancelled else { return }

                    do {
                        let payload = try await self.client.suggest(
                            config: config,
                            apiKey: key,
                            text: snapshot.sentenceText,
                            language: snapshot.language
                        )
                        if Task.isCancelled { return }
                        let outcome: SuggestionOutcome = payload.map { .suggestion($0) } ?? .unchanged
                        self.dispatch(
                            .reply(revision: revision, selection: snapshot.selection, outcome: outcome)
                        )
                    } catch is CancellationError {
                        return
                    } catch let error as WatcherError {
                        self.dispatch(
                            .reply(revision: revision, selection: snapshot.selection, outcome: .failure(error))
                        )
                    } catch {
                        self.dispatch(
                            .reply(
                                revision: revision,
                                selection: snapshot.selection,
                                outcome: .failure(.network("Request failed."))
                            )
                        )
                    }
                }

            case .apply(let applied):
                let replacement = TextReplacement(
                    fieldID: applied.field.fieldID,
                    appBundleID: applied.field.appBundleID,
                    expectedText: applied.field.text,
                    expectedSelection: applied.field.selection,
                    expectedSentence: applied.original,
                    sentenceRange: applied.sentenceRange,
                    newText: applied.newText,
                    selection: applied.selection,
                    edits: applied.edits
                )
                let replaced = surface.replaceText(replacement)
                if replaced {
                    do {
                        try history.recordAccepted(
                            original: applied.original,
                            suggestion: applied.suggestedText,
                            explanation: applied.explanation,
                            category: applied.category,
                            edits: applied.edits,
                            appBundleID: applied.field.appBundleID,
                            language: applied.language,
                            at: now()
                        )
                    } catch {
                        // Text replacement already succeeded; never block the writer for a history error.
                    }
                    dispatch(.applied(newText: applied.newText, newSelection: applied.selection))
                    onSuggestionApplied?(applied)
                } else {
                    dispatch(.applyFailed)
                }
            }
        }
    }
}
