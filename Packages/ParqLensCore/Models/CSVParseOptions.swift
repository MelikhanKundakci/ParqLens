import Foundation

public enum TextEncoding: String, Sendable, CaseIterable, Identifiable, Codable, Hashable {
    case utf8 = "UTF-8"
    case latin1 = "LATIN-1"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .utf8: return "UTF-8"
        case .latin1: return "Latin-1"
        }
    }
}

public struct CSVParseOptions: Sendable, Equatable {
    public var delimiter: Character?
    public var hasHeader: Bool
    public var ignoreErrors: Bool
    public var skipRows: Int
    public var encoding: TextEncoding

    public init(
        delimiter: Character? = nil,
        hasHeader: Bool = true,
        ignoreErrors: Bool = false,
        skipRows: Int = 0,
        encoding: TextEncoding = .utf8
    ) {
        self.delimiter = delimiter
        self.hasHeader = hasHeader
        self.ignoreErrors = ignoreErrors
        self.skipRows = skipRows
        self.encoding = encoding
    }

    public var delimiterDescription: String {
        guard let delimiter else { return "Auto" }
        switch delimiter {
        case ",": return "Comma"
        case ";": return "Semicolon"
        case "\t": return "Tab"
        case "|": return "Pipe"
        default: return String(delimiter)
        }
    }
}
