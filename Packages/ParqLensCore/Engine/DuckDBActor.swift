import DuckDB
import Foundation

public actor DuckDBActor: TabularDataSource {
    private let database: Database
    private let interactiveLane: DuckDBLane
    private let backgroundLane: DuckDBLane

    public init(databaseFile: URL? = nil) throws {
        do {
            let database: Database
            if let databaseFile {
                let configuration = Database.Configuration()
                try configuration.setValue("READ_ONLY", forKey: "access_mode")
                database = try Database(
                    store: .file(at: databaseFile),
                    configuration: configuration
                )
            } else {
                database = try Database(store: .inMemory)
            }
            self.database = database
            self.interactiveLane = try DuckDBLane(database: database)
            self.backgroundLane = try DuckDBLane(database: database)
        } catch {
            throw EngineError(
                category: .connection,
                message: "Could not initialize DuckDB: \(String(describing: error))"
            )
        }
    }

    public nonisolated func schema(
        for source: DataSource,
        parseOptions: CSVParseOptions
    ) async throws -> TableSchema {
        try await backgroundLane.schema(for: source, parseOptions: parseOptions)
    }

    public nonisolated func totalRowCount(
        for source: DataSource,
        parseOptions: CSVParseOptions
    ) async throws -> UInt64 {
        try await backgroundLane.totalRowCount(for: source, parseOptions: parseOptions)
    }

    public nonisolated func filteredRowCount(
        state: QueryState,
        schema: TableSchema
    ) async throws -> UInt64 {
        try await backgroundLane.filteredRowCount(state: state, schema: schema)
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
            limit: limit,
            offset: offset,
            generation: generation
        )
    }

    public nonisolated func detectedDelimiter(
        for source: DataSource,
        parseOptions: CSVParseOptions
    ) async throws -> Character? {
        try await backgroundLane.detectedDelimiter(for: source, parseOptions: parseOptions)
    }

    public nonisolated func frequency(
        state: QueryState,
        schema: TableSchema,
        columnName: String,
        limit: Int
    ) async throws -> [FrequencyEntry] {
        try await interactiveLane.frequency(
            state: state,
            schema: schema,
            columnName: columnName,
            limit: limit
        )
    }

    public nonisolated func profile(
        state: QueryState,
        schema: TableSchema,
        columnName: String
    ) async throws -> ColumnProfile {
        try await backgroundLane.profile(
            state: state,
            schema: schema,
            columnName: columnName
        )
    }

    public nonisolated func tables(for source: DataSource) async throws -> [DatabaseTable] {
        try await backgroundLane.tables(for: source)
    }
}

private actor DuckDBLane {
    private let connection: Connection
    private let builder = QueryBuilder()

    init(database: Database) throws {
        self.connection = try database.connect()
    }

    func schema(for source: DataSource, parseOptions: CSVParseOptions) throws -> TableSchema {
        let fromSQL: String
        do {
            fromSQL = try builder.duckDBSourceSQL(for: source, parseOptions: parseOptions)
        } catch {
            throw error as? EngineError ?? EngineError(
                category: .schema,
                message: error.localizedDescription
            )
        }

        let sql = "DESCRIBE SELECT * FROM \(fromSQL)"
        let result = try query(sql, category: .schema)

        guard result.columnCount > 0 else {
            throw EngineError(category: .schema, message: "The source has no columns.", sql: sql)
        }

        let nameIndex = result.index(forColumnName: "column_name") ?? 0
        let typeIndex = result.index(forColumnName: "column_type") ?? 1
        let nullableIndex = result.index(forColumnName: "null") ?? 2

        let names = result.column(at: nameIndex).cast(to: String.self)
        let typeNames = result.column(at: typeIndex).cast(to: String.self)
        let nullableValues = result.column(at: nullableIndex).cast(to: String.self)

        var columns: [ColumnSchema] = []
        columns.reserveCapacity(Int(result.rowCount))
        for rowIndex in 0..<result.rowCount {
            guard let name = names[rowIndex], let typeName = typeNames[rowIndex] else { continue }
            let nullable = (nullableValues[rowIndex] ?? "YES").uppercased() != "NO"
            columns.append(ColumnSchema(name: name, typeName: typeName, nullable: nullable))
        }

        guard !columns.isEmpty else {
            throw EngineError(category: .schema, message: "Could not read the source schema.", sql: sql)
        }
        return TableSchema(
            columns: columns,
            sourceKind: source.kind,
            tableName: source.tableName
        )
    }

    func tables(for source: DataSource) throws -> [DatabaseTable] {
        guard source.kind == .duckdb else { return [] }

        let sql = """
        SELECT schema_name, table_name AS object_name, 'table' AS object_type,
               CAST(estimated_size AS BIGINT) AS row_count
        FROM duckdb_tables()
        WHERE schema_name NOT IN ('information_schema', 'pg_catalog')
        UNION ALL
        SELECT schema_name, view_name AS object_name, 'view' AS object_type,
               CAST(NULL AS BIGINT) AS row_count
        FROM duckdb_views()
        WHERE internal = false
          AND schema_name NOT IN ('information_schema', 'pg_catalog')
        ORDER BY object_type, object_name
        """

        let result = try query(sql, category: .schema)
        let schemas = result.column(at: 0).cast(to: String.self)
        let names = result.column(at: 1).cast(to: String.self)
        let types = result.column(at: 2).cast(to: String.self)
        let counts = result.column(at: 3).cast(to: Int64.self)

        var tables: [DatabaseTable] = []
        tables.reserveCapacity(Int(result.rowCount))
        for row in 0..<result.rowCount {
            guard let name = names[row], let type = types[row] else { continue }
            tables.append(
                DatabaseTable(
                    schemaName: schemas[row],
                    name: name,
                    kind: type == "view" ? .view : .table,
                    rowCountHint: counts[row].map { UInt64(max(0, $0)) }
                )
            )
        }
        return tables
    }

    func totalRowCount(for source: DataSource, parseOptions: CSVParseOptions) throws -> UInt64 {
        let fromSQL = try builder.duckDBSourceSQL(for: source, parseOptions: parseOptions)
        let sql = "SELECT COUNT(*) FROM \(fromSQL)"
        return try scalarUInt64(sql)
    }

    func detectedDelimiter(for source: DataSource, parseOptions: CSVParseOptions) throws -> Character? {
        guard source.kind == .csv || source.kind == .tsv else { return nil }

        var arguments = [SQLLiteral.path(source.url).sql]
        arguments.append("header = \(parseOptions.hasHeader ? "true" : "false")")
        arguments.append("ignore_errors = true")
        let sql = "SELECT Delimiter FROM sniff_csv(\(arguments.joined(separator: ", ")))"

        let result = try query(sql, category: .schema)
        guard result.columnCount > 0, result.rowCount > 0 else { return nil }
        let values = result.column(at: 0).cast(to: String.self)
        guard let rawValue = values[0], let delimiter = rawValue.first else { return nil }
        return delimiter
    }

    func filteredRowCount(state: QueryState, schema: TableSchema) throws -> UInt64 {
        let sql = try builder.duckDBCountSQL(state: state, schema: schema)
        return try scalarUInt64(sql)
    }

    func frequency(
        state: QueryState,
        schema: TableSchema,
        columnName: String,
        limit: Int
    ) throws -> [FrequencyEntry] {
        let sql = try builder.frequencySQL(
            state: state,
            schema: schema,
            columnName: columnName,
            limit: limit
        )
        let result = try query(sql, category: .query)
        guard result.columnCount >= 3 else {
            throw EngineError(category: .query, message: "Frequency query returned an unexpected shape.", sql: sql)
        }

        let values = result.column(at: 0).cast(to: String.self)
        let counts = result.column(at: 1).cast(to: Int64.self)
        let percentages = result.column(at: 2).cast(to: Double.self)

        var entries: [FrequencyEntry] = []
        entries.reserveCapacity(Int(result.rowCount))
        for row in 0..<result.rowCount {
            guard let count = counts[row] else { continue }
            entries.append(
                FrequencyEntry(
                    value: values[row],
                    count: count,
                    percentage: percentages[row] ?? 0
                )
            )
        }
        return entries
    }

    func profile(
        state: QueryState,
        schema: TableSchema,
        columnName: String
    ) throws -> ColumnProfile {
        guard let column = schema.column(named: columnName) else {
            throw QueryBuildError.unknownColumn(columnName)
        }

        let start = DispatchTime.now().uptimeNanoseconds

        let summarySQL = try builder.summarizeSQL(
            state: state,
            schema: schema,
            columnName: columnName
        )
        let summary = try query(summarySQL, category: .query)
        guard summary.rowCount > 0 else {
            throw EngineError(category: .query, message: "SUMMARIZE returned no rows.", sql: summarySQL)
        }

        func summaryString(_ name: String) -> String? {
            guard let index = summary.index(forColumnName: name) else { return nil }
            return summary.column(at: index).cast(to: String.self)[0]
        }

        func summaryInt64(_ name: String) -> Int64? {
            guard let index = summary.index(forColumnName: name) else { return nil }
            return summary.column(at: index).cast(to: Int64.self)[0]
        }

        let countsSQL = try builder.countsSQL(
            state: state,
            schema: schema,
            columnName: columnName
        )
        let counts = try query(countsSQL, category: .query)
        guard counts.rowCount > 0 else {
            throw EngineError(category: .query, message: "Profile counts returned no rows.", sql: countsSQL)
        }
        let totalRows = counts.column(at: 0).cast(to: Int64.self)[0] ?? 0
        let nonNullRows = counts.column(at: 1).cast(to: Int64.self)[0] ?? 0
        let nullPercentage = totalRows > 0
            ? (Double(totalRows - nonNullRows) / Double(totalRows)) * 100
            : 0

        var histogram: [HistogramBin] = []
        if column.kind == .integer
            || column.kind == .floatingPoint
            || column.kind == .decimal
            || column.kind == .date
            || column.kind == .timestamp {
            let histogramSQL = try builder.histogramSQL(
                state: state,
                schema: schema,
                columnName: columnName,
                binCount: 20
            )
            let histogramResult = try query(histogramSQL, category: .query)
            if histogramResult.rowCount > 0 {
                let bins = histogramResult.column(at: 0).cast(to: Int64.self)
                let countsByBin = histogramResult.column(at: 1).cast(to: Int64.self)
                let lowerBounds = histogramResult.column(at: 2).cast(to: Double.self)
                let upperBounds = histogramResult.column(at: 3).cast(to: Double.self)

                let lower = lowerBounds[0] ?? 0
                let upper = upperBounds[0] ?? lower
                var countMap: [Int: Int64] = [:]
                for row in 0..<histogramResult.rowCount {
                    guard let bin = bins[row], let count = countsByBin[row] else { continue }
                    countMap[Int(bin)] = count
                }

                let span = upper - lower
                for index in 0..<20 {
                    let binLower = lower + span * Double(index) / 20
                    let binUpper = lower + span * Double(index + 1) / 20
                    histogram.append(
                        HistogramBin(
                            index: index,
                            lowerBound: binLower,
                            upperBound: binUpper,
                            count: countMap[index] ?? 0
                        )
                    )
                }
            }
        }

        var topValues: [FrequencyEntry] = []
        if column.kind == .text || column.kind == .boolean {
            let topSQL = try builder.topValuesSQL(
                state: state,
                schema: schema,
                columnName: columnName,
                limit: 5
            )
            let topResult = try query(topSQL, category: .query)
            let values = topResult.column(at: 0).cast(to: String.self)
            let topCounts = topResult.column(at: 1).cast(to: Int64.self)
            for row in 0..<topResult.rowCount {
                guard let count = topCounts[row] else { continue }
                let percentage = nonNullRows > 0
                    ? (Double(count) / Double(nonNullRows)) * 100
                    : 0
                topValues.append(
                    FrequencyEntry(value: values[row], count: count, percentage: percentage)
                )
            }
        }

        var minStringLength: Int64?
        var maxStringLength: Int64?
        if column.kind == .text {
            let lengthsSQL = try builder.stringLengthsSQL(
                state: state,
                schema: schema,
                columnName: columnName
            )
            let lengths = try query(lengthsSQL, category: .query)
            if lengths.rowCount > 0 {
                minStringLength = lengths.column(at: 0).cast(to: Int64.self)[0]
                maxStringLength = lengths.column(at: 1).cast(to: Int64.self)[0]
            }
        }

        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
        return ColumnProfile(
            columnName: columnName,
            columnType: summaryString("column_type") ?? column.typeName,
            totalRows: totalRows,
            nonNullCount: nonNullRows,
            nullPercentage: nullPercentage,
            approxDistinct: summaryInt64("approx_unique"),
            minText: summaryString("min"),
            maxText: summaryString("max"),
            meanText: summaryString("avg"),
            medianText: summaryString("q50"),
            p25Text: summaryString("q25"),
            p75Text: summaryString("q75"),
            histogram: histogram,
            topValues: topValues,
            minStringLength: minStringLength,
            maxStringLength: maxStringLength,
            durationMilliseconds: elapsed
        )
    }

    func fetchPage(
        state: QueryState,
        schema: TableSchema,
        limit: Int,
        offset: Int,
        generation: UInt64
    ) throws -> RowPage {
        let sql: String
        do {
            sql = try builder.duckDBPageSQL(state: state, schema: schema, limit: limit, offset: offset)
        } catch {
            throw error as? EngineError ?? EngineError(
                category: .query,
                message: error.localizedDescription
            )
        }

        let start = DispatchTime.now().uptimeNanoseconds
        let result = try query(sql, category: .query)
        let queryEnd = DispatchTime.now().uptimeNanoseconds
        let rows = try decodeRows(result, state: state, schema: schema)
        let end = DispatchTime.now().uptimeNanoseconds

        return RowPage(
            generation: generation,
            offset: offset,
            rows: rows,
            durationMilliseconds: Double(end - start) / 1_000_000,
            queryMilliseconds: Double(queryEnd - start) / 1_000_000,
            extractionMilliseconds: Double(end - queryEnd) / 1_000_000
        )
    }

    private func scalarUInt64(_ sql: String) throws -> UInt64 {
        let result = try query(sql, category: .query)
        guard result.columnCount > 0, result.rowCount > 0 else {
            throw EngineError(category: .query, message: "The query returned no rows.", sql: sql)
        }
        let values = result.column(at: 0).cast(to: Int64.self)
        guard let value = values[0] else {
            throw EngineError(category: .query, message: "The row count was NULL.", sql: sql)
        }
        return UInt64(max(0, value))
    }

    private func decodeRows(
        _ result: ResultSet,
        state: QueryState,
        schema: TableSchema
    ) throws -> [GridRow] {
        let visibleColumns = schema.columns.filter { !state.hiddenColumns.contains($0.name) }
        guard Int(result.columnCount) == visibleColumns.count else {
            throw EngineError(
                category: .query,
                message: "Unexpected result shape: expected \(visibleColumns.count) columns, got \(result.columnCount)."
            )
        }

        let stringColumns = (0..<result.columnCount).map {
            result.column(at: $0).cast(to: String.self)
        }

        var rows: [GridRow] = []
        rows.reserveCapacity(Int(result.rowCount))

        for rowIndex in 0..<result.rowCount {
            var cells: [CellValue] = []
            cells.reserveCapacity(visibleColumns.count)

            for (columnIndex, column) in visibleColumns.enumerated() {
                let rawValue = stringColumns[columnIndex][rowIndex]

                guard let rawValue else {
                    cells.append(.null)
                    continue
                }

                if let nestedKind = column.kind.nestedKind {
                    cells.append(CellValueFactory.nestedColumn(rawValue, kind: nestedKind))
                } else {
                    cells.append(CellValueFactory.textOrJSON(rawValue))
                }
            }

            rows.append(GridRow(cells: cells))
        }

        return rows
    }

    private func query(_ sql: String, category: EngineError.Category) throws -> ResultSet {
        #if DEBUG
        precondition(!Thread.isMainThread, "DuckDB queries must run off the main thread.")
        #endif

        let normalized = sql.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard normalized.hasPrefix("SELECT")
                || normalized.hasPrefix("WITH")
                || normalized.hasPrefix("DESCRIBE")
                || normalized.hasPrefix("SUMMARIZE")
                || normalized.hasPrefix("EXPLAIN")
                || normalized.hasPrefix("SHOW") else {
            throw EngineError(
                category: .query,
                message: "DuckDB connections in ParqLens are read-only.",
                sql: sql
            )
        }

        do {
            return try connection.query(sql)
        } catch {
            throw makeEngineError(error, sql: sql, category: category)
        }
    }

    private func makeEngineError(
        _ error: Error,
        sql: String,
        category: EngineError.Category
    ) -> EngineError {
        if let engineError = error as? EngineError {
            return engineError
        }

        var message = String(describing: error)
        if let databaseError = error as? DatabaseError {
            switch databaseError {
            case .connectionQueryError(let reason),
                 .preparedStatementQueryError(let reason),
                 .preparedStatementFailedToInitialize(let reason),
                 .preparedStatementFailedToBindParameter(let reason):
                if let reason, !reason.isEmpty { message = reason }
            case .databaseFailedToInitialize(let reason):
                if let reason, !reason.isEmpty { message = reason }
            case .connectionFailedToInitialize:
                message = "Could not open a DuckDB connection."
            default:
                break
            }
        }

        return EngineError(
            category: category,
            message: message,
            sql: sql,
            looksLikeCSVParseFailure: sql.lowercased().contains("read_csv")
        )
    }
}
