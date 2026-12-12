import DuckDB
import Foundation

public struct QuickLookPreview: Sendable {
    public static let previewRowLimit = 50
    public static let previewColumnLimit = 40
    public static let memoryLimitRequested = "64MB"
    public static let threadLimit = 1

    public let html: String
    public let formatName: String
    public let fileSizeBytes: Int64?
    public let totalRowCount: UInt64?
    public let previewRowCount: Int
    public let columns: [ColumnSchema]
    public let rows: [[CellValue]]
    public let memoryLimitSetting: String?
    public let threadSetting: String?
    public let rowCountNote: String?
    public let usedFallback: Bool
    public let fallbackReason: String?

    public var previewColumnCount: Int {
        min(columns.count, Self.previewColumnLimit)
    }

    public var isColumnLimited: Bool {
        columns.count > Self.previewColumnLimit
    }

    public init(
        html: String,
        formatName: String,
        fileSizeBytes: Int64?,
        totalRowCount: UInt64?,
        previewRowCount: Int,
        columns: [ColumnSchema],
        rows: [[CellValue]],
        memoryLimitSetting: String?,
        threadSetting: String?,
        rowCountNote: String? = nil,
        usedFallback: Bool = false,
        fallbackReason: String? = nil
    ) {
        self.html = html
        self.formatName = formatName
        self.fileSizeBytes = fileSizeBytes
        self.totalRowCount = totalRowCount
        self.previewRowCount = previewRowCount
        self.columns = columns
        self.rows = rows
        self.memoryLimitSetting = memoryLimitSetting
        self.threadSetting = threadSetting
        self.rowCountNote = rowCountNote
        self.usedFallback = usedFallback
        self.fallbackReason = fallbackReason
    }
}

public enum QuickLookPreviewBuilder {
    public static let timeoutSeconds: TimeInterval = 2.0
    public static let largeCSVCountThresholdBytes: Int64 = 25 * 1024 * 1024

    public static func build(for url: URL) async throws -> QuickLookPreview {
        try await build(for: url, largeCSVCountThreshold: largeCSVCountThresholdBytes)
    }

    public static func build(
        for url: URL,
        largeCSVCountThreshold: Int64
    ) async throws -> QuickLookPreview {
        try await Task.detached(priority: .userInitiated) {
            try buildSynchronously(
                for: url,
                largeCSVCountThreshold: largeCSVCountThreshold
            )
        }.value
    }

    /// Hard-timeout wrapper used by the Quick Look extension. The timed-out
    /// operation may finish in the background, but the preview reply is sent
    /// immediately with a graceful fallback.
    public static func buildPreview(
        for url: URL,
        timeout: TimeInterval = timeoutSeconds
    ) async -> QuickLookPreview {
        let gate = QuickLookRaceGate()
        return await withCheckedContinuation { continuation in
            Task.detached(priority: .userInitiated) {
                do {
                    let preview = try await build(for: url)
                    if await gate.claim() {
                        continuation.resume(returning: preview)
                    }
                } catch {
                    if await gate.claim() {
                        continuation.resume(
                            returning: fallback(for: url, reason: error.localizedDescription)
                        )
                    }
                }
            }

            Task.detached(priority: .utility) {
                try? await Task.sleep(
                    nanoseconds: UInt64(max(0.05, timeout) * 1_000_000_000)
                )
                if await gate.claim() {
                    continuation.resume(
                        returning: fallback(
                            for: url,
                            reason: "Preview exceeded the \(Int(timeout)) second limit."
                        )
                    )
                }
            }
        }
    }

    public static func fallback(for url: URL, reason: String) -> QuickLookPreview {
        let kind = DataSourceKind.detect(from: url)
        let format = kind?.displayName ?? url.pathExtension.uppercased()
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?
            .int64Value
        let html = QuickLookHTMLRenderer.fallback(
            title: url.lastPathComponent,
            formatName: format,
            fileSizeBytes: size,
            reason: reason
        )
        return QuickLookPreview(
            html: html,
            formatName: format,
            fileSizeBytes: size,
            totalRowCount: nil,
            previewRowCount: 0,
            columns: [],
            rows: [],
            memoryLimitSetting: nil,
            threadSetting: nil,
            usedFallback: true,
            fallbackReason: reason
        )
    }

    // MARK: - Build

    private static func buildSynchronously(
        for url: URL,
        largeCSVCountThreshold: Int64
    ) throws -> QuickLookPreview {
        guard let kind = DataSourceKind.detect(from: url) else {
            throw EngineError(
                category: .unsupported,
                message: "Quick Look does not support .\(url.pathExtension) files."
            )
        }

        switch kind {
        case .sqlite:
            return try buildSQLite(url: url, kind: kind)
        case .duckdb:
            return try buildDuckDBFile(url: url, kind: kind)
        case .jsonl:
            return try buildJSONL(url: url, kind: kind)
        case .csv, .tsv, .parquet:
            return try buildDuckDBRelation(
                url: url,
                kind: kind,
                largeCSVCountThreshold: largeCSVCountThreshold
            )
        }
    }

    private static func buildSQLite(url: URL, kind: DataSourceKind) throws -> QuickLookPreview {
        let semaphore = DispatchSemaphore(value: 0)
        let box = QuickLookResultBox()
        Task.detached(priority: .userInitiated) {
            do {
                let engine = try SQLiteSourceActor(url: url)
                let source = DataSource(url: url, kind: .sqlite)
                let tables = try await engine.tables(for: source)
                guard let table = tables.first(where: { $0.kind == .table }) ?? tables.first else {
                    throw EngineError(category: .schema, message: "The database contains no tables.")
                }
                let selected = DataSource(url: url, kind: .sqlite, tableName: table.name)
                let schema = try await engine.schema(for: selected, parseOptions: CSVParseOptions())
                let total = try await engine.totalRowCount(
                    for: selected,
                    parseOptions: CSVParseOptions()
                )
                let page = try await engine.fetchPage(
                    state: QueryState(source: selected),
                    schema: schema,
                    limit: QuickLookPreview.previewRowLimit,
                    offset: 0,
                    generation: 1
                )
                let rows = Array(page.rows.prefix(QuickLookPreview.previewRowLimit))
                let size = fileSize(of: url)
                let html = QuickLookHTMLRenderer.render(
                    title: url.lastPathComponent,
                    formatName: kind.displayName,
                    fileSizeBytes: size,
                    totalRowCount: total,
                    tableName: table.displayName,
                    columns: schema.columns,
                    rows: rows,
                    memoryLimitSetting: nil,
                    threadSetting: nil
                )
                box.set(
                    .success(
                        QuickLookPreview(
                            html: html,
                            formatName: kind.displayName,
                            fileSizeBytes: size,
                            totalRowCount: total,
                            previewRowCount: rows.count,
                            columns: schema.columns,
                            rows: rows.map(\.cells),
                            memoryLimitSetting: nil,
                            threadSetting: nil
                        )
                    )
                )
            } catch {
                box.set(.failure(error))
            }
            semaphore.signal()
        }
        semaphore.wait()
        return try box.get()
    }

    private static func buildDuckDBFile(url: URL, kind: DataSourceKind) throws -> QuickLookPreview {
        let reader = try QuickLookDuckDBReader(databaseFile: url)
        let tables = try reader.tables()
        guard let table = tables.first(where: { $0.kind == .table }) ?? tables.first else {
            throw EngineError(category: .schema, message: "The database contains no tables or views.")
        }
        let relation = QueryBuilder().duckDBTableRelation(
            schemaName: table.schemaName,
            tableName: table.name
        )
        return try reader.preview(
            relationSQL: relation,
            tableName: table.displayName,
            title: url.lastPathComponent,
            kind: kind,
            fileSizeBytes: fileSize(of: url)
        )
    }

    private static func buildDuckDBRelation(
        url: URL,
        kind: DataSourceKind,
        largeCSVCountThreshold: Int64
    ) throws -> QuickLookPreview {
        var options = CSVParseOptions(
            delimiter: kind == .tsv ? "\t" : nil,
            hasHeader: true,
            ignoreErrors: true,
            skipRows: 0,
            encoding: .utf8
        )
        let reader = try QuickLookDuckDBReader(databaseFile: nil)

        if kind.isCSVLike, options.delimiter == nil {
            if let delimiter = try reader.detectCSVDelimiter(url: url) {
                options.delimiter = delimiter
            }
        }

        let fileSize = fileSize(of: url)
        let skipExactCount = kind.isCSVLike
            && (fileSize ?? 0) > largeCSVCountThreshold
        let rowCountNote = skipExactCount
            ? "Large CSV (\(ByteCountFormatter.string(fromByteCount: fileSize ?? 0, countStyle: .file))) · exact row count skipped"
            : nil

        let relation = try QueryBuilder().duckDBSourceSQL(
            for: DataSource(url: url, kind: kind),
            parseOptions: options,
            csvSampleSize: kind.isCSVLike ? 2_048 : nil
        )
        return try reader.preview(
            relationSQL: relation,
            tableName: nil,
            title: url.lastPathComponent,
            kind: kind,
            fileSizeBytes: fileSize,
            countRows: !skipExactCount,
            rowCountNote: rowCountNote
        )
    }

    private static func buildJSONL(url: URL, kind: DataSourceKind) throws -> QuickLookPreview {
        let reader = try QuickLookDuckDBReader(databaseFile: nil)
        let rawObjects = try reader.jsonObjectStrings(
            url: url,
            limit: QuickLookPreview.previewRowLimit
        )
        var objects: [[String: Any]] = []
        objects.reserveCapacity(rawObjects.count)
        for raw in rawObjects {
            guard let data = raw.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data),
                  let dictionary = object as? [String: Any] else {
                continue
            }
            objects.append(dictionary)
        }

        let columns = inferJSONColumns(objects)
        let rows = jsonRows(objects, columns: columns)
        let total = try countJSONLines(url: url)

        let html = QuickLookHTMLRenderer.render(
            title: url.lastPathComponent,
            formatName: kind.displayName,
            fileSizeBytes: fileSize(of: url),
            totalRowCount: total,
            tableName: nil,
            columns: columns,
            rows: rows,
            memoryLimitSetting: reader.memoryLimitSetting,
            threadSetting: reader.threadSetting
        )

        return QuickLookPreview(
            html: html,
            formatName: kind.displayName,
            fileSizeBytes: fileSize(of: url),
            totalRowCount: total,
            previewRowCount: rows.count,
            columns: columns,
            rows: rows.map(\.cells),
            memoryLimitSetting: reader.memoryLimitSetting,
            threadSetting: reader.threadSetting
        )
    }

    private static func inferJSONColumns(_ objects: [[String: Any]]) -> [ColumnSchema] {
        var names: [String] = []
        var seen: Set<String> = []
        for object in objects {
            for key in object.keys.sorted() where !seen.contains(key) {
                seen.insert(key)
                names.append(key)
            }
        }

        return names.map { name in
            var kind: ColumnKind = .text
            var typeName = "VARCHAR"
            for object in objects {
                guard let value = object[name], !(value is NSNull) else { continue }
                if value is String {
                    kind = .text
                    typeName = "VARCHAR"
                } else if value is [Any] {
                    kind = .list
                    typeName = "LIST"
                } else if value is [String: Any] {
                    kind = .structType
                    typeName = "STRUCT"
                } else if let number = value as? NSNumber {
                    if CFGetTypeID(number) == CFBooleanGetTypeID() {
                        kind = .boolean
                        typeName = "BOOLEAN"
                    } else if number.objCType.pointee == 100 || number.objCType.pointee == 102 {
                        kind = .floatingPoint
                        typeName = "DOUBLE"
                    } else {
                        kind = .integer
                        typeName = "BIGINT"
                    }
                }
                break
            }
            return ColumnSchema(
                name: name,
                typeName: typeName,
                nullable: true,
                kind: kind
            )
        }
    }

    private static func jsonRows(
        _ objects: [[String: Any]],
        columns: [ColumnSchema]
    ) -> [GridRow] {
        objects.map { object in
            let cells = columns.map { column -> CellValue in
                guard let value = object[column.name] else { return .null }
                return jsonCell(value, column: column)
            }
            return GridRow(cells: cells)
        }
    }

    private static func jsonCell(_ value: Any, column: ColumnSchema) -> CellValue {
        if value is NSNull {
            return .null
        }
        if let string = value as? String {
            return .text(string)
        }
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                return .text(number.boolValue ? "true" : "false")
            }
            return .text(number.stringValue)
        }
        if let nested = value as? [String: Any] {
            let json = (try? JSONSerialization.data(
                withJSONObject: nested,
                options: [.sortedKeys]
            )).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
            return .nested(
                kind: .structValue,
                preview: "{ \(nested.count) keys }",
                json: json
            )
        }
        if let nested = value as? [Any] {
            let json = (try? JSONSerialization.data(
                withJSONObject: nested,
                options: [.sortedKeys]
            )).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
            return .nested(
                kind: .list,
                preview: "[ \(nested.count) items ]",
                json: json
            )
        }
        return .text(String(describing: value))
    }

    private static func countJSONLines(url: URL) throws -> UInt64 {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        var count: UInt64 = 0
        var hasContent = false
        while let data = try handle.read(upToCount: 256 * 1024), !data.isEmpty {
            for byte in data {
                if byte == 0x0A {
                    if hasContent { count += 1 }
                    hasContent = false
                } else if byte != 0x20 && byte != 0x09 && byte != 0x0D {
                    hasContent = true
                }
            }
        }
        if hasContent { count += 1 }
        return count
    }

    private static func fileSize(of url: URL) -> Int64? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
    }
}

private actor QuickLookRaceGate {
    private var claimed = false

    func claim() -> Bool {
        guard !claimed else { return false }
        claimed = true
        return true
    }
}

private final class QuickLookResultBox: @unchecked Sendable {
    private let lock = NSLock()
    private var result: Result<QuickLookPreview, Error>?

    func set(_ result: Result<QuickLookPreview, Error>) {
        lock.lock()
        self.result = result
        lock.unlock()
    }

    func get() throws -> QuickLookPreview {
        lock.lock()
        defer { lock.unlock() }
        guard let result else {
            throw EngineError(category: .query, message: "Quick Look returned no preview.")
        }
        return try result.get()
    }
}

// MARK: - DuckDB reader

private final class QuickLookDuckDBReader {
    private let database: Database
    let connection: Connection
    let memoryLimitSetting: String?
    let threadSetting: String?

    init(databaseFile: URL?) throws {
        if let databaseFile {
            let configuration = Database.Configuration()
            try configuration.setValue("READ_ONLY", forKey: "access_mode")
            self.database = try Database(store: .file(at: databaseFile), configuration: configuration)
        } else {
            self.database = try Database(store: .inMemory)
        }

        self.connection = try database.connect()
        #if DEBUG
        precondition(!Thread.isMainThread, "Quick Look DuckDB queries must run off the main thread.")
        #endif
        try connection.execute("SET memory_limit='64MB'")
        try connection.execute("SET threads=1")

        let settings = try connection.query("""
        SELECT CAST(current_setting('memory_limit') AS VARCHAR) AS memory_limit,
               CAST(current_setting('threads') AS VARCHAR) AS threads
        """)
        self.memoryLimitSetting = settings.column(at: 0).cast(to: String.self)[0]
        self.threadSetting = settings.column(at: 1).cast(to: String.self)[0]
    }

    func detectCSVDelimiter(url: URL) throws -> Character? {
        let sql = """
        SELECT Delimiter
        FROM sniff_csv(\(SQLLiteral.path(url).sql), header = true, ignore_errors = true)
        """
        let result = try connection.query(sql)
        guard result.rowCount > 0,
              let raw = result.column(at: 0).cast(to: String.self)[0],
              let delimiter = raw.first else {
            return nil
        }
        return delimiter
    }

    func jsonObjectStrings(url: URL, limit: Int) throws -> [String] {
        let relation = "read_json_objects(\(SQLLiteral.path(url).sql), format = 'newline_delimited', ignore_errors = true)"
        let result = try connection.query("SELECT json FROM \(relation) LIMIT \(max(1, limit))")
        let values = result.column(at: 0).cast(to: String.self)
        var objects: [String] = []
        objects.reserveCapacity(Int(result.rowCount))
        for row in 0..<result.rowCount {
            if let value = values[row] {
                objects.append(value)
            }
        }
        return objects
    }

    func tables() throws -> [DatabaseTable] {
        let sql = """
        SELECT schema_name, table_name AS object_name, 'table' AS object_type
        FROM duckdb_tables()
        WHERE schema_name NOT IN ('information_schema', 'pg_catalog')
        UNION ALL
        SELECT schema_name, view_name AS object_name, 'view' AS object_type
        FROM duckdb_views()
        WHERE internal = false
          AND schema_name NOT IN ('information_schema', 'pg_catalog')
        ORDER BY object_type, object_name
        """
        let result = try connection.query(sql)
        let schemas = result.column(at: 0).cast(to: String.self)
        let names = result.column(at: 1).cast(to: String.self)
        let types = result.column(at: 2).cast(to: String.self)

        var tables: [DatabaseTable] = []
        for row in 0..<result.rowCount {
            guard let name = names[row], let type = types[row] else { continue }
            tables.append(
                DatabaseTable(
                    schemaName: schemas[row],
                    name: name,
                    kind: type == "view" ? .view : .table
                )
            )
        }
        return tables
    }

    func preview(
        relationSQL: String,
        tableName: String?,
        title: String,
        kind: DataSourceKind,
        fileSizeBytes: Int64?,
        countRows: Bool = true,
        rowCountNote: String? = nil
    ) throws -> QuickLookPreview {
        let schema = try describe(relationSQL: relationSQL)
        let total = countRows ? try count(relationSQL: relationSQL) : nil
        let rows = try previewRows(
            relationSQL: relationSQL,
            columns: schema.columns,
            limit: QuickLookPreview.previewRowLimit
        )

        let html = QuickLookHTMLRenderer.render(
            title: title,
            formatName: kind.displayName,
            fileSizeBytes: fileSizeBytes,
            totalRowCount: total,
            tableName: tableName,
            columns: schema.columns,
            rows: rows,
            memoryLimitSetting: memoryLimitSetting,
            threadSetting: threadSetting,
            rowCountNote: rowCountNote
        )

        return QuickLookPreview(
            html: html,
            formatName: kind.displayName,
            fileSizeBytes: fileSizeBytes,
            totalRowCount: total,
            previewRowCount: rows.count,
            columns: schema.columns,
            rows: rows.map(\.cells),
            memoryLimitSetting: memoryLimitSetting,
            threadSetting: threadSetting,
            rowCountNote: rowCountNote
        )
    }

    private func describe(relationSQL: String) throws -> TableSchema {
        let sql = "DESCRIBE SELECT * FROM \(relationSQL)"
        let result = try connection.query(sql)
        let nameIndex = result.index(forColumnName: "column_name") ?? 0
        let typeIndex = result.index(forColumnName: "column_type") ?? 1
        let nullableIndex = result.index(forColumnName: "null") ?? 2
        let names = result.column(at: nameIndex).cast(to: String.self)
        let types = result.column(at: typeIndex).cast(to: String.self)
        let nullable = result.column(at: nullableIndex).cast(to: String.self)

        var columns: [ColumnSchema] = []
        for row in 0..<result.rowCount {
            guard let name = names[row], let typeName = types[row] else { continue }
            columns.append(
                ColumnSchema(
                    name: name,
                    typeName: typeName,
                    nullable: (nullable[row] ?? "YES").uppercased() != "NO"
                )
            )
        }
        guard !columns.isEmpty else {
            throw EngineError(category: .schema, message: "The source has no columns.", sql: sql)
        }
        return TableSchema(columns: columns, sourceKind: .duckdb)
    }

    private func count(relationSQL: String) throws -> UInt64 {
        let result = try connection.query("SELECT COUNT(*) FROM \(relationSQL)")
        guard result.rowCount > 0 else { return 0 }
        return UInt64(max(0, result.column(at: 0).cast(to: Int64.self)[0] ?? 0))
    }

    private func previewRows(
        relationSQL: String,
        columns: [ColumnSchema],
        limit: Int
    ) throws -> [GridRow] {
        let selectList = columns
            .map { QueryProjection.display.sql(for: $0) }
            .joined(separator: ", ")
        let sql = "SELECT \(selectList) FROM \(relationSQL) LIMIT \(limit)"
        let result = try connection.query(sql)
        guard Int(result.columnCount) == columns.count else {
            throw EngineError(
                category: .query,
                message: "Unexpected Quick Look result shape.",
                sql: sql
            )
        }

        let stringColumns = (0..<result.columnCount).map {
            result.column(at: $0).cast(to: String.self)
        }
        var rows: [GridRow] = []
        rows.reserveCapacity(Int(result.rowCount))
        for row in 0..<result.rowCount {
            var cells: [CellValue] = []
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
}

// MARK: - HTML

public enum QuickLookHTMLRenderer {
    public static func render(
        title: String,
        formatName: String,
        fileSizeBytes: Int64?,
        totalRowCount: UInt64?,
        tableName: String?,
        columns: [ColumnSchema],
        rows: [GridRow],
        memoryLimitSetting: String?,
        threadSetting: String?,
        rowCountNote: String? = nil
    ) -> String {
        let size = fileSizeBytes.map {
            ByteCountFormatter.string(fromByteCount: $0, countStyle: .file)
        } ?? "—"
        let total = totalRowCount.map { $0.formatted() } ?? "—"

        let schemaRows = columns.map { column in
            """
            <tr><td class="name">\(escape(column.name))</td>\
            <td class="type">\(escape(column.typeName))</td>\
            <td class="muted">\(column.nullable ? "yes" : "no")</td></tr>
            """
        }.joined(separator: "\n")

        let previewColumns = Array(columns.prefix(QuickLookPreview.previewColumnLimit))
        let header = previewColumns.map { "<th>\(escape($0.name))</th>" }.joined()
        let tableRows = rows.map { row in
            let cells = previewColumns.indices.map { index -> String in
                let cell = index < row.cells.count ? row.cells[index] : .null
                return "<td>\(cellHTML(cell))</td>"
            }.joined()
            return "<tr>\(cells)</tr>"
        }.joined(separator: "\n")

        let tableLabel = tableName.map { " · \(escape($0))" } ?? ""
        let previewNote = totalRowCount == nil
            ? "\(rows.count) rows shown · hard LIMIT \(QuickLookPreview.previewRowLimit)"
            : "\(rows.count) of \(total) rows shown · hard LIMIT \(QuickLookPreview.previewRowLimit)"
        let caps = [
            memoryLimitSetting.map { "memory \(escape($0))" },
            threadSetting.map { "threads \(escape($0))" },
        ].compactMap { $0 }.joined(separator: " · ")
        let totalPill = rowCountNote.map { escape($0) }
            ?? (totalRowCount == nil ? "Row count unavailable" : "\(escape(total)) total rows")
        let columnPill = columns.count > QuickLookPreview.previewColumnLimit
            ? "Preview: first \(QuickLookPreview.previewColumnLimit) of \(columns.count) columns"
            : ""

        return """
        <!doctype html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style>
        :root {
          color-scheme: light dark;
          --bg: #f7f7f8;
          --panel: #ffffff;
          --text: #1d1d1f;
          --muted: #5f6368;
          --line: rgba(0,0,0,.10);
          --accent: #0a66c2;
          --null-bg: rgba(95,99,104,.12);
          --nested-bg: rgba(10,102,194,.10);
        }
        @media (prefers-color-scheme: dark) {
          :root {
            --bg: #141416;
            --panel: #1c1c1f;
            --text: #f2f2f7;
            --muted: #a1a1a8;
            --line: rgba(255,255,255,.12);
            --accent: #78b7ff;
            --null-bg: rgba(161,161,168,.20);
            --nested-bg: rgba(120,183,255,.15);
          }
        }
        * { box-sizing: border-box; }
        body {
          margin: 0; padding: 22px; background: var(--bg); color: var(--text);
          font: 13px/1.45 -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif;
        }
        h1 { font-size: 20px; margin: 0 0 4px; letter-spacing: -.02em; }
        .sub { color: var(--muted); font-size: 12px; margin: 0 0 16px; }
        .panel { background: var(--panel); border: 1px solid var(--line); border-radius: 10px; overflow: hidden; margin-bottom: 16px; }
        .panel h2 { font-size: 11px; text-transform: uppercase; letter-spacing: .08em; color: var(--muted); margin: 0; padding: 9px 12px; border-bottom: 1px solid var(--line); }
        .meta { display: flex; flex-wrap: wrap; gap: 8px; margin-bottom: 14px; }
        .pill { border: 1px solid var(--line); border-radius: 999px; padding: 3px 9px; color: var(--muted); font-size: 11px; }
        table { width: 100%; border-collapse: collapse; font-size: 11.5px; }
        th { text-align: left; color: var(--muted); font-weight: 600; padding: 7px 9px; border-bottom: 1px solid var(--line); white-space: nowrap; background: var(--panel); position: sticky; top: 0; }
        td { padding: 6px 9px; border-bottom: 1px solid var(--line); vertical-align: top; max-width: 300px; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; font-variant-numeric: tabular-nums; }
        tr:last-child td { border-bottom: 0; }
        td.name { font-family: ui-monospace, SFMono-Regular, Menlo, monospace; }
        td.type { color: var(--muted); font-family: ui-monospace, SFMono-Regular, Menlo, monospace; font-size: 10.5px; }
        td.muted { color: var(--muted); }
        .null { display: inline-block; padding: 1px 6px; border-radius: 5px; background: var(--null-bg); color: var(--muted); font-style: italic; font-family: ui-monospace, SFMono-Regular, Menlo, monospace; font-size: 10px; }
        .empty { color: var(--muted); font-family: ui-monospace, SFMono-Regular, Menlo, monospace; }
        .nested { display: inline-block; padding: 1px 6px; border-radius: 5px; background: var(--nested-bg); color: var(--accent); font-family: ui-monospace, SFMono-Regular, Menlo, monospace; font-size: 10px; }
        .table-wrap { overflow: auto; max-height: 520px; }
        .foot { color: var(--muted); font-size: 10.5px; margin-top: 8px; }
        .schema { max-height: 220px; overflow: auto; }
        </style>
        </head>
        <body>
        <h1>\(escape(title))</h1>
        <p class="sub">ParqLens Quick Look\(tableLabel)</p>
        <div class="meta">
          <span class="pill">\(escape(formatName))</span>
          <span class="pill">\(escape(size))</span>
          <span class="pill">\(totalPill)</span>
          <span class="pill">\(escape(previewNote))</span>
          \(columnPill.isEmpty ? "" : "<span class=\"pill\">\(columnPill)</span>")
          \(caps.isEmpty ? "" : "<span class=\"pill\">\(caps)</span>")
        </div>
        <section class="panel">
          <h2>Schema · \(columns.count) columns</h2>
          <div class="schema"><table>
            <thead><tr><th>Name</th><th>Type</th><th>Nullable</th></tr></thead>
            <tbody>\(schemaRows)</tbody>
          </table></div>
        </section>
        <section class="panel">
          <h2>Preview</h2>
          <div class="table-wrap"><table>
            <thead><tr>\(header)</tr></thead>
            <tbody>\(tableRows.isEmpty ? "<tr><td colspan=\"\(max(1, previewColumns.count))\" class=\"muted\">No rows</td></tr>" : tableRows)</tbody>
          </table></div>
        </section>
        <p class="foot">Read-only preview · generated locally by ParqLens</p>
        </body>
        </html>
        """
    }

    public static func fallback(
        title: String,
        formatName: String,
        fileSizeBytes: Int64?,
        reason: String
    ) -> String {
        let size = fileSizeBytes.map {
            ByteCountFormatter.string(fromByteCount: $0, countStyle: .file)
        } ?? "—"
        return """
        <!doctype html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <style>
        :root { color-scheme: light dark; --bg:#f7f7f8; --panel:#fff; --text:#1d1d1f; --muted:#6e6e73; --line:rgba(0,0,0,.10); }
        @media (prefers-color-scheme: dark) { :root { --bg:#141416; --panel:#1c1c1f; --text:#f2f2f7; --muted:#98989f; --line:rgba(255,255,255,.12); } }
        * { box-sizing: border-box; }
        body { margin:0; padding:22px; background:var(--bg); color:var(--text); font:13px/1.45 -apple-system, BlinkMacSystemFont, sans-serif; }
        h1 { font-size:20px; margin:0 0 4px; }
        p { color:var(--muted); margin:0 0 14px; }
        .panel { background:var(--panel); border:1px solid var(--line); border-radius:10px; padding:14px; }
        .meta { display:flex; gap:8px; margin-bottom:14px; }
        .pill { border:1px solid var(--line); border-radius:999px; padding:3px 9px; color:var(--muted); font-size:11px; }
        </style>
        </head>
        <body>
        <h1>\(escape(title))</h1>
        <div class="meta"><span class="pill">\(escape(formatName))</span><span class="pill">\(escape(size))</span></div>
        <div class="panel"><p>\(escape(reason))</p><p>Open with ParqLens for the full interactive view.</p></div>
        </body>
        </html>
        """
    }

    private static func cellHTML(_ cell: CellValue) -> String {
        switch cell {
        case .null:
            return "<span class=\"null\">NULL</span>"
        case .text(let value):
            if value.isEmpty {
                return "<span class=\"empty\">\"\"</span>"
            }
            return escape(value)
        case .nested(_, let preview, _):
            return "<span class=\"nested\">\(escape(preview))</span>"
        }
    }

    private static func escape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }
}
