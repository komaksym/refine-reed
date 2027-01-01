import Foundation

public struct FieldSnapshot: Equatable, Sendable {
    public let fieldID: String
    public let appBundleID: String
    public let text: String
    public let selection: NSRange
    public let fieldFrame: CGRect?
    public let caretRect: CGRect?
    /// UTF-16 range of the edited sentence in `text`, when already known by the watcher.
    public let sentenceRange: NSRange?
    public let language: ProofreadingLanguage

    public init(
        fieldID: String,
        appBundleID: String,
        text: String,
        selection: NSRange,
        fieldFrame: CGRect? = nil,
        caretRect: CGRect? = nil,
        sentenceRange: NSRange? = nil,
        language: ProofreadingLanguage = .polish
    ) {
        self.fieldID = fieldID
        self.appBundleID = appBundleID
        self.text = text
        self.selection = selection
        self.fieldFrame = fieldFrame
        self.caretRect = caretRect
        self.sentenceRange = sentenceRange
        self.language = language
    }

    public func with(text: String? = nil, selection: NSRange? = nil) -> FieldSnapshot {
        let newText = text ?? self.text
        let newSelection = selection ?? self.selection
        let preserveSentence = newText == self.text && newSelection == self.selection
        return FieldSnapshot(
            fieldID: fieldID,
            appBundleID: appBundleID,
            text: newText,
            selection: newSelection,
            fieldFrame: fieldFrame,
            caretRect: caretRect,
            sentenceRange: preserveSentence ? sentenceRange : nil,
            language: language
        )
    }

    public func withSentenceRange(_ range: NSRange?) -> FieldSnapshot {
        FieldSnapshot(
            fieldID: fieldID,
            appBundleID: appBundleID,
            text: text,
            selection: selection,
            fieldFrame: fieldFrame,
            caretRect: caretRect,
            sentenceRange: range,
            language: language
        )
    }

    public func withLanguage(_ language: ProofreadingLanguage) -> FieldSnapshot {
        FieldSnapshot(
            fieldID: fieldID,
            appBundleID: appBundleID,
            text: text,
            selection: selection,
            fieldFrame: fieldFrame,
            caretRect: caretRect,
            sentenceRange: sentenceRange,
            language: language
        )
    }

    /// Sentence text selected by `sentenceRange`, or the whole field when no range is set.
    public var sentenceText: String {
        let ns = text as NSString
        guard let range = sentenceRange, range.location != NSNotFound, range.location >= 0, range.length >= 0,
            range.location <= ns.length, range.length <= ns.length - range.location
        else {
            return text
        }
        return ns.substring(with: range)
    }

    public static func == (lhs: FieldSnapshot, rhs: FieldSnapshot) -> Bool {
        guard lhs.fieldID == rhs.fieldID,
            lhs.appBundleID == rhs.appBundleID,
            lhs.text == rhs.text,
            lhs.selection == rhs.selection,
            lhs.language == rhs.language
        else { return false }
        if let left = lhs.sentenceRange, let right = rhs.sentenceRange, left != right {
            return false
        }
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
    case secretStorage(String)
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
            return "Add your OpenRouter API key in Settings to check Polish or English text."
        case .secretStorage(let detail):
            return detail.isEmpty ? "Could not read the saved API key." : detail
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
        case .missingAPIKey, .secretStorage, .invalidConfiguration, .applyFailed:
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
    /// UTF-16 range of `original` inside the full field text.
    public let sentenceRange: NSRange
    /// Full field text at reply time, used to verify context before applying.
    public let fieldText: String?
    public let language: ProofreadingLanguage

    public var sentenceOffset: Int { sentenceRange.location }

    public init(
        original: String,
        suggested: String,
        explanation: String,
        category: MistakeCategory,
        edits: [SelectiveEdit],
        selection: NSRange,
        revision: Int,
        sentenceRange: NSRange? = nil,
        fieldText: String? = nil,
        language: ProofreadingLanguage = .polish
    ) {
        self.original = original
        self.suggested = suggested
        self.explanation = explanation
        self.category = category
        self.edits = edits
        self.selection = selection
        self.revision = revision
        self.sentenceRange = sentenceRange ?? NSRange(location: 0, length: original.utf16.count)
        self.fieldText = fieldText
        self.language = language
    }
}

public struct AppliedSuggestion: Equatable, Sendable {
    public let original: String
    /// Full replacement field text, preserving text outside the edited sentence.
    public let newText: String
    /// Replacement sentence text for history and local records.
    public let suggestedText: String
    public let selection: NSRange
    public let edits: [SelectiveEdit]
    public let category: MistakeCategory
    public let explanation: String
    public let fullSuggested: String
    public let field: FieldSnapshot
    public let sentenceRange: NSRange
    public let language: ProofreadingLanguage

    public init(
        original: String,
        newText: String,
        selection: NSRange,
        edits: [SelectiveEdit],
        category: MistakeCategory,
        explanation: String,
        fullSuggested: String,
        field: FieldSnapshot,
        suggestedText: String? = nil,
        sentenceRange: NSRange? = nil,
        language: ProofreadingLanguage = .polish
    ) {
        self.original = original
        self.newText = newText
        self.suggestedText = suggestedText ?? newText
        self.selection = selection
        self.edits = edits
        self.category = category
        self.explanation = explanation
        self.fullSuggested = fullSuggested
        self.field = field
        self.sentenceRange = sentenceRange ?? NSRange(location: 0, length: original.utf16.count)
        self.language = language
    }
}

extension SuppressionReason {
    public var noticeMessage: String {
        switch self {
        case .empty:
            return "Nothing to check"
        case .tooShort:
            return "Too short to check"
        case .tooLong:
            return "Too long to check"
        case .code:
            return "Skipped code"
        case .pureUkrainian, .noSupportedLanguage:
            return "Unsupported language"
        case .languageDisabled:
            return "Language disabled"
        }
    }
}

public enum WatcherPhase: Equatable, Sendable {
    case idle
    case notice(SuppressionReason)
    case checking
    case suggesting(Suggestion)
    case clean
    case error(WatcherError)

    public var suggestion: Suggestion? {
        if case .suggesting(let suggestion) = self { return suggestion }
        return nil
    }

    public var error: WatcherError? {
        if case .error(let error) = self { return error }
        return nil
    }

    public var suppressionNotice: SuppressionReason? {
        if case .notice(let reason) = self { return reason }
        return nil
    }

    /// True when a floating card should be on screen for this phase.
    public var showsCard: Bool {
        switch self {
        case .notice, .checking, .suggesting, .clean, .error:
            return true
        case .idle:
            return false
        }
    }
}

public enum WatcherEffect: Equatable, Sendable {
    case cancelPending
    case requestSuggestion(revision: Int, snapshot: FieldSnapshot)
    case scheduleCleanDismiss(revision: Int)
    case scheduleNoticeDismiss(revision: Int)
    case apply(AppliedSuggestion)
}

public enum WatcherEvent: Equatable, Sendable {
    case fieldChanged(FieldSnapshot)
    case selectionChanged(NSRange)
    case checkRequested(FieldSnapshot)
    case reply(revision: Int, selection: NSRange, outcome: SuggestionOutcome)
    case cleanElapsed(revision: Int)
    case noticeElapsed(revision: Int)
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

/// Pure typed state machine for on-demand proofreading.
/// Field edits and selection changes never schedule network work; only an explicit check does.
public struct WatcherStateMachine: Sendable {
    public private(set) var phase: WatcherPhase = .idle
    public private(set) var active: FieldSnapshot?
    public private(set) var revision: Int = 0
    public private(set) var lastSuppression: SuppressionReason?
    public var languageMode: ProofreadingLanguageMode

    public init(languageMode: ProofreadingLanguageMode = .auto) {
        self.languageMode = languageMode
    }

    @discardableResult
    public mutating func handle(_ event: WatcherEvent) -> [WatcherEffect] {
        switch event {
        case .fieldChanged(let snapshot):
            return handleFieldChanged(snapshot)
        case .selectionChanged(let range):
            return handleSelectionChanged(range)
        case .checkRequested(let snapshot):
            return handleCheckRequested(snapshot)
        case .reply(let revision, let selection, let outcome):
            return handleReply(revision: revision, selection: selection, outcome: outcome)
        case .cleanElapsed(let revision):
            return handleCleanElapsed(revision)
        case .noticeElapsed(let revision):
            return handleNoticeElapsed(revision)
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
            lastSuppression = nil
            phase = .idle
            revision += 1
            return [.cancelPending]
        }
    }

    private mutating func handleFieldChanged(_ snapshot: FieldSnapshot) -> [WatcherEffect] {
        if let current = active,
            current.fieldID == snapshot.fieldID,
            current.text == snapshot.text
        {
            // Caret or frame motion without a changed editable value never uploads and invalidates work.
            self.active = current.with(selection: snapshot.selection)
            if snapshot.selection == current.selection {
                return []
            }
            revision += 1
            guard phase != .idle else { return [] }
            phase = .idle
            return [.cancelPending]
        }

        if let current = active, snapshot == current {
            return []
        }

        let wasActive = phase != .idle
        lastSuppression = nil
        active = snapshot
        phase = .idle
        revision += 1
        return wasActive ? [.cancelPending] : []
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

    private mutating func handleCheckRequested(_ snapshot: FieldSnapshot) -> [WatcherEffect] {
        guard phase == .idle else { return [] }
        let excerpt = SentenceSegmenter.excerpt(
            in: snapshot.text,
            around: snapshot.selection,
            explicitRange: snapshot.sentenceRange
        )
        let resolved = snapshot.withSentenceRange(excerpt.range)
        switch LanguageGate.evaluate(excerpt.text, mode: languageMode) {
        case .suppress(let reason):
            lastSuppression = reason
            active = resolved
            revision += 1
            phase = .notice(reason)
            return [.scheduleNoticeDismiss(revision: revision)]
        case .allow(let language):
            lastSuppression = nil
            let checking = resolved.withLanguage(language)
            active = checking
            revision += 1
            phase = .checking
            return [.cancelPending, .requestSuggestion(revision: revision, snapshot: checking)]
        }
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
            phase = .clean
            return [.scheduleCleanDismiss(revision: revision)]
        case .failure(let error):
            phase = .error(error)
            return []
        case .suggestion(let payload):
            let excerpt = SentenceSegmenter.excerpt(
                in: active.text,
                around: active.selection,
                explicitRange: active.sentenceRange
            )
            let original = excerpt.text
            let suggested = FormattingPreserver.preserve(
                original: original,
                suggestion: payload.suggestion
            )
            let trimmedSuggestion = suggested.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmedSuggestion.isEmpty
                || trimmedSuggestion == original.trimmingCharacters(in: .whitespacesAndNewlines)
            {
                phase = .clean
                return [.scheduleCleanDismiss(revision: revision)]
            }
            let edits = TextDiff.edits(original: original, suggestion: suggested)
            if edits.isEmpty {
                phase = .clean
                return [.scheduleCleanDismiss(revision: revision)]
            }
            let category = MistakeCategory.classify(
                original: original,
                suggestion: suggested,
                modelCategory: payload.category,
                edits: edits,
                language: active.language
            )
            let explanation = payload.explanation.trimmingCharacters(in: .whitespacesAndNewlines)
            let fallbackExplanation = PromptBuilder.fallbackExplanation(for: active.language)
            let suggestion = Suggestion(
                original: original,
                suggested: suggested,
                explanation: explanation.isEmpty ? fallbackExplanation : explanation,
                category: category,
                edits: edits,
                selection: active.selection,
                revision: revision,
                sentenceRange: excerpt.range,
                fieldText: active.text,
                language: active.language
            )
            phase = .suggesting(suggestion)
            return []
        }
    }

    private mutating func handleCleanElapsed(_ revision: Int) -> [WatcherEffect] {
        guard revision == self.revision, phase == .clean else { return [] }
        phase = .idle
        return []
    }

    private mutating func handleNoticeElapsed(_ revision: Int) -> [WatcherEffect] {
        guard revision == self.revision, case .notice = phase else { return [] }
        phase = .idle
        return []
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

        let appliedCategory: MistakeCategory
        if selectedEdits.count == suggestion.edits.count {
            appliedCategory = suggestion.category
        } else {
            appliedCategory = MistakeCategory.classify(
                original: suggestion.original,
                suggestion: suggestion.suggested,
                modelCategory: nil,
                edits: selectedEdits,
                language: suggestion.language
            )
        }

        let fieldNS = current.text as NSString
        let sentenceRange = suggestion.sentenceRange
        guard sentenceRange.location != NSNotFound,
            sentenceRange.location >= 0,
            sentenceRange.length >= 0,
            sentenceRange.location <= fieldNS.length,
            sentenceRange.length <= fieldNS.length - sentenceRange.location
        else {
            active = nil
            phase = .idle
            revision += 1
            return [.cancelPending]
        }
        guard fieldNS.substring(with: sentenceRange) == suggestion.original else {
            active = nil
            phase = .idle
            revision += 1
            return [.cancelPending]
        }
        let localCaret = max(
            0,
            min(current.selection.location - sentenceRange.location, suggestion.original.utf16.count)
        )
        guard
            let change = TextDiff.applyChange(
                edits: selectedEdits,
                to: suggestion.original,
                selection: NSRange(location: localCaret, length: 0)
            )
        else {
            active = nil
            phase = .idle
            revision += 1
            return [.cancelPending]
        }

        let mutable = NSMutableString(string: current.text)
        mutable.replaceCharacters(in: sentenceRange, with: change.text)
        let fullNewText = mutable as String
        let newCaret = min(
            max(0, sentenceRange.location + change.selection.location),
            (fullNewText as NSString).length
        )
        phase = .idle
        let applied = AppliedSuggestion(
            original: suggestion.original,
            newText: fullNewText,
            selection: NSRange(location: newCaret, length: 0),
            edits: selectedEdits,
            category: appliedCategory,
            explanation: suggestion.explanation,
            fullSuggested: suggestion.suggested,
            field: current,
            suggestedText: change.text,
            sentenceRange: sentenceRange,
            language: suggestion.language
        )
        return [.apply(applied)]
    }

    private mutating func handleApplied(newText: String, newSelection: NSRange) -> [WatcherEffect] {
        guard let active else { return [] }
        let updated = active.with(text: newText, selection: newSelection)
        self.active = updated
        phase = .idle
        revision += 1
        return [.cancelPending]
    }
}
