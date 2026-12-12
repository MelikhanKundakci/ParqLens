import Foundation

public enum ColumnKind: String, Sendable, Equatable, Codable, CaseIterable {
    case boolean
    case integer
    case floatingPoint
    case decimal
    case text
    case date
    case time
    case timestamp
    case interval
    case uuid
    case binary
    case json
    case structType
    case list
    case map
    case unionType
    case other

    public var isNumeric: Bool {
        switch self {
        case .integer, .floatingPoint, .decimal:
            return true
        case .boolean, .text, .date, .time, .timestamp, .interval, .uuid, .binary, .json,
             .structType, .list, .map, .unionType, .other:
            return false
        }
    }

    public var isNested: Bool {
        switch self {
        case .json, .structType, .list, .map, .unionType:
            return true
        default:
            return false
        }
    }

    public var nestedKind: NestedKind? {
        switch self {
        case .structType: return .structValue
        case .list: return .list
        case .map: return .map
        case .json: return .json
        default: return nil
        }
    }

    public static func from(duckDBTypeName typeName: String) -> ColumnKind {
        let upper = typeName.uppercased().trimmingCharacters(in: .whitespacesAndNewlines)

        if upper == "JSON" || upper.hasPrefix("JSON(") { return .json }
        if upper.contains("STRUCT(") { return .structType }
        if upper.contains("MAP(") { return .map }
        if upper.contains("UNION(") { return .unionType }
        if upper.hasPrefix("LIST(") || upper.hasSuffix("]") { return .list }
        if upper.contains("DECIMAL(") || upper.contains("NUMERIC(") { return .decimal }
        if upper.contains("TIMESTAMP") { return .timestamp }
        if upper.contains("INTERVAL") { return .interval }
        if upper.contains("TIME") { return .time }
        if upper.contains("DATE") { return .date }
        if upper.contains("UUID") { return .uuid }
        if upper.contains("BLOB") || upper.contains("BINARY") || upper == "BIT" { return .binary }
        if upper.contains("BOOL") { return .boolean }
        if upper.contains("DOUBLE") || upper.contains("FLOAT") || upper.contains("REAL") {
            return .floatingPoint
        }
        if upper.contains("INT") { return .integer }
        if upper.contains("CHAR") || upper.contains("TEXT") || upper.contains("STRING")
            || upper.contains("ENUM(") {
            return .text
        }
        return .other
    }
}

public struct ColumnSchema: Sendable, Equatable, Identifiable, Codable {
    public let name: String
    public let typeName: String
    public let nullable: Bool
    public let kind: ColumnKind

    public var id: String { name }
    public var isNested: Bool { kind.isNested }
    public var isJSON: Bool { kind == .json }
    public var isNumeric: Bool { kind.isNumeric }

    public init(name: String, typeName: String, nullable: Bool) {
        self.name = name
        self.typeName = typeName
        self.nullable = nullable
        self.kind = ColumnKind.from(duckDBTypeName: typeName)
    }

    public init(name: String, typeName: String, nullable: Bool, kind: ColumnKind) {
        self.name = name
        self.typeName = typeName
        self.nullable = nullable
        self.kind = kind
    }
}

public struct TableSchema: Sendable, Equatable {
    public let columns: [ColumnSchema]
    public let sourceKind: DataSourceKind
    public let tableName: String?

    public init(columns: [ColumnSchema], sourceKind: DataSourceKind, tableName: String? = nil) {
        self.columns = columns
        self.sourceKind = sourceKind
        self.tableName = tableName
    }

    public func column(named name: String) -> ColumnSchema? {
        columns.first { $0.name == name }
    }

    public func index(ofColumn name: String) -> Int? {
        columns.firstIndex { $0.name == name }
    }

    public var signature: String {
        let columnSignature = columns
            .map { "\($0.name):\($0.typeName):\($0.nullable)" }
            .joined(separator: "|")
        return "\(sourceKind.rawValue)|\(tableName ?? "")|\(columnSignature)"
    }
}
