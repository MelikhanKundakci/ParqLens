import AppKit
import Foundation
import ParqLensCore

struct CellAddress: Sendable, Equatable {
    let row: Int
    let column: Int
}

struct CellDetail: Identifiable {
    let id = UUID()
    let columnName: String
    let typeName: String
    let preview: String
    let content: String
    let isJSON: Bool
    let isNull: Bool
}

@MainActor
class GridModel: ObservableObject {
    @Published var schema: TableSchema?
    @Published var filteredRowCount = 0
    @Published var activeCell: CellAddress?
    @Published var detailCell: CellDetail?
    @Published private(set) var pageLoadRevision: UInt64 = 0
    @Published private(set) var searchFocusRequest: Int = 0
    @Published private(set) var scrollRequest: UInt64 = 0

    var cache: ChunkedRowCache?

    var visibleColumns: [ColumnSchema] {
        schema?.columns ?? []
    }

    var currentSort: QuerySort? { nil }
    var supportsSorting: Bool { true }
    var supportsVimCommands: Bool { true }

    func requestSearchFocus() {
        searchFocusRequest &+= 1
    }

    func requestScrollToActiveCell() {
        scrollRequest &+= 1
    }

    func markPageLoaded() {
        pageLoadRevision &+= 1
    }

    func setActiveCell(row: Int, column: Int) {
        guard row >= 0, row < filteredRowCount,
              column >= 0, column < visibleColumns.count else {
            return
        }
        activeCell = CellAddress(row: row, column: column)
    }

    func moveActiveCell(rowDelta: Int, columnDelta: Int) {
        guard filteredRowCount > 0, !visibleColumns.isEmpty else { return }
        let current = activeCell ?? CellAddress(row: 0, column: 0)
        let newRow = min(max(current.row + rowDelta, 0), filteredRowCount - 1)
        let newColumn = min(max(current.column + columnDelta, 0), visibleColumns.count - 1)
        setActiveCell(row: newRow, column: newColumn)
    }

    func jumpToFirstRow() {
        let column = activeCell?.column ?? 0
        setActiveCell(row: 0, column: column)
    }

    func jumpToLastRow() {
        guard filteredRowCount > 0 else { return }
        let column = activeCell?.column ?? 0
        setActiveCell(row: filteredRowCount - 1, column: column)
    }

    func jumpToFirstColumn() {
        let row = activeCell?.row ?? 0
        setActiveCell(row: row, column: 0)
    }

    func jumpToLastColumn() {
        guard !visibleColumns.isEmpty else { return }
        let row = activeCell?.row ?? 0
        setActiveCell(row: row, column: visibleColumns.count - 1)
    }

    func cellValue(row: Int, column: Int) -> CellValue? {
        guard row >= 0, row < filteredRowCount,
              column >= 0, column < visibleColumns.count else {
            return nil
        }
        return cache?.row(at: row)?[column]
    }

    func showDetailForActiveCell() {
        guard let activeCell,
              activeCell.column >= 0,
              activeCell.column < visibleColumns.count,
              let cache,
              let row = cache.row(at: activeCell.row),
              let cell = row[activeCell.column] else {
            return
        }

        let column = visibleColumns[activeCell.column]
        let isJSON: Bool
        let content: String

        switch cell {
        case .null:
            isJSON = false
            content = "NULL"
        case .nested(_, _, let json):
            isJSON = true
            content = JSONPrettyPrinter.prettyPrinted(json)
        case .text(let text):
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if (trimmed.hasPrefix("{") || trimmed.hasPrefix("[")) && Self.isValidJSON(text) {
                isJSON = true
                content = JSONPrettyPrinter.prettyPrinted(text)
            } else {
                isJSON = false
                content = text
            }
        }

        detailCell = CellDetail(
            columnName: column.name,
            typeName: column.typeName,
            preview: cell.displayText,
            content: content,
            isJSON: isJSON,
            isNull: cell.isNull
        )
    }

    func copyActiveCellToPasteboard() {
        guard let activeCell,
              let row = cache?.row(at: activeCell.row),
              let cell = row[activeCell.column] else {
            return
        }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(cell.detailText, forType: .string)
    }

    func copyRowsToPasteboard(rowIndexes: IndexSet) {
        var indexes = rowIndexes
        if indexes.isEmpty, let activeCell {
            indexes.insert(activeCell.row)
        }
        guard !indexes.isEmpty, let cache else { return }

        let columns = visibleColumns
        guard !columns.isEmpty else { return }

        var rows: [[CellValue]] = []
        for index in indexes.sorted() where index >= 0 && index < filteredRowCount {
            guard let row = cache.row(at: index) else { continue }
            rows.append(row.cells)
        }
        guard !rows.isEmpty else { return }

        let table = RowClipboardTable(
            headers: columns.map(\.name),
            rows: rows
        )
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(table.tsv, forType: .string)
        pasteboard.setString(table.csv, forType: RowClipboardTable.csvType)
        pasteboard.setString(table.tsv, forType: RowClipboardTable.tsvType)
        pasteboard.setString(table.json, forType: RowClipboardTable.jsonType)
        pasteboard.setString(table.markdown, forType: RowClipboardTable.markdownType)
    }

    func setSort(columnIndex: Int, ascending: Bool) {}
    func sortActiveColumn(preferDescending: Bool) {}
    func toggleColumnVisibility(_ columnName: String) {}
    func undoStateChange() {}
    func redoStateChange() {}

    func isValidJSON(_ text: String) -> Bool {
        Self.isValidJSON(text)
    }

    private static func isValidJSON(_ text: String) -> Bool {
        guard let data = text.data(using: .utf8) else { return false }
        return (try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) != nil
    }
}

struct RowClipboardTable {
    static let csvType = NSPasteboard.PasteboardType("public.comma-separated-values-text")
    static let tsvType = NSPasteboard.PasteboardType("public.tab-separated-values-text")
    static let jsonType = NSPasteboard.PasteboardType("public.json")
    static let markdownType = NSPasteboard.PasteboardType("net.daringfireball.markdown")

    let headers: [String]
    let rows: [[CellValue]]

    var csv: String {
        delimited(separator: ",")
    }

    var tsv: String {
        delimited(separator: "\t")
    }

    var json: String {
        let objects: [[String: Any]] = rows.map { row in
            var object: [String: Any] = [:]
            for (index, header) in headers.enumerated() {
                let cell = index < row.count ? row[index] : .null
                object[header] = jsonValue(for: cell)
            }
            return object
        }
        guard let data = try? JSONSerialization.data(
            withJSONObject: objects,
            options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed]
        ) else {
            return "[]"
        }
        return String(decoding: data, as: UTF8.self)
    }

    var markdown: String {
        var lines: [String] = []
        lines.append("| " + headers.map(escapeMarkdown).joined(separator: " | ") + " |")
        lines.append("| " + headers.map { _ in "---" }.joined(separator: " | ") + " |")
        for row in rows {
            let values = headers.indices.map { index in
                escapeMarkdown(index < row.count ? row[index].displayText : "NULL")
            }
            lines.append("| " + values.joined(separator: " | ") + " |")
        }
        return lines.joined(separator: "\n")
    }

    private func delimited(separator: Character) -> String {
        var lines: [String] = []
        lines.append(headers.map { escapeCSV($0, separator: separator) }.joined(separator: String(separator)))
        for row in rows {
            let values = headers.indices.map { index -> String in
                guard index < row.count else { return "" }
                if row[index].isNull { return "" }
                return escapeCSV(row[index].displayText, separator: separator)
            }
            lines.append(values.joined(separator: String(separator)))
        }
        return lines.joined(separator: "\n")
    }

    private func escapeCSV(_ value: String, separator: Character) -> String {
        if value.contains(separator) || value.contains("\"") || value.contains("\n") || value.contains("\r") {
            return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return value
    }

    private func escapeMarkdown(_ value: String) -> String {
        value
            .replacingOccurrences(of: "|", with: "\\|")
            .replacingOccurrences(of: "\n", with: "<br>")
    }

    private func jsonValue(for cell: CellValue) -> Any {
        switch cell {
        case .null:
            return NSNull()
        case .text(let value):
            return value
        case .nested(_, _, let json):
            guard let data = json.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
                return json
            }
            return object
        }
    }
}
