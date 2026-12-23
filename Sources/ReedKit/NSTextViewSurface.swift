import AppKit
import ReedCore

/// Native NSTextView editing surface used by the live-UI fixture end-to-end tests.
@MainActor
public final class NSTextViewSurface: TextEditingSurface {
    public weak var textView: NSTextView?
    public let fieldID: String
    public let appBundleID: String
    public var fieldFrame: CGRect?
    public var caretRect: CGRect?

    public init(
        textView: NSTextView,
        fieldID: String = "nstextview-fixture",
        appBundleID: String = "com.refinereed.fixture",
        fieldFrame: CGRect? = CGRect(x: 40, y: 200, width: 480, height: 120),
        caretRect: CGRect? = nil
    ) {
        self.textView = textView
        self.fieldID = fieldID
        self.appBundleID = appBundleID
        self.fieldFrame = fieldFrame
        self.caretRect = caretRect
    }

    public func currentSnapshot() -> FieldSnapshot? {
        guard let textView else { return nil }
        return FieldSnapshot(
            fieldID: fieldID,
            appBundleID: appBundleID,
            text: textView.string,
            selection: textView.selectedRange(),
            fieldFrame: fieldFrame,
            caretRect: caretRect
        )
    }

    @discardableResult
    public func replaceText(with newText: String, selection: NSRange) -> Bool {
        guard let textView else { return false }
        let length = (textView.string as NSString).length
        let fullRange = NSRange(location: 0, length: length)
        guard textView.shouldChangeText(in: fullRange, replacementString: newText) else {
            return false
        }
        textView.replaceCharacters(in: fullRange, with: newText)
        textView.didChangeText()
        let newLength = (newText as NSString).length
        let clamped = NSRange(location: max(0, min(selection.location, newLength)), length: 0)
        textView.setSelectedRange(clamped)
        return true
    }
}
