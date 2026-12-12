import AppKit

final class CursorTableView: NSTableView {
    var onCellClick: ((Int, Int) -> Void)?
    var onKeyEvent: ((RoutedKey, IndexSet) -> Bool)?

    override var acceptsFirstResponder: Bool { true }

    override func becomeFirstResponder() -> Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let clickedRow = row(at: point)
        let clickedColumn = column(at: point)
        if clickedRow >= 0, clickedColumn >= 0 {
            onCellClick?(clickedRow, clickedColumn)
        }
        super.mouseDown(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if onKeyEvent?(RoutedKey(event: event), selectedRowIndexes) == true {
            return
        }
        super.keyDown(with: event)
    }
}
