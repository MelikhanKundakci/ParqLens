import Foundation

public enum FilterValue: Sendable, Equatable {
    case text(String)
    case integer(Int64)
    case floatingPoint(Double)
    case boolean(Bool)
    case null

    public var literal: SQLLiteral {
        switch self {
        case .text(let value): return .text(value)
        case .integer(let value): return .integer(value)
        case .floatingPoint(let value): return .floatingPoint(value)
        case .boolean(let value): return .boolean(value)
        case .null: return .null
        }
    }

    public var text: String {
        switch self {
        case .text(let value): return value
        case .integer(let value): return String(value)
        case .floatingPoint(let value): return String(value)
        case .boolean(let value): return value ? "true" : "false"
        case .null: return "NULL"
        }
    }
}

public enum QueryPredicate: Sendable, Equatable {
    case equals(column: String, value: FilterValue)
    case equalsText(column: String, value: String)
    case notEquals(column: String, value: FilterValue)
    case contains(column: String, value: String)
    case isNull(column: String)
    case isNotNull(column: String)
    case range(column: String, lower: FilterValue?, upper: FilterValue?)

    public var columnName: String {
        switch self {
        case .equals(let column, _),
             .equalsText(let column, _),
             .notEquals(let column, _),
             .contains(let column, _),
             .isNull(let column),
             .isNotNull(let column),
             .range(let column, _, _):
            return column
        }
    }
}

public struct QuerySort: Sendable, Equatable {
    public let columnName: String
    public let ascending: Bool

    public init(columnName: String, ascending: Bool) {
        self.columnName = columnName
        self.ascending = ascending
    }
}

public struct QueryState: Sendable, Equatable {
    public var source: DataSource
    public var parseOptions: CSVParseOptions
    public var filters: [QueryPredicate]
    public var globalSearch: String?
    public var sorts: [QuerySort]
    public var hiddenColumns: Set<String>

    public init(
        source: DataSource,
        parseOptions: CSVParseOptions = CSVParseOptions(),
        filters: [QueryPredicate] = [],
        globalSearch: String? = nil,
        sorts: [QuerySort] = [],
        hiddenColumns: Set<String> = []
    ) {
        self.source = source
        self.parseOptions = parseOptions
        self.filters = filters
        self.globalSearch = globalSearch
        self.sorts = sorts
        self.hiddenColumns = hiddenColumns
    }
}

public struct QueryPipeline: Sendable, Equatable {
    public private(set) var state: QueryState
    public let maxUndoDepth: Int
    private var undoStack: [QueryState] = []
    private var redoStack: [QueryState] = []

    public init(state: QueryState, maxUndoDepth: Int = 100) {
        self.state = state
        self.maxUndoDepth = max(1, maxUndoDepth)
    }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }
    public var undoDepth: Int { undoStack.count }
    public var redoDepth: Int { redoStack.count }

    public mutating func perform(_ changes: (inout QueryState) -> Void) {
        let previous = state
        changes(&state)
        guard state != previous else { return }

        undoStack.append(previous)
        if undoStack.count > maxUndoDepth {
            undoStack.removeFirst(undoStack.count - maxUndoDepth)
        }
        redoStack.removeAll()
    }

    @discardableResult
    public mutating func undo() -> Bool {
        guard let previous = undoStack.popLast() else { return false }
        redoStack.append(state)
        state = previous
        return true
    }

    @discardableResult
    public mutating func redo() -> Bool {
        guard let next = redoStack.popLast() else { return false }
        undoStack.append(state)
        state = next
        return true
    }

    public mutating func setParseOptions(_ options: CSVParseOptions) {
        perform { $0.parseOptions = options }
    }

    public mutating func setGlobalSearch(_ term: String?) {
        let trimmed = term?.trimmingCharacters(in: .whitespacesAndNewlines)
        perform { $0.globalSearch = (trimmed?.isEmpty ?? true) ? nil : trimmed }
    }

    public mutating func setSorts(_ sorts: [QuerySort]) {
        perform { $0.sorts = sorts }
    }

    public mutating func toggleSort(columnName: String) {
        perform { state in
            if let first = state.sorts.first, first.columnName == columnName {
                if first.ascending {
                    state.sorts = [QuerySort(columnName: columnName, ascending: false)]
                } else {
                    state.sorts = []
                }
            } else {
                state.sorts = [QuerySort(columnName: columnName, ascending: true)]
            }
        }
    }

    public mutating func setSort(columnName: String, ascending: Bool) {
        let newSort = QuerySort(columnName: columnName, ascending: ascending)
        perform { state in
            if state.sorts.first == newSort, state.sorts.count == 1 {
                return
            }
            state.sorts = [newSort]
        }
    }

    public mutating func addFilter(_ predicate: QueryPredicate) {
        perform { $0.filters.append(predicate) }
    }

    public mutating func removeFilter(id predicate: QueryPredicate) {
        perform { $0.filters.removeAll { $0 == predicate } }
    }

    public mutating func clearFilters() {
        perform { $0.filters.removeAll() }
    }

    public mutating func setHiddenColumns(_ columns: Set<String>) {
        perform { $0.hiddenColumns = columns }
    }

    public mutating func toggleColumnVisibility(_ columnName: String) {
        perform { state in
            if state.hiddenColumns.contains(columnName) {
                state.hiddenColumns.remove(columnName)
            } else {
                state.hiddenColumns.insert(columnName)
            }
        }
    }
}
