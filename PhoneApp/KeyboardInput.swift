import RemoteKit
import SwiftUI
import UIKit

/// Invisible view that opens the iPhone keyboard and forwards what is typed.
struct KeyboardInput: UIViewRepresentable {
    let model: SessionModel
    @Binding var isActive: Bool

    func makeUIView(context: Context) -> KeyboardInputView {
        let view = KeyboardInputView()
        view.onText = { [model] in model.type($0) }
        view.onDelete = { [model] in model.deleteBackward() }
        view.onResign = { isActive = false }
        model.endComposition = { [weak view] in view?.forgetText() }
        return view
    }

    func updateUIView(_ view: KeyboardInputView, context: Context) {
        guard isActive != view.isFirstResponder else { return }
        // Changing the responder during a SwiftUI update would modify state inside that update.
        DispatchQueue.main.async {
            _ = isActive ? view.becomeFirstResponder() : view.resignFirstResponder()
        }
    }
}

/// Shows no text, but remembers what was typed since the cursor of the Mac last moved.
/// The keyboard reads it to compose Hangul and to keep deleting while the delete key is held.
final class KeyboardInputView: UIView {
    var onText: ((String) -> Void)?
    var onDelete: (() -> Void)?
    var onResign: (() -> Void)?

    // The Mac corrects text itself. Changes made here would arrive as extra deletions.
    var autocorrectionType = UITextAutocorrectionType.no
    var autocapitalizationType = UITextAutocapitalizationType.none
    var spellCheckingType = UITextSpellCheckingType.no
    var smartQuotesType = UITextSmartQuotesType.no
    var smartDashesType = UITextSmartDashesType.no
    var smartInsertDeleteType = UITextSmartInsertDeleteType.no

    weak var inputDelegate: UITextInputDelegate?
    private(set) lazy var tokenizer: UITextInputTokenizer = UITextInputStringTokenizer(textInput: self)

    /// Stands for the text that the Mac already had. It never runs out, so there is always something to delete.
    private static let earlierText = String(repeating: "x\n", count: 100)
    private let content = NSMutableString(string: earlierText)
    /// The part of `content` that the Mac knows about.
    private var sent = earlierText
    private var pendingSend: DispatchWorkItem?
    private lazy var selection = NSRange(location: content.length, length: 0)
    private var marked: NSRange?

    override var canBecomeFirstResponder: Bool { true }

    override func resignFirstResponder() -> Bool {
        defer { onResign?() }
        return super.resignFirstResponder()
    }

    /// Called when the cursor of the Mac may have moved. The next letter then starts a new syllable.
    func forgetText() {
        if pendingSend != nil { send() }
        inputDelegate?.textWillChange(self)
        inputDelegate?.selectionWillChange(self)
        content.setString(Self.earlierText)
        sent = Self.earlierText
        selection = NSRange(location: content.length, length: 0)
        marked = nil
        inputDelegate?.selectionDidChange(self)
        inputDelegate?.textDidChange(self)
    }

    private func replace(_ range: NSRange, with string: String) {
        content.replaceCharacters(in: range, with: string)
        selection = NSRange(location: content.length, length: 0)
        marked = nil

        // The Hangul keyboard deletes and retypes the last two characters for every letter. Sending only the
        // difference, after all its changes, leaves the text that was on the Mac before untouched.
        pendingSend?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.send() }
        pendingSend = item
        let reachesEarlierText = content.length < Self.earlierText.utf16.count
        DispatchQueue.main.asyncAfter(deadline: .now() + (reachesEarlierText ? 0.03 : 0), execute: item)
    }

    private func send() {
        pendingSend?.cancel()
        pendingSend = nil
        let text = content as String
        let unchanged = zip(sent, text).prefix { $0 == $1 }.count
        var deletions = sent.count - unchanged
        var typed = String(text.dropFirst(unchanged))
        // For a double space, the keyboard replaces the first space with a period and then adds a space.
        // Passwords and commands need both spaces, so the Mac keeps the first one.
        if deletions == 1, sent.last == " ", typed.first == "." {
            deletions = 0
            typed.removeFirst()
        }
        if content.length < Self.earlierText.utf16.count {
            content.setString(Self.earlierText)
            selection = NSRange(location: content.length, length: 0)
        }
        sent = content as String

        for _ in 0..<deletions { onDelete?() }
        if !typed.isEmpty { onText?(typed) }
    }
}

extension KeyboardInputView: UITextInput {
    private final class Position: UITextPosition {
        let offset: Int
        init(_ offset: Int) { self.offset = offset }
    }

    private final class Range: UITextRange {
        let value: NSRange
        init(_ value: NSRange) { self.value = value }
        override var start: UITextPosition { Position(value.location) }
        override var end: UITextPosition { Position(NSMaxRange(value)) }
        override var isEmpty: Bool { value.length == 0 }
    }

    // MARK: Typing

    var hasText: Bool { true }

    func insertText(_ text: String) {
        replace(marked ?? selection, with: text)
    }

    func deleteBackward() {
        var range = marked ?? selection
        if range.length == 0, range.location > 0 {
            range = content.rangeOfComposedCharacterSequence(at: range.location - 1)
        }
        replace(range, with: "")
    }

    func replace(_ range: UITextRange, withText text: String) {
        replace(nsRange(range), with: text)
    }

    /// Text that a Japanese or Chinese keyboard is still converting. It appears on the Mac right away.
    func setMarkedText(_ markedText: String?, selectedRange: NSRange) {
        let text = markedText ?? ""
        replace(marked ?? selection, with: text)
        let length = text.utf16.count
        if length > 0 { marked = NSRange(location: content.length - length, length: length) }
    }

    func unmarkText() { marked = nil }

    // MARK: Text before the cursor

    var selectedTextRange: UITextRange? {
        get { Range(selection) }
        set {
            // The cursor of the Mac stays where it is. Only text directly before it can be selected.
            if let newValue, NSMaxRange(nsRange(newValue)) == content.length { selection = nsRange(newValue) }
        }
    }

    var markedTextRange: UITextRange? { marked.map(Range.init) }

    var markedTextStyle: [NSAttributedString.Key: Any]? {
        get { nil }
        set {}
    }

    func text(in range: UITextRange) -> String? { content.substring(with: nsRange(range)) }

    var beginningOfDocument: UITextPosition { Position(0) }
    var endOfDocument: UITextPosition { Position(content.length) }

    func textRange(from fromPosition: UITextPosition, to toPosition: UITextPosition) -> UITextRange? {
        let start = min(offset(fromPosition), offset(toPosition))
        let end = max(offset(fromPosition), offset(toPosition))
        return Range(NSRange(location: start, length: end - start))
    }

    func position(from position: UITextPosition, offset: Int) -> UITextPosition? {
        let target = self.offset(position) + offset
        return (0...content.length).contains(target) ? Position(target) : nil
    }

    func position(
        from position: UITextPosition, in direction: UITextLayoutDirection, offset: Int
    ) -> UITextPosition? {
        self.position(from: position, offset: direction == .left || direction == .up ? -offset : offset)
    }

    func compare(_ position: UITextPosition, to other: UITextPosition) -> ComparisonResult {
        let difference = offset(position) - offset(other)
        return difference < 0 ? .orderedAscending : difference > 0 ? .orderedDescending : .orderedSame
    }

    func offset(from: UITextPosition, to toPosition: UITextPosition) -> Int { offset(toPosition) - offset(from) }

    /// The keyboard may still hold positions from before the text became shorter.
    private func offset(_ position: UITextPosition) -> Int {
        min(max((position as? Position)?.offset ?? 0, 0), content.length)
    }

    private func nsRange(_ range: UITextRange) -> NSRange {
        let start = offset(range.start)
        return NSRange(location: start, length: max(offset(range.end) - start, 0))
    }

    // MARK: Geometry. Nothing is drawn.

    func position(within range: UITextRange, farthestIn direction: UITextLayoutDirection) -> UITextPosition? { nil }
    func characterRange(
        byExtending position: UITextPosition, in direction: UITextLayoutDirection
    ) -> UITextRange? { nil }
    func baseWritingDirection(
        for position: UITextPosition, in direction: UITextStorageDirection
    ) -> NSWritingDirection { .natural }
    func setBaseWritingDirection(_ writingDirection: NSWritingDirection, for range: UITextRange) {}
    func firstRect(for range: UITextRange) -> CGRect { .zero }
    func caretRect(for position: UITextPosition) -> CGRect { .zero }
    func selectionRects(for range: UITextRange) -> [UITextSelectionRect] { [] }
    func closestPosition(to point: CGPoint) -> UITextPosition? { nil }
    func closestPosition(to point: CGPoint, within range: UITextRange) -> UITextPosition? { nil }
    func characterRange(at point: CGPoint) -> UITextRange? { nil }
}
