import Foundation

public struct FieldSnapshot: Equatable, Sendable {
    public let fieldID: String
    public let appBundleID: String
    public let text: String
    public let selection: NSRange
    public let fieldFrame: CGRect?
    public let caretRect: CGRect?

    public init(
        fieldID: String,
        appBundleID: String,
        text: String,
        selection: NSRange,
        fieldFrame: CGRect? = nil,
        caretRect: CGRect? = nil
    ) {
        self.fieldID = fieldID
        self.appBundleID = appBundleID
        self.text = text
        self.selection = selection
        self.fieldFrame = fieldFrame
        self.caretRect = caretRect
    }

    public func with(text: String? = nil, selection: NSRange? = nil) -> FieldSnapshot {
        FieldSnapshot(
            fieldID: fieldID,
            appBundleID: appBundleID,
            text: text ?? self.text,
            selection: selection ?? self.selection,
            fieldFrame: fieldFrame,
            caretRect: caretRect
        )
    }

    public static func == (lhs: FieldSnapshot, rhs: FieldSnapshot) -> Bool {
        guard lhs.fieldID == rhs.fieldID,
            lhs.appBundleID == rhs.appBundleID,
            lhs.text == rhs.text,
            lhs.selection == rhs.selection
        else { return false }
        return rectsEqual(lhs.fieldFrame, rhs.fieldFrame) && rectsEqual(lhs.caretRect, rhs.caretRect)
    }

    private static func rectsEqual(_ lhs: CGRect?, _ rhs: CGRect?) -> Bool {
        switch (lhs, rhs) {
        case (nil, nil):
            return true
        case (.some(let a), .some(let b)):
            return a.origin.x == b.origin.x
                && a.origin.y == b.origin.y
                && a.size.width == b.size.width
                && a.size.height == b.size.height
        default:
            return false
        }
    }
}

public struct SuggestionPayload: Equatable, Sendable {
    public let suggestion: String
    public let explanation: String
    public let category: MistakeCategory?

    public init(suggestion: String, explanation: String, category: MistakeCategory? = nil) {
        self.suggestion = suggestion
        self.explanation = explanation
        self.category = category
    }
}

public enum SuggestionOutcome: Equatable, Sendable {
    case suggestion(SuggestionPayload)
    case unchanged
    case failure(WatcherError)
}

public enum WatcherError: Error, Equatable, Sendable {
    case missingAPIKey
    case invalidConfiguration(String)
    case network(String)
    case http(status: Int, message: String)
    case rateLimited(retryAfter: Int?)
    case invalidResponse(String)
    case timeout
    case applyFailed
    case unknown(String)

    public var message: String {
        switch self {
        case .missingAPIKey:
            return "Add your OpenRouter API key in Settings to check Polish text."
        case .invalidConfiguration(let reason):
            return reason.isEmpty ? "Check the model configuration in Settings." : reason
        case .network(let detail):
            return "Could not reach OpenRouter. \(detail)"
        case .http(let status, let message):
            if message.isEmpty {
                return "OpenRouter returned HTTP \(status)."
            }
            return message
        case .rateLimited(let retryAfter):
            if let retryAfter {
                return "OpenRouter rate limit reached. Try again in \(retryAfter)s."
            }
            return "OpenRouter rate limit reached. Try again in a moment."
        case .invalidResponse(let detail):
            return "The model reply could not be read. \(detail)"
        case .timeout:
            return "The check timed out. Try again when you pause typing."
        case .applyFailed:
            return "Could not replace the text in the active field."
        case .unknown(let detail):
            return detail
        }
    }

    public var isRetryable: Bool {
        switch self {
        case .network, .timeout, .rateLimited, .invalidResponse, .unknown:
            return true
        case .http(let status, _):
            return status >= 500 || status == 408
        case .missingAPIKey, .invalidConfiguration, .applyFailed:
            return false
        }
    }
}

public struct Suggestion: Equatable, Sendable {
    public let original: String
    public let suggested: String
    public let explanation: String
    public let category: MistakeCategory
    public let edits: [SelectiveEdit]
    public let selection: NSRange
    public let revision: Int

    public init(
        original: String,
        suggested: String,
        explanation: String,
        category: MistakeCategory,
        edits: [SelectiveEdit],
        selection: NSRange,
        revision: Int
    ) {
        self.original = original
        self.suggested = suggested
        self.explanation = explanation
        self.category = category
        self.edits = edits
        self.selection = selection
        self.revision = revision
    }
}

public struct AppliedSuggestion: Equatable, Sendable {
    public let original: String
    public let newText: String
    public let selection: NSRange
    public let edits: [SelectiveEdit]
    public let category: MistakeCategory
    public let explanation: String
    public let fullSuggested: String
    public let field: FieldSnapshot

    public init(
        original: String,
        newText: String,
        selection: NSRange,
        edits: [SelectiveEdit],
        category: MistakeCategory,
        explanation: String,
        fullSuggested: String,
        field: FieldSnapshot
    ) {
        self.original = original
        self.newText = newText
        self.selection = selection
        self.edits = edits
        self.category = category
        self.explanation = explanation
        self.fullSuggested = fullSuggested
        self.field = field
    }
}

public enum WatcherPhase: Equatable, Sendable {
    case idle
    case debouncing
    case checking
    case suggesting(Suggestion)
    case error(WatcherError)

    public var suggestion: Suggestion? {
        if case .suggesting(let suggestion) = self { return suggestion }
        return nil
    }

    public var error: WatcherError? {
        if case .error(let error) = self { return error }
        return nil
    }
}

public enum WatcherEffect: Equatable, Sendable {
    case cancelPending
    case scheduleDebounce(revision: Int, snapshot: FieldSnapshot)
    case requestSuggestion(revision: Int, snapshot: FieldSnapshot)
    case apply(AppliedSuggestion)
}

public enum WatcherEvent: Equatable, Sendable {
    case fieldChanged(FieldSnapshot)
    case selectionChanged(NSRange)
    case debounceElapsed(revision: Int)
    case reply(revision: Int, selection: NSRange, outcome: SuggestionOutcome)
    case applyRequested(
        editIDs: Set<Int>?,
        liveFieldID: String,
        liveText: String,
        liveSelection: NSRange
    )
    case applied(newText: String, newSelection: NSRange)
    case applyFailed
    case dismissed
    case focusLost
    case errorDismissed
}

/// Pure typed state machine for the Typing Watcher.
/// Every asynchronous action is tied to a revision and selection so stale work cannot surface.
public struct WatcherStateMachine: Sendable {
    public private(set) var phase: WatcherPhase = .idle
    public private(set) var active: FieldSnapshot?
    public private(set) var revision: Int = 0
    private var suppressedText: String?
    private var suppressedFieldID: String?

    public init() {}

    @discardableResult
    public mutating func handle(_ event: WatcherEvent) -> [WatcherEffect] {
        switch event {
        case .fieldChanged(let snapshot):
            return handleFieldChanged(snapshot)
        case .selectionChanged(let range):
            return handleSelectionChanged(range)
        case .debounceElapsed(let revision):
            return handleDebounceElapsed(revision)
        case .reply(let revision, let selection, let outcome):
            return handleReply(revision: revision, selection: selection, outcome: outcome)
        case .applyRequested(let editIDs, let liveFieldID, let liveText, let liveSelection):
            return handleApplyRequested(
                editIDs: editIDs,
                liveFieldID: liveFieldID,
                liveText: liveText,
                liveSelection: liveSelection
            )
        case .applied(let newText, let newSelection):
            return handleApplied(newText: newText, newSelection: newSelection)
        case .applyFailed:
            phase = .error(.applyFailed)
            active = nil
            revision += 1
            return [.cancelPending]
        case .dismissed, .errorDismissed:
            guard phase != .idle else { return [] }
            phase = .idle
            revision += 1
            return [.cancelPending]
        case .focusLost:
            active = nil
            suppressedText = nil
            suppressedFieldID = nil
            phase = .idle
            revision += 1
            return [.cancelPending]
        }
    }

    private mutating func handleFieldChanged(_ snapshot: FieldSnapshot) -> [WatcherEffect] {
        if let current = active,
            let suppressed = suppressedText,
            snapshot.fieldID == suppressedFieldID,
            snapshot.text == suppressed
        {
            suppressedText = nil
            suppressedFieldID = nil
            self.active = snapshot
            if snapshot == current {
                return []
            }
            phase = .idle
            revision += 1
            return []
        }

        if let current = active, snapshot == current {
            return []
        }

        suppressedText = nil
        suppressedFieldID = nil
        revision += 1
        active = snapshot

        switch LanguageGate.evaluate(snapshot.text) {
        case .suppress:
            phase = .idle
            return [.cancelPending]
        case .allow:
            phase = .debouncing
            return [
                .cancelPending,
                .scheduleDebounce(revision: revision, snapshot: snapshot),
            ]
        }
    }

    private mutating func handleSelectionChanged(_ range: NSRange) -> [WatcherEffect] {
        guard let active else { return [] }
        guard active.selection != range else { return [] }
        self.active = active.with(selection: range)
        revision += 1
        guard phase != .idle else { return [] }
        phase = .idle
        return [.cancelPending]
    }

    private mutating func handleDebounceElapsed(_ revision: Int) -> [WatcherEffect] {
        guard revision == self.revision, phase == .debouncing, let active else { return [] }
        phase = .checking
        return [.requestSuggestion(revision: revision, snapshot: active)]
    }

    private mutating func handleReply(
        revision: Int,
        selection: NSRange,
        outcome: SuggestionOutcome
    ) -> [WatcherEffect] {
        guard revision == self.revision,
            case .checking = phase,
            let active,
            active.selection == selection
        else {
            return []
        }

        switch outcome {
        case .unchanged:
            phase = .idle
            return []
        case .failure(let error):
            phase = .error(error)
            return []
        case .suggestion(let payload):
            let original = active.text
            let suggested = payload.suggestion
            let trimmedSuggestion = suggested.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmedSuggestion.isEmpty
                || trimmedSuggestion == original.trimmingCharacters(in: .whitespacesAndNewlines)
            {
                phase = .idle
                return []
            }
            let edits = TextDiff.edits(original: original, suggestion: suggested)
            if edits.isEmpty {
                phase = .idle
                return []
            }
            let category = MistakeCategory.classify(
                original: original,
                suggestion: suggested,
                modelCategory: payload.category,
                edits: edits
            )
            let explanation = payload.explanation.trimmingCharacters(in: .whitespacesAndNewlines)
            let suggestion = Suggestion(
                original: original,
                suggested: suggested,
                explanation: explanation.isEmpty ? "Natural, neutral Polish." : explanation,
                category: category,
                edits: edits,
                selection: active.selection,
                revision: revision
            )
            phase = .suggesting(suggestion)
            return []
        }
    }

    private mutating func handleApplyRequested(
        editIDs: Set<Int>?,
        liveFieldID: String,
        liveText: String,
        liveSelection: NSRange
    ) -> [WatcherEffect] {
        guard case .suggesting(let suggestion) = phase,
            let current = active,
            liveFieldID == current.fieldID,
            liveText == current.text,
            liveSelection == current.selection,
            liveSelection == suggestion.selection
        else {
            self.active = nil
            phase = .idle
            revision += 1
            return [.cancelPending]
        }

        let selectedEdits: [SelectiveEdit]
        if let editIDs {
            selectedEdits = suggestion.edits.filter { editIDs.contains($0.id) }
            if selectedEdits.isEmpty { return [] }
        } else {
            selectedEdits = suggestion.edits
        }

        guard
            let change = TextDiff.applyChange(
                edits: selectedEdits,
                to: suggestion.original,
                selection: suggestion.selection
            )
        else {
            active = nil
            phase = .idle
            revision += 1
            return [.cancelPending]
        }

        phase = .idle
        let applied = AppliedSuggestion(
            original: suggestion.original,
            newText: change.text,
            selection: change.selection,
            edits: selectedEdits,
            category: suggestion.category,
            explanation: suggestion.explanation,
            fullSuggested: suggestion.suggested,
            field: current
        )
        return [.apply(applied)]
    }

    private mutating func handleApplied(newText: String, newSelection: NSRange) -> [WatcherEffect] {
        guard let active else { return [] }
        let updated = active.with(text: newText, selection: newSelection)
        self.active = updated
        suppressedText = newText
        suppressedFieldID = updated.fieldID
        phase = .idle
        return []
    }
}
