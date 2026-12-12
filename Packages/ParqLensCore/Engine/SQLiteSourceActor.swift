import Foundation
import SQLite3

public actor SQLiteSourceActor: TabularDataSource {
    public nonisolated let url: URL
    public nonisolated let tableName: String

    private let interactiveLane: SQLiteLane
    private let backgroundLane: SQLiteLane

    public init(url: URL) throws {
        let table = try SQLiteProbe.firstTable(in: url)
        self.url = url
        self.tableName = table
        self.interactiveLane = try SQLiteLane(url: url)
        self.backgroundLane = try SQLiteLane(url: url)
    }

    public nonisolated func schema(
        for source: DataSource,
        parseOptions: CSVParseOptions
    ) async throws -> TableSchema {
        try await backgroundLane.schema(tableName: source.tableName ?? tableName)
    }

    public nonisolated func totalRowCount(
        for source: DataSource,
        parseOptions: CSVParseOptions
    ) async throws -> UInt64 {
        try await backgroundLane.totalRowCount(tableName: source.tableName ?? tableName)
    }

    public nonisolated func filteredRowCount(
        state: QueryState,
        schema: TableSchema
    ) async throws -> UInt64 {
        try await backgroundLane.filteredRowCount(
            state: state,
            schema: schema,
            tableName: state.source.tableName ?? tableName
        )
    }

    public nonisolated func fetchPage(
        state: QueryState,
        schema: TableSchema,
        limit: Int,
        offset: Int,
        generation: UInt64
    ) async throws -> RowPage {
        try await interactiveLane.fetchPage(
            state: state,
            schema: schema,
            tableName: state.source.tableName ?? tableName,
            limit: limit,
            offset: offset,
            generation: generation
        )
    }

    public nonisolated func tables(for source: DataSource) async throws -> [DatabaseTable] {
        try await backgroundLane.tables()
    }
}

// MARK: - Lane

private actor SQLiteLane {
    private let connection: SQLiteConnectionHandle
    private let builder = QueryBuilder()
    private var handle: OpaquePointer { connection.pointer }

    init(url: URL) throws {
        self.connection = try SQLiteConnectionHandle(url: url)
    }

    func tables() throws -> [DatabaseTable] {
        #if DEBUG
        precondition(!Thread.isMainThread, "SQLite queries must run off the main thread.")
        #endif

        let sql = """
        SELECT name, type
        FROM sqlite_master
        WHERE type IN ('table', 'view') AND name NOT LIKE 'sqlite_%'
        ORDER BY type, name
        """
        let statement = try prepare(sql, category: .schema)
        defer { sqlite3_finalize(statement) }

        var tables: [DatabaseTable] = []
        while true {
            let status = sqlite3_step(statement)
            if status == SQLITE_DONE { break }
            guard status == SQLITE_ROW else {
                throw makeError("Could not list SQLite tables.", sql: sql, category: .schema)
            }
            guard let name = stringColumn(statement, at: 0),
                  let type = stringColumn(statement, at: 1) else {
                continue
            }
            tables.append(
                DatabaseTable(
                    name: name,
                    kind: type == "view" ? .view : .table,
                    rowCountHint: nil
                )
            )
        }
        return tables
    }

    func schema(tableName: String) throws -> TableSchema {
        #if DEBUG
        precondition(!Thread.isMainThread, "SQLite queries must run off the main thread.")
        #endif

        let sql = "PRAGMA table_info(\(SQLIdentifier(tableName).quoted))"
        let statement = try prepare(sql, category: .schema)
        defer { sqlite3_finalize(statement) }

        var columns: [ColumnSchema] = []
        while true {
            let status = sqlite3_step(statement)
            if status == SQLITE_DONE { break }
            guard status == SQLITE_ROW else {
                throw makeError("Could not read the SQLite schema.", sql: sql, category: .schema)
            }

            let name = stringColumn(statement, at: 1) ?? ""
            let declaredType = stringColumn(statement, at: 2) ?? ""
            let notNull = sqlite3_column_int(statement, 3) != 0
            let primaryKey = sqlite3_column_int(statement, 5) != 0
            let typeName = declaredType.isEmpty ? "TEXT" : declaredType
            columns.append(
                ColumnSchema(
                    name: name,
                    typeName: typeName,
                    nullable: !notNull && !primaryKey
                )
            )
        }

        guard !columns.isEmpty else {
            throw EngineError(category: .schema, message: "No readable columns in table \(tableName).")
        }
        return TableSchema(columns: columns, sourceKind: .sqlite, tableName: tableName)
    }

    func totalRowCount(tableName: String) throws -> UInt64 {
        let sql = "SELECT COUNT(*) FROM \(SQLIdentifier(tableName).quoted)"
        return try scalarUInt64(sql)
    }

    func filteredRowCount(state: QueryState, schema: TableSchema, tableName: String) throws -> UInt64 {
        let baseFromSQL = SQLIdentifier(tableName).quoted
        let sql = try builder.countSQL(state: state, schema: schema, baseFromSQL: baseFromSQL)
        return try scalarUInt64(sql)
    }

    func fetchPage(
        state: QueryState,
        schema: TableSchema,
        tableName: String,
        limit: Int,
        offset: Int,
        generation: UInt64
    ) throws -> RowPage {
        let baseFromSQL = SQLIdentifier(tableName).quoted
        let sql = try builder.pageSQL(
            state: state,
            schema: schema,
            baseFromSQL: baseFromSQL,
            limit: limit,
            offset: offset,
            projection: .raw
        )

        let start = DispatchTime.now().uptimeNanoseconds
        let statement = try prepare(sql, category: .query)
        defer { sqlite3_finalize(statement) }

        let visibleColumns = schema.columns.filter { !state.hiddenColumns.contains($0.name) }
        guard Int32(visibleColumns.count) == sqlite3_column_count(statement) else {
            throw EngineError(
                category: .query,
                message: "Unexpected SQLite result shape: expected \(visibleColumns.count) columns."
            )
        }

        var rows: [GridRow] = []
        while true {
            let status = sqlite3_step(statement)
            if status == SQLITE_DONE { break }
            guard status == SQLITE_ROW else {
                throw makeError("Could not read SQLite rows.", sql: sql, category: .query)
            }

            var cells: [CellValue] = []
            cells.reserveCapacity(visibleColumns.count)
            for columnIndex in 0..<visibleColumns.count {
                cells.append(cellValue(statement, columnIndex: Int32(columnIndex)))
            }
            rows.append(GridRow(cells: cells))
        }

        let elapsedNanoseconds = DispatchTime.now().uptimeNanoseconds - start
        let duration = Double(elapsedNanoseconds) / 1_000_000
        return RowPage(
            generation: generation,
            offset: offset,
            rows: rows,
            durationMilliseconds: duration
        )
    }

    // MARK: - Statement helpers

    private func prepare(_ sql: String, category: EngineError.Category) throws -> OpaquePointer {
        #if DEBUG
        precondition(!Thread.isMainThread, "SQLite queries must run off the main thread.")
        #endif

        let normalized = sql.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard normalized.hasPrefix("SELECT")
                || normalized.hasPrefix("WITH")
                || normalized.hasPrefix("PRAGMA") else {
            throw EngineError(
                category: .query,
                message: "SQLite connections in ParqLens are read-only.",
                sql: sql
            )
        }

        var statement: OpaquePointer?
        let status = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
        guard status == SQLITE_OK, let statement else {
            throw makeError("SQLite statement preparation failed.", sql: sql, category: category)
        }
        return statement
    }

    private func scalarUInt64(_ sql: String) throws -> UInt64 {
        let statement = try prepare(sql, category: .query)
        defer { sqlite3_finalize(statement) }

        let status = sqlite3_step(statement)
        guard status == SQLITE_ROW else {
            throw makeError("SQLite scalar query failed.", sql: sql, category: .query)
        }
        let value = sqlite3_column_int64(statement, 0)
        return UInt64(max(0, value))
    }

    private func cellValue(_ statement: OpaquePointer, columnIndex: Int32) -> CellValue {
        switch sqlite3_column_type(statement, columnIndex) {
        case SQLITE_NULL:
            return .null
        case SQLITE_INTEGER:
            return .text(String(sqlite3_column_int64(statement, columnIndex)))
        case SQLITE_FLOAT:
            return .text(String(sqlite3_column_double(statement, columnIndex)))
        case SQLITE_TEXT:
            guard let text = sqlite3_column_text(statement, columnIndex) else { return .text("") }
            return CellValueFactory.textOrJSON(String(cString: text))
        case SQLITE_BLOB:
            let byteCount = Int(sqlite3_column_bytes(statement, columnIndex))
            return .text("<BLOB \(byteCount) bytes>")
        default:
            return .text("")
        }
    }

    private func stringColumn(_ statement: OpaquePointer, at index: Int32) -> String? {
        guard let text = sqlite3_column_text(statement, index) else { return nil }
        return String(cString: text)
    }

    private func makeError(
        _ message: String,
        sql: String?,
        category: EngineError.Category
    ) -> EngineError {
        let sqliteMessage = String(cString: sqlite3_errmsg(handle))
        let combined = sqliteMessage.isEmpty ? message : "\(message) \(sqliteMessage)"
        return EngineError(category: category, message: combined, sql: sql)
    }
}

// MARK: - Probe

private final class SQLiteConnectionHandle: @unchecked Sendable {
    let pointer: OpaquePointer

    init(url: URL) throws {
        var database: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
        let status = sqlite3_open_v2(url.path, &database, flags, nil)

        guard status == SQLITE_OK, let database else {
            let message: String
            if let database {
                message = String(cString: sqlite3_errmsg(database))
                sqlite3_close(database)
            } else {
                message = "Could not open SQLite database."
            }
            throw EngineError(category: .connection, message: message)
        }

        sqlite3_busy_timeout(database, 2_000)
        self.pointer = database
    }

    deinit {
        sqlite3_close(pointer)
    }
}

private enum SQLiteProbe {
    static func firstTable(in url: URL) throws -> String {
        var database: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
        let openStatus = sqlite3_open_v2(url.path, &database, flags, nil)

        guard openStatus == SQLITE_OK, let database else {
            let message: String
            if let database {
                message = String(cString: sqlite3_errmsg(database))
                sqlite3_close(database)
            } else {
                message = "Could not open SQLite database."
            }
            throw EngineError(category: .connection, message: message)
        }
        defer { sqlite3_close(database) }

        let sql = """
        SELECT name
        FROM sqlite_master
        WHERE type = 'table' AND name NOT LIKE 'sqlite_%'
        ORDER BY name
        LIMIT 1
        """

        var statement: OpaquePointer?
        let prepareStatus = sqlite3_prepare_v2(database, sql, -1, &statement, nil)
        guard prepareStatus == SQLITE_OK, let statement else {
            throw EngineError(
                category: .schema,
                message: "Could not inspect SQLite tables: \(String(cString: sqlite3_errmsg(database)))"
            )
        }
        defer { sqlite3_finalize(statement) }

        let stepStatus = sqlite3_step(statement)
        guard stepStatus == SQLITE_ROW, let namePointer = sqlite3_column_text(statement, 0) else {
            throw EngineError(category: .schema, message: "The SQLite database contains no tables.")
        }
        return String(cString: namePointer)
    }
}
