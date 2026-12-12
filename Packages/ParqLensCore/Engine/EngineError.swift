import Foundation

public struct EngineError: Error, Sendable, Equatable, LocalizedError {
    public enum Category: String, Sendable, Equatable {
        case connection
        case schema
        case query
        case unsupported
        case cancelled
    }

    public let category: Category
    public let message: String
    public let sql: String?
    public let looksLikeCSVParseFailure: Bool

    public init(
        category: Category,
        message: String,
        sql: String? = nil,
        looksLikeCSVParseFailure: Bool = false
    ) {
        self.category = category
        self.message = message
        self.sql = sql
        self.looksLikeCSVParseFailure = looksLikeCSVParseFailure
    }

    public var errorDescription: String? { message }

    public var recoverySuggestion: String? {
        switch category {
        case .connection:
            return "Reopen the file or restart ParqLens."
        case .schema:
            return "Open Parse Options and check the file format, delimiter, and header settings."
        case .query:
            return "Adjust the filter or Parse Options, then try again."
        case .unsupported:
            return nil
        case .cancelled:
            return nil
        }
    }

    public static func unsupported(_ message: String) -> EngineError {
        EngineError(category: .unsupported, message: message)
    }

    public static func queryFailed(_ message: String, sql: String? = nil) -> EngineError {
        EngineError(category: .query, message: message, sql: sql)
    }
}
