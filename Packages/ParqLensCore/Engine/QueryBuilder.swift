import Foundation

public struct SQLIdentifier: Sendable, Hashable, Codable, ExpressibleByStringLiteral, CustomStringConvertible {
    public let rawValue: String

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    public init(stringLiteral value: String) {
        self.init(value)
    }

    public var quoted: String {
        "\"" + rawValue.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    public var description: String { quoted }
}

public enum SQLLiteral: Sendable, Equatable, CustomStringConvertible {
    case text(String)
    case integer(Int64)
    case floatingPoint(Double)
    case boolean(Bool)
    case null

    public var sql: String {
        switch self {
        case .text(let value):
            return "'" + value.replacingOccurrences(of: "'", with: "''") + "'"
        case .integer(let value):
            return String(value)
        case .floatingPoint(let value):
            if value.isNaN { return "CAST('NaN' AS DOUBLE)" }
            if value.isInfinite { return value > 0 ? "CAST('Infinity' AS DOUBLE)" : "CAST('-Infinity' AS DOUBLE)" }
            return String(value)
        case .boolean(let value):
            return value ? "TRUE" : "FALSE"
        case .null:
            return "NULL"
        }
    }

    public var description: String { sql }

    public static func path(_ url: URL) -> SQLLiteral {
        .text(url.path)
    }
}

public enum QueryProjection: Sendable, Equatable {
    case raw
    case display

    public func sql(for column: ColumnSchema) -> String {
        let identifier = SQLIdentifier(column.name).quoted
        switch self {
        case .raw:
            return identifier
        case .display:
            if column.kind.isNested, column.kind != .json {
                return "to_json(\(identifier)) AS \(identifier)"
            }
            return "CAST(\(identifier) AS VARCHAR) AS \(identifier)"
        }
    }
}

public enum QueryBuildError: Error, Sendable, Equatable, LocalizedError {
    case unsupportedSource(DataSourceKind)
    case unknownColumn(String)
    case noVisibleColumns
    case invalidPagination
    case unsupportedOperation(String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedSource(let kind):
            return "The \(kind.displayName) source is not supported by this query engine."
        case .unknownColumn(let name):
            return "Unknown column \"\(name)\"."
        case .noVisibleColumns:
            return "All columns are hidden."
        case .invalidPagination:
            return "Invalid page size or offset."
        case .unsupportedOperation(let message):
            return message
        }
    }
}

public struct QueryBuilder: Sendable {
    public init() {}

    // MARK: - DuckDB source relations

    public func duckDBSourceSQL(
        for source: DataSource,
        parseOptions: CSVParseOptions,
        csvSampleSize: Int? = nil
    ) throws -> String {
        switch source.kind {
        case .csv:
            return csvRelationSQL(
                url: source.url,
                options: parseOptions,
                defaultDelimiter: nil,
                sampleSize: csvSampleSize
            )
        case .tsv:
            return csvRelationSQL(
                url: source.url,
                options: parseOptions,
                defaultDelimiter: "\t",
                sampleSize: csvSampleSize
            )
        case .jsonl:
            var arguments = [SQLLiteral.path(source.url).sql]
            if parseOptions.ignoreErrors {
                arguments.append("ignore_errors = true")
            }
            return "read_json_auto(\(arguments.joined(separator: ", ")))"
        case .parquet:
            return "read_parquet(\(SQLLiteral.path(source.url).sql))"
        case .duckdb:
            guard let tableName = source.tableName, !tableName.isEmpty else {
                throw QueryBuildError.unsupportedOperation("Select a table or view first.")
            }
            return duckDBTableRelation(schemaName: source.schemaName, tableName: tableName)
        case .sqlite:
            throw QueryBuildError.unsupportedSource(source.kind)
        }
    }

    public func duckDBTableRelation(schemaName: String?, tableName: String) -> String {
        let table = SQLIdentifier(tableName).quoted
        guard let schemaName, !schemaName.isEmpty, schemaName.lowercased() != "main" else {
            return table
        }
        return "\(SQLIdentifier(schemaName).quoted).\(table)"
    }

    // MARK: - Queries

    public func pageSQL(
        state: QueryState,
        schema: TableSchema,
        baseFromSQL: String,
        limit: Int,
        offset: Int,
        projection: QueryProjection = .display
    ) throws -> String {
        guard limit > 0, limit <= 100_000, offset >= 0 else {
            throw QueryBuildError.invalidPagination
        }

        let visibleColumns = try visibleColumns(state: state, schema: schema)
        let cte = try filteredCTE(state: state, schema: schema, baseFromSQL: baseFromSQL)
        let selectList = visibleColumns
            .map { projection.sql(for: $0) }
            .joined(separator: ", ")

        let innerOrderBy = try orderBySQL(state: state, schema: schema, qualifier: "filtered")
        var sql = cte
        sql += ",\n  paged AS (\n    SELECT * FROM filtered"
        if !innerOrderBy.isEmpty {
            sql += "\n    ORDER BY \(innerOrderBy)"
        }
        sql += "\n    LIMIT \(limit) OFFSET \(offset)\n)"
        sql += "\nSELECT \(selectList)\nFROM paged"

        // Re-apply ordering to the already-small page so projected display aliases
        // cannot affect sort resolution and row order is deterministic.
        let outerOrderBy = try orderBySQL(state: state, schema: schema, qualifier: "paged")
        if !outerOrderBy.isEmpty {
            sql += "\nORDER BY \(outerOrderBy)"
        }
        return sql
    }

    public func countSQL(
        state: QueryState,
        schema: TableSchema,
        baseFromSQL: String
    ) throws -> String {
        let cte = try filteredCTE(state: state, schema: schema, baseFromSQL: baseFromSQL)
        return cte + "\nSELECT COUNT(*)\nFROM filtered"
    }

    public func duckDBPageSQL(
        state: QueryState,
        schema: TableSchema,
        limit: Int,
        offset: Int
    ) throws -> String {
        if let fastPage = try parquetFileRowPageSQLIfApplicable(
            state: state,
            schema: schema,
            limit: limit,
            offset: offset
        ) {
            return fastPage
        }

        let from = try duckDBSourceSQL(for: state.source, parseOptions: state.parseOptions)
        return try pageSQL(
            state: state,
            schema: schema,
            baseFromSQL: from,
            limit: limit,
            offset: offset,
            projection: .display
        )
    }

    public func duckDBCountSQL(state: QueryState, schema: TableSchema) throws -> String {
        let from = try duckDBSourceSQL(for: state.source, parseOptions: state.parseOptions)
        return try countSQL(state: state, schema: schema, baseFromSQL: from)
    }

    /// Raw (non-display) SELECT used by exports and profiling.
    public func duckDBFilteredSelectSQL(
        state: QueryState,
        schema: TableSchema,
        columns: [ColumnSchema]? = nil,
        applySorts: Bool = false
    ) throws -> String {
        let from = try duckDBSourceSQL(for: state.source, parseOptions: state.parseOptions)
        return try duckDBFilteredSelectSQL(
            state: state,
            schema: schema,
            baseFromSQL: from,
            columns: columns,
            applySorts: applySorts
        )
    }

    /// Raw SELECT over a registered base relation (for SQLite/DuckDB exports
    /// through the scratchpad view installer).
    public func duckDBFilteredSelectSQL(
        state: QueryState,
        schema: TableSchema,
        baseFromSQL: String,
        columns: [ColumnSchema]? = nil,
        applySorts: Bool = false
    ) throws -> String {
        let cte = try filteredCTE(state: state, schema: schema, baseFromSQL: baseFromSQL)
        let selected = try normalizedColumns(state: state, schema: schema, columns: columns)
        let selectList = selected
            .map { SQLIdentifier($0.name).quoted }
            .joined(separator: ", ")
        var sql = cte + "\nSELECT \(selectList)\nFROM filtered"
        if applySorts {
            let orderBy = try orderBySQL(state: state, schema: schema, qualifier: "filtered")
            if !orderBy.isEmpty {
                sql += "\nORDER BY \(orderBy)"
            }
        }
        return sql
    }

    public func frequencySQL(
        state: QueryState,
        schema: TableSchema,
        columnName: String,
        limit: Int
    ) throws -> String {
        guard limit > 0, limit <= 10_000 else {
            throw QueryBuildError.invalidPagination
        }
        guard let column = schema.column(named: columnName) else {
            throw QueryBuildError.unknownColumn(columnName)
        }
        let identifier = SQLIdentifier(column.name).quoted
        let from = try duckDBSourceSQL(for: state.source, parseOptions: state.parseOptions)
        let cte = try filteredCTE(state: state, schema: schema, baseFromSQL: from)
        return cte + """

        SELECT CAST(\(identifier) AS VARCHAR) AS value,
               CAST(COUNT(*) AS BIGINT) AS cnt,
               CAST(ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 2) AS DOUBLE) AS pct
        FROM filtered
        GROUP BY \(identifier)
        ORDER BY cnt DESC, value ASC
        LIMIT \(limit)
        """
    }

    public func topValuesSQL(
        state: QueryState,
        schema: TableSchema,
        columnName: String,
        limit: Int = 5
    ) throws -> String {
        guard let column = schema.column(named: columnName) else {
            throw QueryBuildError.unknownColumn(columnName)
        }
        let identifier = SQLIdentifier(column.name).quoted
        let from = try duckDBSourceSQL(for: state.source, parseOptions: state.parseOptions)
        let cte = try filteredCTE(state: state, schema: schema, baseFromSQL: from)
        return cte + """

        SELECT CAST(\(identifier) AS VARCHAR) AS value,
               CAST(COUNT(*) AS BIGINT) AS cnt
        FROM filtered
        WHERE \(identifier) IS NOT NULL
        GROUP BY \(identifier)
        ORDER BY cnt DESC, value ASC
        LIMIT \(max(1, limit))
        """
    }

    public func countsSQL(
        state: QueryState,
        schema: TableSchema,
        columnName: String
    ) throws -> String {
        guard let column = schema.column(named: columnName) else {
            throw QueryBuildError.unknownColumn(columnName)
        }
        let identifier = SQLIdentifier(column.name).quoted
        let from = try duckDBSourceSQL(for: state.source, parseOptions: state.parseOptions)
        let cte = try filteredCTE(state: state, schema: schema, baseFromSQL: from)
        return cte + """

        SELECT CAST(COUNT(*) AS BIGINT) AS total_rows,
               CAST(COUNT(\(identifier)) AS BIGINT) AS non_null_rows
        FROM filtered
        """
    }

    public func summarizeSQL(
        state: QueryState,
        schema: TableSchema,
        columnName: String
    ) throws -> String {
        guard let column = schema.column(named: columnName) else {
            throw QueryBuildError.unknownColumn(columnName)
        }
        let filteredSelect = try duckDBFilteredSelectSQL(
            state: state,
            schema: schema,
            columns: [column]
        )
        return "SUMMARIZE " + filteredSelect
    }

    public func histogramSQL(
        state: QueryState,
        schema: TableSchema,
        columnName: String,
        binCount: Int = 20
    ) throws -> String {
        guard binCount > 0, binCount <= 100 else {
            throw QueryBuildError.invalidPagination
        }
        guard let column = schema.column(named: columnName) else {
            throw QueryBuildError.unknownColumn(columnName)
        }

        let identifier = SQLIdentifier(column.name).quoted
        let expression: String
        switch column.kind {
        case .integer, .floatingPoint, .decimal:
            expression = "CAST(\(identifier) AS DOUBLE)"
        case .date:
            expression = "CAST(epoch_ms(CAST(\(identifier) AS TIMESTAMP)) AS DOUBLE)"
        case .timestamp:
            expression = "CAST(epoch_ms(\(identifier)) AS DOUBLE)"
        default:
            throw QueryBuildError.unsupportedOperation(
                "Histograms are only available for numeric, date, and timestamp columns."
            )
        }

        let from = try duckDBSourceSQL(for: state.source, parseOptions: state.parseOptions)
        let cte = try filteredCTE(state: state, schema: schema, baseFromSQL: from)
        let upperBin = binCount - 1
        return cte + """

        , vals AS (
            SELECT \(expression) AS v
            FROM filtered
            WHERE \(identifier) IS NOT NULL
        ), bounds AS (
            SELECT min(v) AS lo, max(v) AS hi FROM vals
        ), binned AS (
            SELECT CASE
                       WHEN bounds.hi = bounds.lo THEN 0
                       ELSE LEAST(\(upperBin), CAST(FLOOR((vals.v - bounds.lo) / (bounds.hi - bounds.lo) * \(binCount)) AS INTEGER))
                   END AS bin,
                   CAST(COUNT(*) AS BIGINT) AS cnt
            FROM vals, bounds
            GROUP BY 1
        )
        SELECT CAST(binned.bin AS BIGINT) AS bin,
               binned.cnt AS cnt,
               bounds.lo AS lo,
               bounds.hi AS hi
        FROM binned, bounds
        ORDER BY 1
        """
    }

    public func stringLengthsSQL(
        state: QueryState,
        schema: TableSchema,
        columnName: String
    ) throws -> String {
        guard let column = schema.column(named: columnName) else {
            throw QueryBuildError.unknownColumn(columnName)
        }
        let identifier = SQLIdentifier(column.name).quoted
        let from = try duckDBSourceSQL(for: state.source, parseOptions: state.parseOptions)
        let cte = try filteredCTE(state: state, schema: schema, baseFromSQL: from)
        return cte + """

        SELECT CAST(min(length(CAST(\(identifier) AS VARCHAR))) AS BIGINT) AS min_len,
               CAST(max(length(CAST(\(identifier) AS VARCHAR))) AS BIGINT) AS max_len
        FROM filtered
        WHERE \(identifier) IS NOT NULL
        """
    }

    // MARK: - Internals

    /// Unordered Parquet pages can be selected by physical file row number.
    /// DuckDB then avoids scanning/decoding all heavy nested columns before the
    /// requested OFFSET window (measured ~307 ms -> ~70 ms on nested.parquet).
    private func parquetFileRowPageSQLIfApplicable(
        state: QueryState,
        schema: TableSchema,
        limit: Int,
        offset: Int
    ) throws -> String? {
        guard state.source.kind == .parquet,
              state.filters.isEmpty,
              state.globalSearch == nil,
              state.sorts.isEmpty,
              !schema.columns.contains(where: { $0.name.lowercased() == "file_row_number" }),
              limit > 0,
              limit <= 100_000,
              offset >= 0,
              offset <= Int.max - limit else {
            return nil
        }

        let visible = try visibleColumns(state: state, schema: schema)
        let selectList = visible
            .map { QueryProjection.display.sql(for: $0) }
            .joined(separator: ", ")
        let upperBound = offset + limit
        let path = SQLLiteral.path(state.source.url).sql

        return """
        WITH base AS (
            SELECT * FROM read_parquet(\(path), file_row_number = true)
            WHERE file_row_number >= \(offset)
              AND file_row_number < \(upperBound)
        )
        SELECT \(selectList)
        FROM base
        ORDER BY file_row_number
        """
    }

    private func csvRelationSQL(
        url: URL,
        options: CSVParseOptions,
        defaultDelimiter: Character?,
        sampleSize: Int? = nil
    ) -> String {
        var arguments = [SQLLiteral.path(url).sql]

        if let delimiter = options.delimiter ?? defaultDelimiter {
            arguments.append("delim = \(SQLLiteral.text(String(delimiter)).sql)")
        }
        arguments.append("header = \(options.hasHeader ? "true" : "false")")
        if let sampleSize, sampleSize > 0 {
            arguments.append("sample_size = \(sampleSize)")
        }
        if options.ignoreErrors {
            arguments.append("ignore_errors = true")
        }
        if options.skipRows > 0 {
            arguments.append("skip = \(options.skipRows)")
        }
        return "read_csv_auto(\(arguments.joined(separator: ", ")))"
    }

    private func visibleColumns(state: QueryState, schema: TableSchema) throws -> [ColumnSchema] {
        let visible = schema.columns.filter { !state.hiddenColumns.contains($0.name) }
        guard !visible.isEmpty else { throw QueryBuildError.noVisibleColumns }
        return visible
    }

    private func normalizedColumns(
        state: QueryState,
        schema: TableSchema,
        columns: [ColumnSchema]?
    ) throws -> [ColumnSchema] {
        guard let columns else {
            return try visibleColumns(state: state, schema: schema)
        }
        guard !columns.isEmpty else { throw QueryBuildError.noVisibleColumns }
        for column in columns where schema.column(named: column.name) == nil {
            throw QueryBuildError.unknownColumn(column.name)
        }
        return columns
    }

    private func filteredCTE(
        state: QueryState,
        schema: TableSchema,
        baseFromSQL: String
    ) throws -> String {
        let predicates = try predicatesSQL(state: state, schema: schema)

        var sql = "WITH base AS (\n    SELECT * FROM \(baseFromSQL)\n), filtered AS (\n    SELECT * FROM base"
        if !predicates.isEmpty {
            sql += "\n    WHERE " + predicates.joined(separator: "\n      AND ")
        }
        sql += "\n)"
        return sql
    }

    private func predicatesSQL(state: QueryState, schema: TableSchema) throws -> [String] {
        var predicates: [String] = []
        for predicate in state.filters {
            predicates.append(try sql(for: predicate, schema: schema))
        }

        let search = state.globalSearch?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let search, !search.isEmpty {
            let visible = try visibleColumns(state: state, schema: schema)
            let literal = SQLLiteral.text(search).sql
            let searchPredicates = visible.map { column -> String in
                let identifier = SQLIdentifier(column.name).quoted
                return "(instr(lower(CAST(\(identifier) AS VARCHAR)), lower(\(literal))) > 0)"
            }
            if !searchPredicates.isEmpty {
                predicates.append("(" + searchPredicates.joined(separator: " OR ") + ")")
            }
        }
        return predicates
    }

    private func sql(for predicate: QueryPredicate, schema: TableSchema) throws -> String {
        let column = SQLIdentifier(predicate.columnName)
        guard schema.column(named: predicate.columnName) != nil else {
            throw QueryBuildError.unknownColumn(predicate.columnName)
        }

        switch predicate {
        case .equals(_, let value):
            if case .null = value {
                return "(\(column.quoted) IS NULL)"
            }
            return "(\(column.quoted) = \(value.literal.sql))"
        case .equalsText(_, let value):
            return "(CAST(\(column.quoted) AS VARCHAR) = \(SQLLiteral.text(value).sql))"
        case .notEquals(_, let value):
            if case .null = value {
                return "(\(column.quoted) IS NOT NULL)"
            }
            return "(\(column.quoted) <> \(value.literal.sql))"
        case .contains(_, let value):
            let literal = SQLLiteral.text(value).sql
            return "(instr(lower(CAST(\(column.quoted) AS VARCHAR)), lower(\(literal))) > 0)"
        case .isNull(_):
            return "(\(column.quoted) IS NULL)"
        case .isNotNull(_):
            return "(\(column.quoted) IS NOT NULL)"
        case .range(_, let lower, let upper):
            var parts: [String] = []
            if let lower, !isNull(lower) {
                parts.append("\(column.quoted) >= \(lower.literal.sql)")
            }
            if let upper, !isNull(upper) {
                parts.append("\(column.quoted) <= \(upper.literal.sql)")
            }
            if parts.isEmpty {
                return "(1 = 1)"
            }
            return "(" + parts.joined(separator: " AND ") + ")"
        }
    }

    private func isNull(_ value: FilterValue) -> Bool {
        if case .null = value { return true }
        return false
    }

    private func orderBySQL(
        state: QueryState,
        schema: TableSchema,
        qualifier: String
    ) throws -> String {
        var terms: [String] = []
        for sort in state.sorts {
            guard schema.column(named: sort.columnName) != nil else {
                throw QueryBuildError.unknownColumn(sort.columnName)
            }
            let identifier = SQLIdentifier(sort.columnName).quoted
            terms.append("\(qualifier).\(identifier) \(sort.ascending ? "ASC" : "DESC")")
        }
        return terms.joined(separator: ", ")
    }
}
