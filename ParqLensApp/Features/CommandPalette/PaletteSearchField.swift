import AppKit
import SwiftUI

struct PaletteSearchField: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String
    var onMove: (Int) -> Void
    var onSubmit: () -> Void
    var onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> PaletteNSSearchField {
        let field = PaletteNSSearchField()
        field.placeholderString = placeholder
        field.font = NSFont.systemFont(ofSize: 14)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.delegate = context.coordinator
        field.onMove = onMove
        field.onSubmit = onSubmit
        field.onCancel = onCancel
        field.focusIfPossible(after: 0.03)
        return field
    }

    func updateNSView(_ field: PaletteNSSearchField, context: Context) {
        context.coordinator.parent = self
        field.onMove = onMove
        field.onSubmit = onSubmit
        field.onCancel = onCancel
        if field.stringValue != text {
            field.stringValue = text
        }
        field.focusIfPossible(after: 0.03)
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: PaletteSearchField

        init(parent: PaletteSearchField) {
            self.parent = parent
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        func control(
            _ control: NSControl,
            textView: NSTextView,
            doCommandBy commandSelector: Selector
        ) -> Bool {
            if commandSelector == #selector(NSResponder.moveDown(_:)) {
                parent.onMove(1)
                return true
            }
            if commandSelector == #selector(NSResponder.moveUp(_:)) {
                parent.onMove(-1)
                return true
            }
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                parent.onSubmit()
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                parent.onCancel()
                return true
            }
            return false
        }
    }
}

final class PaletteNSSearchField: NSTextField {
    var onMove: ((Int) -> Void)?
    var onSubmit: (() -> Void)?
    var onCancel: (() -> Void)?

    override var acceptsFirstResponder: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        focusIfPossible(after: 0.05)
    }

    func focusIfPossible(after delay: TimeInterval) {
        guard let window else { return }
        if window.firstResponder === self || window.firstResponder === currentEditor() {
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, let window = self.window else { return }
            if window.firstResponder === self || window.firstResponder === self.currentEditor() {
                return
            }
            window.makeFirstResponder(self)
            self.currentEditor()?.selectedRange = NSRange(location: 0, length: (self.stringValue as NSString).length)
        }
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 125:
            onMove?(1)
            return
        case 126:
            onMove?(-1)
            return
        case 36, 76:
            onSubmit?()
            return
        case 53:
            onCancel?()
            return
        default:
            super.keyDown(with: event)
        }
    }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}
