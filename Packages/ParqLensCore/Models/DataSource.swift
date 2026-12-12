import Foundation

public enum DataSourceKind: String, Sendable, CaseIterable, Codable {
    case csv
    case tsv
    case jsonl
    case parquet
    case sqlite
    case duckdb

    public static func detect(from url: URL) -> DataSourceKind? {
        switch url.pathExtension.lowercased() {
        case "csv": return .csv
        case "tsv": return .tsv
        case "jsonl", "ndjson": return .jsonl
        case "parquet": return .parquet
        case "sqlite", "sqlite3", "db": return .sqlite
        case "duckdb": return .duckdb
        default: return nil
        }
    }

    public var displayName: String {
        switch self {
        case .csv: return "CSV"
        case .tsv: return "TSV"
        case .jsonl: return "JSONL"
        case .parquet: return "Parquet"
        case .sqlite: return "SQLite"
        case .duckdb: return "DuckDB"
        }
    }

    public var isCSVLike: Bool {
        self == .csv || self == .tsv
    }

    public var supportsParseOptions: Bool {
        isCSVLike || self == .jsonl
    }
}

public struct DataSource: Sendable, Equatable, Identifiable {
    public let url: URL
    public let kind: DataSourceKind
    public let fileSizeBytes: Int64?
    public let tableName: String?
    public let schemaName: String?

    public var id: String {
        var identifier = url.path
        if let tableName {
            identifier += "#" + tableName
        }
        return identifier
    }

    public var displayName: String { url.lastPathComponent }

    public init(
        url: URL,
        kind: DataSourceKind,
        tableName: String? = nil,
        schemaName: String? = nil
    ) {
        self.url = url
        self.kind = kind
        self.tableName = tableName
        self.schemaName = schemaName
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        self.fileSizeBytes = (attributes?[.size] as? NSNumber)?.int64Value
    }

    public init(url: URL) throws {
        guard let kind = DataSourceKind.detect(from: url) else {
            throw DataSourceError.unsupportedFileType(url.pathExtension)
        }
        self.init(url: url, kind: kind)
    }

    public func selecting(table: DatabaseTable?) -> DataSource {
        DataSource(
            url: url,
            kind: kind,
            tableName: table?.name,
            schemaName: table?.schemaName
        )
    }
}

public enum DataSourceError: Error, Sendable, Equatable, LocalizedError {
    case unsupportedFileType(String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedFileType(let fileExtension):
            let suffix = fileExtension.isEmpty ? "(no extension)" : ".\(fileExtension)"
            return "Unsupported file type \(suffix). Open CSV, TSV, JSONL, Parquet, SQLite, or DuckDB files."
        }
    }
}
