import AppKit

struct RoutedKey: Sendable {
    let keyCode: UInt16
    let characters: String
    let charactersIgnoringModifiers: String
    let command: Bool
    let shift: Bool

    init(event: NSEvent) {
        self.keyCode = event.keyCode
        self.characters = event.characters ?? ""
        self.charactersIgnoringModifiers = event.charactersIgnoringModifiers ?? ""
        self.command = event.modifierFlags.contains(.command)
        self.shift = event.modifierFlags.contains(.shift)
    }
}

final class EventMonitorToken: @unchecked Sendable {
    private let token: Any

    init(token: Any) {
        self.token = token
    }

    deinit {
        NSEvent.removeMonitor(token)
    }
}

@MainActor
final class KeyboardCommandRouter {
    var model: GridModel?
    var openFrequencyTable: (() -> Void)?
    var openCommandPalette: (() -> Void)?
    var toggleScratchpad: (() -> Void)?
    var toggleInspector: (() -> Void)?
    var scrollToActiveCell: (() -> Void)?

    /// Returns true when the key was consumed by the grid.
    func handle(key: RoutedKey, selectedRows: IndexSet) -> Bool {
        guard let model else { return false }

        let typed = key.characters
        let unmodified = key.charactersIgnoringModifiers
        let lowerTyped = typed.lowercased()

        if key.command {
            switch lowerTyped {
            case "c":
                if key.shift {
                    model.copyRowsToPasteboard(rowIndexes: selectedRows)
                } else {
                    model.copyActiveCellToPasteboard()
                }
                return true
            case "z":
                if key.shift {
                    model.redoStateChange()
                } else {
                    model.undoStateChange()
                }
                return true
            case "k":
                openCommandPalette?()
                return true
            case "j":
                toggleScratchpad?()
                return true
            case "i":
                toggleInspector?()
                return true
            default:
                break
            }

            switch key.keyCode {
            case 126:
                model.jumpToFirstRow()
                scrollToActiveCell?()
                return true
            case 125:
                model.jumpToLastRow()
                scrollToActiveCell?()
                return true
            default:
                return false
            }
        }

        if typed == "/" {
            model.requestSearchFocus()
            return true
        }
        if typed == "$" {
            model.jumpToLastColumn()
            scrollToActiveCell?()
            return true
        }
        if unmodified == "0" {
            model.jumpToFirstColumn()
            scrollToActiveCell?()
            return true
        }

        switch lowerTyped {
        case "h":
            model.moveActiveCell(rowDelta: 0, columnDelta: -1)
            scrollToActiveCell?()
            return true
        case "l":
            model.moveActiveCell(rowDelta: 0, columnDelta: 1)
            scrollToActiveCell?()
            return true
        case "j":
            model.moveActiveCell(rowDelta: 1, columnDelta: 0)
            scrollToActiveCell?()
            return true
        case "k":
            model.moveActiveCell(rowDelta: -1, columnDelta: 0)
            scrollToActiveCell?()
            return true
        case "g":
            if key.shift {
                model.jumpToLastRow()
            } else {
                model.jumpToFirstRow()
            }
            scrollToActiveCell?()
            return true
        case "s":
            if model.supportsSorting {
                model.sortActiveColumn(preferDescending: key.shift)
            }
            return true
        case "f":
            if model.supportsVimCommands {
                openFrequencyTable?()
            }
            return true
        case " ":
            model.showDetailForActiveCell()
            return true
        default:
            break
        }

        switch key.keyCode {
        case 123:
            model.moveActiveCell(rowDelta: 0, columnDelta: -1)
            scrollToActiveCell?()
            return true
        case 124:
            model.moveActiveCell(rowDelta: 0, columnDelta: 1)
            scrollToActiveCell?()
            return true
        case 125:
            model.moveActiveCell(rowDelta: 1, columnDelta: 0)
            scrollToActiveCell?()
            return true
        case 126:
            model.moveActiveCell(rowDelta: -1, columnDelta: 0)
            scrollToActiveCell?()
            return true
        case 49:
            model.showDetailForActiveCell()
            return true
        default:
            return false
        }
    }
}
