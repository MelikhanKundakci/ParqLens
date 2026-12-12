import AppKit
import SwiftUI

struct KeyCaptureView: NSViewRepresentable {
    var onUp: () -> Void
    var onDown: () -> Void
    var onConfirm: () -> Void
    var onCancel: () -> Void

    func makeNSView(context: Context) -> KeyCaptureNSView {
        let view = KeyCaptureNSView()
        update(view)
        return view
    }

    func updateNSView(_ nsView: KeyCaptureNSView, context: Context) {
        update(nsView)
    }

    private func update(_ view: KeyCaptureNSView) {
        view.onUp = onUp
        view.onDown = onDown
        view.onConfirm = onConfirm
        view.onCancel = onCancel
        view.focusIfPossible()
    }
}

final class KeyCaptureNSView: NSView {
    var onUp: () -> Void = {}
    var onDown: () -> Void = {}
    var onConfirm: () -> Void = {}
    var onCancel: () -> Void = {}

    override var acceptsFirstResponder: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        focusIfPossible()
    }

    func focusIfPossible() {
        guard let window else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window != nil else { return }
            window.makeFirstResponder(self)
        }
    }

    override func keyDown(with event: NSEvent) {
        let characters = event.charactersIgnoringModifiers?.lowercased()

        switch event.keyCode {
        case 53:
            onCancel()
            return
        case 36, 76:
            onConfirm()
            return
        case 125:
            onDown()
            return
        case 126:
            onUp()
            return
        default:
            break
        }

        switch characters {
        case "j", "n":
            onDown()
        case "k", "p":
            onUp()
        case "\r":
            onConfirm()
        default:
            super.keyDown(with: event)
        }
    }

    override func cancelOperation(_ sender: Any?) {
        onCancel()
    }
}
