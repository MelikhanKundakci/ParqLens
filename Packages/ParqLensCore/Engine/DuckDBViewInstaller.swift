import DuckDB
import Foundation
import SQLite3

/// Installs scratchpad/export views over file relations, DuckDB tables, and
/// streamed SQLite tables. Internal SQL is deliberately scoped here; user SQL
/// still goes through SQLReadOnlyGuard.
final class DuckDBViewInstaller: @unchecked Sendable {
    private enum RelationKind {
        case view
        case table
    }

    private struct InstalledRelation {
        let kind: RelationKind
        let signature: String
    }

    private let connection: Connection
    private let builder = QueryBuilder()
    private var installed: [String: InstalledRelation] = [:]
    private var attachedDatabases: [String: String] = [:]
    private var nextAttachIndex = 0

    init(connection: Connection) {
        self.connection = connection
    }

    func synchronize(
        views: [ScratchpadViewRegistration],
        progress: (@Sendable (ScratchpadInstallProgress) -> Void)? = nil
    ) throws {
        #if DEBUG
        precondition(!Thread.isMainThread, "View registration must run off the main thread.")
        #endif

        let aliases = views.map(\.alias)
        guard Set(aliases).count == aliases.count else {
            throw EngineError(category: .schema, message: "Scratchpad view aliases must be unique.")
        }

        let newAliases = Set(aliases)
        for (alias, relation) in installed where !newAliases.contains(alias) {
            try dropRelation(alias: alias, kind: relation.kind)
        }

        var nextInstalled: [String: InstalledRelation] = [:]
        for view in views {
            let signature = signature(for: view)
            if let existing = installed[view.alias], existing.signature == signature {
                nextInstalled[view.alias] = existing
                continue
            }

            if let existing = installed[view.alias] {
                try dropRelation(alias: view.alias, kind: existing.kind)
            }

            switch view.source.kind {
            case .sqlite:
                try installSQLiteView(view, progress: progress)
                nextInstalled[view.alias] = InstalledRelation(
                    kind: .table,
                    signature: signature
                )
            case .duckdb:
                try installDuckDBView(view)
                nextInstalled[view.alias] = InstalledRelation(
                    kind: .view,
                    signature: signature
                )
            case .csv, .tsv, .jsonl, .parquet:
                let sourceSQL = try builder.duckDBSourceSQL(
                    for: view.source,
                    parseOptions: view.parseOptions
                )
                try createView(alias: view.alias, fromSQL: sourceSQL)
                nextInstalled[view.alias] = InstalledRelation(
                    kind: .view,
                    signature: signature
                )
            }
        }
        installed = nextInstalled
    }

    // MARK: - Install strategies

    private func installDuckDBView(_ view: ScratchpadViewRegistration) throws {
        guard let tableName = view.source.tableName else {
            throw EngineError(
                category: .schema,
                message: "Select a table before registering this DuckDB database."
            )
        }
        let attachAlias = try attachDuckDB(url: view.source.url)
        let schemaName = view.source.schemaName ?? "main"
        let relation = [
            SQLIdentifier(attachAlias).quoted,
            SQLIdentifier(schemaName).quoted,
            SQLIdentifier(tableName).quoted,
        ].joined(separator: ".")
        try createView(alias: view.alias, fromSQL: relation)
    }

    private func installSQLiteView(
        _ view: ScratchpadViewRegistration,
        progress: (@Sendable (ScratchpadInstallProgress) -> Void)?
    ) throws {
        guard let tableName = view.source.tableName else {
            throw EngineError(
                category: .schema,
                message: "Select a table before registering this SQLite database."
            )
        }
        try SQLiteMaterializer(
            connection: connection,
            alias: view.alias,
            databaseURL: view.source.url,
            tableName: tableName,
            progress: progress
        ).run()
    }

    private func createView(alias: String, fromSQL: String) throws {
        let sql = "CREATE OR REPLACE VIEW \(SQLIdentifier(alias).quoted) AS SELECT * FROM \(fromSQL)"
        try execute(sql)
    }

    private func attachDuckDB(url: URL) throws -> String {
        let key = url.standardizedFileURL.path
        if let existing = attachedDatabases[key] {
            return existing
        }

        let alias = "parqlens_src_\(nextAttachIndex)"
        nextAttachIndex += 1
        let sql = "ATTACH \(SQLLiteral.path(url).sql) AS \(SQLIdentifier(alias).quoted) (READ_ONLY)"
        try execute(sql)
        attachedDatabases[key] = alias
        return alias
    }

    private func dropRelation(alias: String, kind: RelationKind) throws {
        switch kind {
        case .view:
            try execute("DROP VIEW IF EXISTS \(SQLIdentifier(alias).quoted)")
        case .table:
            try execute("DROP TABLE IF EXISTS \(SQLIdentifier(alias).quoted)")
        }
    }

    private func signature(for view: ScratchpadViewRegistration) -> String {
        let source = view.source
        switch source.kind {
        case .sqlite:
            return "sqlite|\(source.url.standardizedFileURL.path)|\(source.tableName ?? "")"
        case .duckdb:
            return "duckdb|\(source.url.standardizedFileURL.path)|\(source.schemaName ?? "main")|\(source.tableName ?? "")"
        case .csv, .tsv, .jsonl, .parquet:
            return "\(source.kind.rawValue)|\(source.url.standardizedFileURL.path)|\(view.parseOptions)"
        }
    }

    private func execute(_ sql: String) throws {
        #if DEBUG
        precondition(!Thread.isMainThread, "View registration must run off the main thread.")
        #endif

        do {
            try connection.execute(sql)
        } catch {
            var message = String(describing: error)
            if let databaseError = error as? DatabaseError,
               case .connectionQueryError(let reason) = databaseError,
               let reason,
               !reason.isEmpty {
                message = reason
            }
            throw EngineError(category: .query, message: message, sql: sql)
        }
    }
}

// MARK: - SQLite streaming materialization

private struct SQLiteMaterializer {
    let connection: Connection
    let alias: String
    let databaseURL: URL
    let tableName: String
    let progress: (@Sendable (ScratchpadInstallProgress) -> Void)?

    func run() throws {
        #if DEBUG
        precondition(!Thread.isMainThread, "SQLite materialization must run off the main thread.")
        #endif

        let sqlite = try SQLiteMaterializationConnection(url: databaseURL)
        let columns = try sqlite.columns(table: tableName)
        guard !columns.isEmpty else {
            throw EngineError(category: .schema, message: "SQLite table \(tableName) has no columns.")
        }

        progress?(
            ScratchpadInstallProgress(message: "Streaming SQLite \(tableName)…", rows: 0)
        )

        let aliasSQL = SQLIdentifier(alias).quoted
        try execute("DROP TABLE IF EXISTS \(aliasSQL)")

        let columnSQL = columns
            .map { "\(SQLIdentifier($0.name).quoted) \($0.target.duckDBType)" }
            .joined(separator: ", ")
        try execute("CREATE TABLE \(aliasSQL) (\(columnSQL))")

        do {
            let appender = try Appender(connection: connection, table: alias)
            let selectList = columns
                .map { $0.target.selectExpression(SQLIdentifier($0.name).quoted) }
                .joined(separator: ", ")
            let selectSQL = "SELECT \(selectList) FROM \(SQLIdentifier(tableName).quoted)"

            try sqlite.withStatement(selectSQL) { statement in
                var rowIndex = 0
                while true {
                    let status = sqlite3_step(statement)
                    if status == SQLITE_DONE { break }
                    guard status == SQLITE_ROW else {
                        throw sqlite.error("Reading SQLite table \(tableName) failed.", sql: selectSQL)
                    }

                    for (index, column) in columns.enumerated() {
                        try append(
                            column: column,
                            statement: statement,
                            index: Int32(index),
                            appender: appender
                        )
                    }
                    try appender.endRow()
                    rowIndex += 1
                    if rowIndex % 10_000 == 0 {
                        try appender.flush()
                        progress?(
                            ScratchpadInstallProgress(
                                message: "Streaming SQLite \(tableName)…",
                                rows: UInt64(rowIndex)
                            )
                        )
                    }
                }
                try appender.flush()
                progress?(
                    ScratchpadInstallProgress(
                        message: "Streaming SQLite \(tableName)…",
                        rows: UInt64(rowIndex)
                    )
                )
            }
        } catch {
            try? execute("DROP TABLE IF EXISTS \(aliasSQL)")
            throw error
        }
    }

    private func append(
        column: SQLiteMaterializerColumn,
        statement: OpaquePointer,
        index: Int32,
        appender: Appender
    ) throws {
        let isNull = sqlite3_column_type(statement, index) == SQLITE_NULL
        switch column.target {
        case .bigint:
            if isNull {
                try appender.append(nil as Int64?)
            } else {
                try appender.append(sqlite3_column_int64(statement, index))
            }
        case .double:
            if isNull {
                try appender.append(nil as Double?)
            } else {
                try appender.append(sqlite3_column_double(statement, index))
            }
        case .boolean:
            if isNull {
                try appender.append(nil as Bool?)
            } else {
                try appender.append(sqlite3_column_int(statement, index) != 0)
            }
        case .blob:
            if isNull {
                try appender.append(nil as Data?)
            } else {
                let count = Int(sqlite3_column_bytes(statement, index))
                if count == 0 {
                    try appender.append(Data())
                } else if let bytes = sqlite3_column_blob(statement, index) {
                    try appender.append(Data(bytes: bytes, count: count))
                } else {
                    try appender.append(nil as Data?)
                }
            }
        case .text:
            if isNull {
                try appender.append(nil as String?)
            } else if let bytes = sqlite3_column_text(statement, index) {
                let count = Int(sqlite3_column_bytes(statement, index))
                let text = String(
                    decoding: UnsafeBufferPointer(start: bytes, count: count),
                    as: UTF8.self
                )
                try appender.append(text)
            } else {
                try appender.append(nil as String?)
            }
        }
    }

    private func execute(_ sql: String) throws {
        do {
            try connection.execute(sql)
        } catch {
            var message = String(describing: error)
            if let databaseError = error as? DatabaseError,
               case .connectionQueryError(let reason) = databaseError,
               let reason,
               !reason.isEmpty {
                message = reason
            }
            throw EngineError(category: .query, message: message, sql: sql)
        }
    }
}

private final class SQLiteMaterializationConnection {
    private let pointer: OpaquePointer

    init(url: URL) throws {
        var database: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
        let status = sqlite3_open_v2(url.path, &database, flags, nil)
        guard status == SQLITE_OK, let database else {
            let message = database.map { String(cString: sqlite3_errmsg($0)) }
                ?? "Could not open SQLite database."
            if let database { sqlite3_close(database) }
            throw EngineError(category: .connection, message: message)
        }
        sqlite3_busy_timeout(database, 2_000)
        self.pointer = database
    }

    deinit {
        sqlite3_close(pointer)
    }

    func columns(table: String) throws -> [SQLiteMaterializerColumn] {
        let sql = "PRAGMA table_info(\(SQLIdentifier(table).quoted))"
        var columns: [SQLiteMaterializerColumn] = []
        try withStatement(sql) { statement in
            while true {
                let status = sqlite3_step(statement)
                if status == SQLITE_DONE { break }
                guard status == SQLITE_ROW else {
                    throw error("Could not inspect SQLite columns.", sql: sql)
                }
                guard let name = columnText(statement, 1) else { continue }
                let declared = columnText(statement, 2) ?? ""
                columns.append(
                    SQLiteMaterializerColumn(
                        name: name,
                        declaredType: declared
                    )
                )
            }
        }
        return columns
    }

    func withStatement(_ sql: String, _ body: (OpaquePointer) throws -> Void) throws {
        var statement: OpaquePointer?
        let status = sqlite3_prepare_v2(pointer, sql, -1, &statement, nil)
        guard status == SQLITE_OK, let statement else {
            throw error("Could not prepare SQLite statement.", sql: sql)
        }
        defer { sqlite3_finalize(statement) }
        try body(statement)
    }

    func error(_ message: String, sql: String? = nil) -> EngineError {
        let sqliteMessage = String(cString: sqlite3_errmsg(pointer))
        let combined = sqliteMessage.isEmpty ? message : "\(message) \(sqliteMessage)"
        return EngineError(category: .query, message: combined, sql: sql)
    }

    private func columnText(_ statement: OpaquePointer, _ index: Int32) -> String? {
        guard let bytes = sqlite3_column_text(statement, index) else { return nil }
        let count = Int(sqlite3_column_bytes(statement, index))
        return String(
            decoding: UnsafeBufferPointer(start: bytes, count: count),
            as: UTF8.self
        )
    }
}

private struct SQLiteMaterializerColumn {
    let name: String
    let declaredType: String

    var target: SQLiteMaterializerTargetType {
        let type = declaredType.uppercased()
        if type.contains("INT") { return .bigint }
        if type.contains("REAL") || type.contains("FLOA") || type.contains("DOUB")
            || type.contains("NUM") || type.contains("DEC") {
            return .double
        }
        if type.contains("BOOL") { return .boolean }
        if type.contains("BLOB") { return .blob }
        return .text
    }
}

private enum SQLiteMaterializerTargetType {
    case bigint
    case double
    case boolean
    case blob
    case text

    var duckDBType: String {
        switch self {
        case .bigint: return "BIGINT"
        case .double: return "DOUBLE"
        case .boolean: return "BOOLEAN"
        case .blob: return "BLOB"
        case .text: return "VARCHAR"
        }
    }

    func selectExpression(_ identifier: String) -> String {
        switch self {
        case .bigint, .boolean: return "CAST(\(identifier) AS INTEGER)"
        case .double: return "CAST(\(identifier) AS REAL)"
        case .blob: return identifier
        case .text: return "CAST(\(identifier) AS TEXT)"
        }
    }
}
