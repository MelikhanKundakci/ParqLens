import Foundation

public enum NestedKind: String, Sendable, Equatable, Codable {
    case structValue = "STRUCT"
    case list = "LIST"
    case map = "MAP"
    case json = "JSON"
}

public enum CellValue: Sendable, Equatable {
    case null
    case text(String)
    case nested(kind: NestedKind, preview: String, json: String)

    public var isNull: Bool {
        if case .null = self { return true }
        return false
    }

    public var displayText: String {
        switch self {
        case .null: return "NULL"
        case .text(let value): return value
        case .nested(_, let preview, _): return preview
        }
    }

    public var detailText: String {
        switch self {
        case .null: return "NULL"
        case .text(let value): return value
        case .nested(_, _, let json): return json
        }
    }

    public var jsonText: String? {
        if case .nested(_, _, let json) = self { return json }
        return nil
    }

    public var nestedKind: NestedKind? {
        if case .nested(let kind, _, _) = self { return kind }
        return nil
    }
}

public struct GridRow: Sendable, Equatable {
    public let cells: [CellValue]

    public init(cells: [CellValue]) {
        self.cells = cells
    }

    public subscript(index: Int) -> CellValue? {
        guard index >= 0, index < cells.count else { return nil }
        return cells[index]
    }
}

public struct RowPage: Sendable, Equatable {
    public let generation: UInt64
    public let offset: Int
    public let rows: [GridRow]
    public let durationMilliseconds: Double
    public let queryMilliseconds: Double
    public let extractionMilliseconds: Double

    public init(
        generation: UInt64,
        offset: Int,
        rows: [GridRow],
        durationMilliseconds: Double,
        queryMilliseconds: Double? = nil,
        extractionMilliseconds: Double? = nil
    ) {
        self.generation = generation
        self.offset = offset
        self.rows = rows
        self.durationMilliseconds = durationMilliseconds
        self.queryMilliseconds = queryMilliseconds ?? durationMilliseconds
        self.extractionMilliseconds = extractionMilliseconds ?? 0
    }
}

public enum CellValueFactory {
    private static let maxJSONHeuristicBytes = 512 * 1024

    public static func nestedColumn(_ raw: String, kind: NestedKind) -> CellValue {
        nested(fromJSON: raw, kind: kind)
    }

    public static func textOrJSON(_ raw: String) -> CellValue {
        guard raw.utf8.count <= maxJSONHeuristicBytes,
              let first = raw.first(where: { !$0.isWhitespace }),
              first == "{" || first == "[" else {
            return .text(raw)
        }

        if case .nested = nested(fromJSON: raw, kind: .json) {
            return nested(fromJSON: raw, kind: .json)
        }
        return .text(raw)
    }

    private static func nested(fromJSON raw: String, kind: NestedKind) -> CellValue {
        guard raw.utf8.count <= maxJSONHeuristicBytes,
              let data = raw.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            return .text(raw)
        }

        if let dictionary = object as? [String: Any] {
            return .nested(kind: kind, preview: "{ \(dictionary.count) keys }", json: raw)
        }
        if let array = object as? [Any] {
            return .nested(kind: kind, preview: "[ \(array.count) items ]", json: raw)
        }
        return .text(raw)
    }
}

public enum JSONPrettyPrinter {
    public static func prettyPrinted(_ raw: String) -> String {
        guard let data = raw.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
              let prettyData = try? JSONSerialization.data(
                withJSONObject: object,
                options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed]
              ) else {
            return raw
        }
        return String(decoding: prettyData, as: UTF8.self)
    }
}
