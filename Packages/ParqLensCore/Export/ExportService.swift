import DuckDB
import Foundation

public enum ExportFormat: String, Sendable, CaseIterable, Identifiable {
    case csv
    case jsonl
    case parquetSnappy
    case parquetZstd

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .csv: return "CSV"
        case .jsonl: return "JSONL"
        case .parquetSnappy: return "Parquet (Snappy)"
        case .parquetZstd: return "Parquet (Zstd)"
        }
    }

    public var fileExtension: String {
        switch self {
        case .csv: return "csv"
        case .jsonl: return "jsonl"
        case .parquetSnappy, .parquetZstd: return "parquet"
        }
    }

    var copyOptions: String {
        switch self {
        case .csv: return "FORMAT CSV, HEADER true"
        case .jsonl: return "FORMAT JSON, ARRAY false"
        case .parquetSnappy: return "FORMAT PARQUET, COMPRESSION SNAPPY"
        case .parquetZstd: return "FORMAT PARQUET, COMPRESSION ZSTD"
        }
    }
}

public struct ExportResult: Sendable, Equatable {
    public let destination: URL
    public let format: ExportFormat
    public let rowCount: Int64?
    public let byteCount: Int64
    public let durationMilliseconds: Double

    public init(
        destination: URL,
        format: ExportFormat,
        rowCount: Int64?,
        byteCount: Int64,
        durationMilliseconds: Double
    ) {
        self.destination = destination
        self.format = format
        self.rowCount = rowCount
        self.byteCount = byteCount
        self.durationMilliseconds = durationMilliseconds
    }
}

public actor ExportService {
    private let database: Database
    private let connection: Connection
    private let installer: DuckDBViewInstaller

    public init() throws {
        do {
            let database = try Database(store: .inMemory)
            let connection = try database.connect()
            self.database = database
            self.connection = connection
            self.installer = DuckDBViewInstaller(connection: connection)
        } catch {
            throw EngineError(
                category: .connection,
                message: "Could not initialize export engine: \(String(describing: error))"
            )
        }
    }

    public func export(
        querySQL: String,
        views: [ScratchpadViewRegistration],
        destination: URL,
        format: ExportFormat
    ) throws -> ExportResult {
        #if DEBUG
        precondition(!Thread.isMainThread, "Exports must run off the main thread.")
        #endif

        let validated = try SQLReadOnlyGuard.validate(querySQL, mode: .queryOnly)
        let executable = normalizedSQL(validated)
        try synchronizeViews(views)

        let fileManager = FileManager.default
        try fileManager.createDirectory(
            at: destination.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        if fileManager.fileExists(atPath: destination.path) {
            try fileManager.removeItem(at: destination)
        }

        let copySQL = """
        COPY (
        \(executable)
        ) TO \(SQLLiteral.path(destination).sql) (\(format.copyOptions))
        """

        let start = DispatchTime.now().uptimeNanoseconds
        do {
            let result = try connection.query(copySQL)
            let rowCount = result.columnCount > 0
                ? result.column(at: 0).cast(to: Int64.self)[0]
                : nil
            let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
            let bytes = (try? fileManager.attributesOfItem(atPath: destination.path)[.size] as? NSNumber)?
                .int64Value ?? 0

            return ExportResult(
                destination: destination,
                format: format,
                rowCount: rowCount,
                byteCount: bytes,
                durationMilliseconds: elapsed
            )
        } catch {
            try? fileManager.removeItem(at: destination)
            throw makeEngineError(error, sql: copySQL)
        }
    }

    private func synchronizeViews(_ views: [ScratchpadViewRegistration]) throws {
        try installer.synchronize(views: views)
    }

    private func normalizedSQL(_ sql: String) -> String {
        var executable = sql.trimmingCharacters(in: .whitespacesAndNewlines)
        while executable.hasSuffix(";") {
            executable.removeLast()
            executable = executable.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return executable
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
}
