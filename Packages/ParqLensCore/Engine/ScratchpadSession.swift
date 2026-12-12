import DuckDB
import Foundation

public enum ScratchpadResultKind: String, Sendable, Equatable {
    case tabular
    case materialized
}

public struct ScratchpadResultDescriptor: Sendable, Equatable {
    public let normalizedSQL: String
    public let schema: TableSchema
    public let totalRowCount: UInt64
    public let kind: ScratchpadResultKind
    public let materializedRows: [GridRow]
    public let durationMilliseconds: Double

    public init(
        normalizedSQL: String,
        schema: TableSchema,
        totalRowCount: UInt64,
        kind: ScratchpadResultKind,
        materializedRows: [GridRow] = [],
        durationMilliseconds: Double
    ) {
        self.normalizedSQL = normalizedSQL
        self.schema = schema
        self.totalRowCount = totalRowCount
        self.kind = kind
        self.materializedRows = materializedRows
        self.durationMilliseconds = durationMilliseconds
    }
}

public actor ScratchpadSession {
    private let database: Database
    private let interactiveLane: ScratchpadLane
    private let backgroundLane: ScratchpadLane

    public init() throws {
        do {
            let database = try Database(store: .inMemory)
            self.database = database
            self.interactiveLane = try ScratchpadLane(database: database)
            self.backgroundLane = try ScratchpadLane(database: database)
        } catch {
            throw EngineError(
                category: .connection,
                message: "Could not initialize the SQL Scratchpad: \(String(describing: error))"
            )
        }
    }

    public func registerViews(
        _ views: [ScratchpadViewRegistration],
        progress: (@Sendable (ScratchpadInstallProgress) -> Void)? = nil
    ) async throws {
        try await backgroundLane.synchronizeViews(views, progress: progress)
    }

    public func prepare(
        _ sql: String,
        generation: UInt64
    ) async throws -> ScratchpadResultDescriptor {
        _ = generation
        let validated = try SQLReadOnlyGuard.validate(sql, mode: .scratchpad)
        let executable = Self.executableSQL(validated)
        guard let keyword = SQLReadOnlyGuard.firstKeyword(executable) else {
            throw SQLGuardError.emptyStatement
        }

        let start = DispatchTime.now().uptimeNanoseconds

        if keyword == "SELECT" || keyword == "WITH" {
            let schema = try await backgroundLane.describeScratchQuery(executable)
            let count = try await backgroundLane.countScratchQuery(executable)
            let duration = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
            return ScratchpadResultDescriptor(
                normalizedSQL: executable,
                schema: schema,
                totalRowCount: count,
                kind: .tabular,
                durationMilliseconds: duration
            )
        }

        let materialized = try await backgroundLane.executeMaterialized(executable)
        let duration = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
        return ScratchpadResultDescriptor(
            normalizedSQL: executable,
            schema: materialized.schema,
            totalRowCount: UInt64(materialized.rows.count),
            kind: .materialized,
            materializedRows: materialized.rows,
            durationMilliseconds: duration
        )
    }

    public func fetchPage(
        sql: String,
        schema: TableSchema,
        limit: Int,
        offset: Int,
        generation: UInt64
    ) async throws -> RowPage {
        let validated = try SQLReadOnlyGuard.validate(sql, mode: .queryOnly)
        let executable = Self.executableSQL(validated)
        return try await interactiveLane.fetchScratchPage(
            sql: executable,
            schema: schema,
            limit: limit,
            offset: offset,
            generation: generation
        )
    }

    private static func executableSQL(_ sql: String) -> String {
        var executable = sql.trimmingCharacters(in: .whitespacesAndNewlines)
        while executable.hasSuffix(";") {
            executable.removeLast()
            executable = executable.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return executable
    }
}

// MARK: - Lane

private actor ScratchpadLane {
    private let connection: Connection
    private let installer: DuckDBViewInstaller

    init(database: Database) throws {
        let connection = try database.connect()
        self.connection = connection
        self.installer = DuckDBViewInstaller(connection: connection)
    }

    func synchronizeViews(
        _ views: [ScratchpadViewRegistration],
        progress: (@Sendable (ScratchpadInstallProgress) -> Void)?
    ) throws {
        try installer.synchronize(views: views, progress: progress)
    }

    func executeInternal(_ statements: [String]) throws {
        #if DEBUG
        precondition(!Thread.isMainThread, "SQL Scratchpad queries must run off the main thread.")
        #endif
        for statement in statements {
            do {
                try connection.execute(statement)
            } catch {
                throw makeEngineError(error, sql: statement)
            }
        }
    }

    func executeInternal(_ statement: String) throws {
        try executeInternal([statement])
    }

    func describeScratchQuery(_ sql: String) throws -> TableSchema {
        let describeSQL = "DESCRIBE SELECT * FROM (\(sql)) AS parqlens_scratch"
        let result = try query(describeSQL)

        let nameIndex = result.index(forColumnName: "column_name") ?? 0
        let typeIndex = result.index(forColumnName: "column_type") ?? 1
        let nullableIndex = result.index(forColumnName: "null") ?? 2
        let names = result.column(at: nameIndex).cast(to: String.self)
        let types = result.column(at: typeIndex).cast(to: String.self)
        let nullableValues = result.column(at: nullableIndex).cast(to: String.self)

        var columns: [ColumnSchema] = []
        for row in 0..<result.rowCount {
            guard let name = names[row], let typeName = types[row] else { continue }
            columns.append(
                ColumnSchema(
                    name: name,
                    typeName: typeName,
                    nullable: (nullableValues[row] ?? "YES").uppercased() != "NO"
                )
            )
        }
        guard !columns.isEmpty else {
            throw EngineError(category: .query, message: "The query returned no columns.", sql: describeSQL)
        }
        return TableSchema(columns: columns, sourceKind: .duckdb)
    }

    func countScratchQuery(_ sql: String) throws -> UInt64 {
        let countSQL = "SELECT COUNT(*) FROM (\(sql)) AS parqlens_scratch"
        let result = try query(countSQL)
        guard result.rowCount > 0 else {
            throw EngineError(category: .query, message: "The row count query returned no rows.", sql: countSQL)
        }
        let value = result.column(at: 0).cast(to: Int64.self)[0] ?? 0
        return UInt64(max(0, value))
    }

    func executeMaterialized(_ sql: String) throws -> (schema: TableSchema, rows: [GridRow]) {
        let result = try query(sql)
        let schema = Self.schema(from: result)
        let rows = Self.decodeMaterializedRows(result, columns: schema.columns)
        return (schema, rows)
    }

    func fetchScratchPage(
        sql: String,
        schema: TableSchema,
        limit: Int,
        offset: Int,
        generation: UInt64
    ) throws -> RowPage {
        guard limit > 0, offset >= 0 else {
            throw QueryBuildError.invalidPagination
        }

        let selectList = schema.columns
            .map { QueryProjection.display.sql(for: $0) }
            .joined(separator: ", ")
        let pageSQL = """
        WITH parqlens_scratch AS (
        \(sql)
        ), parqlens_page AS (
            SELECT * FROM parqlens_scratch
            LIMIT \(limit) OFFSET \(offset)
        )
        SELECT \(selectList)
        FROM parqlens_page
        """

        let start = DispatchTime.now().uptimeNanoseconds
        let result = try query(pageSQL)
        let rows = try Self.decodeDisplayRows(result, columns: schema.columns)
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000

        return RowPage(
            generation: generation,
            offset: offset,
            rows: rows,
            durationMilliseconds: elapsed,
            queryMilliseconds: elapsed,
            extractionMilliseconds: 0
        )
    }

    private func query(_ sql: String) throws -> ResultSet {
        #if DEBUG
        precondition(!Thread.isMainThread, "SQL Scratchpad queries must run off the main thread.")
        #endif
        do {
            return try connection.query(sql)
        } catch {
            throw makeEngineError(error, sql: sql)
        }
    }

    private func makeEngineError(_ error: Error, sql: String) -> EngineError {
        if let engineError = error as? EngineError {
            return engineError
        }
        var message = String(describing: error)
        if let databaseError = error as? DatabaseError,
           case .connectionQueryError(let reason) = databaseError,
           let reason,
           !reason.isEmpty {
            message = reason
        }
        return EngineError(category: .query, message: message, sql: sql)
    }

    // MARK: - Decoding

    private static func decodeDisplayRows(
        _ result: ResultSet,
        columns: [ColumnSchema]
    ) throws -> [GridRow] {
        guard Int(result.columnCount) == columns.count else {
            throw EngineError(
                category: .query,
                message: "Unexpected result shape: expected \(columns.count) columns, got \(result.columnCount)."
            )
        }

        let stringColumns = (0..<result.columnCount).map {
            result.column(at: $0).cast(to: String.self)
        }
        var rows: [GridRow] = []
        rows.reserveCapacity(Int(result.rowCount))

        for row in 0..<result.rowCount {
            var cells: [CellValue] = []
            cells.reserveCapacity(columns.count)
            for (index, column) in columns.enumerated() {
                guard let value = stringColumns[index][row] else {
                    cells.append(.null)
                    continue
                }
                if let nestedKind = column.kind.nestedKind {
                    cells.append(CellValueFactory.nestedColumn(value, kind: nestedKind))
                } else {
                    cells.append(CellValueFactory.textOrJSON(value))
                }
            }
            rows.append(GridRow(cells: cells))
        }
        return rows
    }

    private static func schema(from result: ResultSet) -> TableSchema {
        var columns: [ColumnSchema] = []
        columns.reserveCapacity(Int(result.columnCount))
        for index in 0..<result.columnCount {
            let databaseType = result.column(at: index).underlyingDatabaseType
            let mapped = map(databaseType: databaseType)
            columns.append(
                ColumnSchema(
                    name: result.columnName(at: index),
                    typeName: mapped.typeName,
                    nullable: true,
                    kind: mapped.kind
                )
            )
        }
        return TableSchema(columns: columns, sourceKind: .duckdb)
    }

    private static func decodeMaterializedRows(
        _ result: ResultSet,
        columns: [ColumnSchema]
    ) -> [GridRow] {
        var rows: [GridRow] = []
        rows.reserveCapacity(Int(result.rowCount))

        for row in 0..<result.rowCount {
            var cells: [CellValue] = []
            cells.reserveCapacity(columns.count)
            for index in 0..<result.columnCount {
                let column = result.column(at: index)
                let databaseType = column.underlyingDatabaseType
                cells.append(cellValue(column: column, row: row, databaseType: databaseType))
            }
            rows.append(GridRow(cells: cells))
        }
        return rows
    }

    private static func cellValue(
        column: Column<Void>,
        row: DBInt,
        databaseType: DatabaseType
    ) -> CellValue {
        if databaseType == .varchar {
            guard let value = column.cast(to: String.self)[row] else { return .null }
            return CellValueFactory.textOrJSON(value)
        }
        if databaseType == .bigint {
            return castText(column, row: row, as: Int64.self)
        }
        if databaseType == .integer {
            return castText(column, row: row, as: Int32.self)
        }
        if databaseType == .smallint {
            return castText(column, row: row, as: Int16.self)
        }
        if databaseType == .tinyint {
            return castText(column, row: row, as: Int8.self)
        }
        if databaseType == .utinyint {
            return castText(column, row: row, as: UInt8.self)
        }
        if databaseType == .usmallint {
            return castText(column, row: row, as: UInt16.self)
        }
        if databaseType == .uinteger {
            return castText(column, row: row, as: UInt32.self)
        }
        if databaseType == .ubigint {
            return castText(column, row: row, as: UInt64.self)
        }
        if databaseType == .double {
            return castText(column, row: row, as: Double.self)
        }
        if databaseType == .float {
            return castText(column, row: row, as: Float.self)
        }
        if databaseType == .boolean {
            guard let value = column.cast(to: Bool.self)[row] else { return .null }
            return .text(value ? "true" : "false")
        }
        if databaseType == .decimal {
            guard let value = column.cast(to: Decimal.self)[row] else { return .null }
            return .text(NSDecimalNumber(decimal: value).stringValue)
        }
        if let value = column.cast(to: String.self)[row] {
            return CellValueFactory.textOrJSON(value)
        }
        return .text("")
    }

    private static func castText<T: Decodable>(
        _ column: Column<Void>,
        row: DBInt,
        as type: T.Type
    ) -> CellValue {
        guard let value = column.cast(to: type)[row] else { return .null }
        return .text(String(describing: value))
    }

    private static func map(databaseType: DatabaseType) -> (typeName: String, kind: ColumnKind) {
        switch databaseType {
        case .boolean: return ("BOOLEAN", .boolean)
        case .tinyint: return ("TINYINT", .integer)
        case .smallint: return ("SMALLINT", .integer)
        case .integer: return ("INTEGER", .integer)
        case .bigint: return ("BIGINT", .integer)
        case .hugeint: return ("HUGEINT", .integer)
        case .utinyint: return ("UTINYINT", .integer)
        case .usmallint: return ("USMALLINT", .integer)
        case .uinteger: return ("UINTEGER", .integer)
        case .ubigint: return ("UBIGINT", .integer)
        case .float: return ("FLOAT", .floatingPoint)
        case .double: return ("DOUBLE", .floatingPoint)
        case .timestamp: return ("TIMESTAMP", .timestamp)
        case .timestampTz: return ("TIMESTAMP WITH TIME ZONE", .timestamp)
        case .timestampS, .timestampMS, .timestampNS: return ("TIMESTAMP", .timestamp)
        case .date: return ("DATE", .date)
        case .time: return ("TIME", .time)
        case .timeTz: return ("TIME WITH TIME ZONE", .time)
        case .interval: return ("INTERVAL", .interval)
        case .varchar: return ("VARCHAR", .text)
        case .blob: return ("BLOB", .binary)
        case .decimal: return ("DECIMAL", .decimal)
        case .enum: return ("ENUM", .text)
        case .list: return ("LIST", .list)
        case .struct: return ("STRUCT", .structType)
        case .map: return ("MAP", .map)
        case .union: return ("UNION", .unionType)
        case .uuid: return ("UUID", .uuid)
        default: return ("UNKNOWN", .other)
        }
    }
}
