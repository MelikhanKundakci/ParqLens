import Foundation

public enum SQLStatementMode: Sendable, Equatable {
    case scratchpad
    case queryOnly
}

public enum SQLGuardError: Error, Sendable, Equatable, LocalizedError {
    case emptyStatement
    case disallowedStatement(String)
    case disallowedKeyword(String)
    case multipleStatements

    public var errorDescription: String? {
        switch self {
        case .emptyStatement:
            return "Enter a SQL statement."
        case .disallowedStatement(let keyword):
            return "Only read-only statements are allowed here; found \(keyword)."
        case .disallowedKeyword(let keyword):
            return "Mutating SQL is not allowed in ParqLens (\(keyword))."
        case .multipleStatements:
            return "Run one SQL statement at a time."
        }
    }
}

public enum SQLReadOnlyGuard {
    public static func validate(
        _ sql: String,
        mode: SQLStatementMode = .scratchpad
    ) throws -> String {
        let tokens = tokenize(sql)
        guard let first = tokens.first else {
            throw SQLGuardError.emptyStatement
        }

        let allowedFirst: Set<String>
        switch mode {
        case .scratchpad:
            allowedFirst = ["SELECT", "WITH", "SUMMARIZE", "DESCRIBE", "EXPLAIN", "SHOW"]
        case .queryOnly:
            allowedFirst = ["SELECT", "WITH"]
        }

        guard allowedFirst.contains(first) else {
            throw SQLGuardError.disallowedStatement(first)
        }
        if tokens.contains("__MULTIPLE_STATEMENTS__") {
            throw SQLGuardError.multipleStatements
        }

        for token in tokens.dropFirst() {
            if forbiddenKeywords.contains(token) {
                throw SQLGuardError.disallowedKeyword(token)
            }
        }

        return sql.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func firstKeyword(_ sql: String) -> String? {
        tokenize(sql).first
    }

    // MARK: - Lexer

    private static func tokenize(_ sql: String) -> [String] {
        var tokens: [String] = []
        var index = sql.startIndex
        var sawTerminator = false

        while index < sql.endIndex {
            let character = sql[index]

            if character.isWhitespace {
                index = sql.index(after: index)
                continue
            }

            if character == "-", sql.index(after: index) < sql.endIndex,
               sql[sql.index(after: index)] == "-" {
                index = sql.index(index, offsetBy: 2)
                while index < sql.endIndex, sql[index] != "\n" {
                    index = sql.index(after: index)
                }
                continue
            }

            if character == "/", sql.index(after: index) < sql.endIndex,
               sql[sql.index(after: index)] == "*" {
                index = sql.index(index, offsetBy: 2)
                while index < sql.endIndex {
                    if sql[index] == "*", sql.index(after: index) < sql.endIndex,
                       sql[sql.index(after: index)] == "/" {
                        index = sql.index(index, offsetBy: 2)
                        break
                    }
                    index = sql.index(after: index)
                }
                continue
            }

            if character == "'" {
                index = sql.index(after: index)
                while index < sql.endIndex {
                    if sql[index] == "'" {
                        let next = sql.index(after: index)
                        if next < sql.endIndex, sql[next] == "'" {
                            index = sql.index(after: next)
                            continue
                        }
                        index = next
                        break
                    }
                    index = sql.index(after: index)
                }
                continue
            }

            if character == "\"" {
                index = sql.index(after: index)
                while index < sql.endIndex {
                    if sql[index] == "\"" {
                        let next = sql.index(after: index)
                        if next < sql.endIndex, sql[next] == "\"" {
                            index = sql.index(after: next)
                            continue
                        }
                        index = next
                        break
                    }
                    index = sql.index(after: index)
                }
                continue
            }

            if character == ";" {
                if sawTerminator || !tokens.isEmpty {
                    let remainder = sql[sql.index(after: index)...]
                    if !remainder.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        // A trailing semicolon is handled below; anything after it
                        // is a second statement.
                        let remainderTokens = tokenize(String(remainder))
                        if !remainderTokens.isEmpty {
                            tokens.append("__MULTIPLE_STATEMENTS__")
                        }
                    }
                }
                sawTerminator = true
                index = sql.index(after: index)
                continue
            }

            if character.isLetter || character == "_" {
                var token = String(character)
                index = sql.index(after: index)
                while index < sql.endIndex,
                      sql[index].isLetter || sql[index].isNumber || sql[index] == "_" {
                    token.append(sql[index])
                    index = sql.index(after: index)
                }
                tokens.append(token.uppercased())
                continue
            }

            index = sql.index(after: index)
        }

        if tokens.contains("__MULTIPLE_STATEMENTS__") {
            tokens.removeAll { $0 == "__MULTIPLE_STATEMENTS__" }
            tokens.append("__MULTIPLE_STATEMENTS__")
        }
        return tokens
    }

    private static let forbiddenKeywords: Set<String> = [
        "INSERT", "UPDATE", "DELETE", "MERGE", "UPSERT", "REPLACE",
        "CREATE", "DROP", "ALTER", "TRUNCATE",
        "COPY", "ATTACH", "DETACH", "INSTALL", "LOAD",
        "PRAGMA", "SET", "RESET", "CALL", "EXPORT", "IMPORT",
        "BEGIN", "COMMIT", "ROLLBACK", "VACUUM", "CHECKPOINT",
        "__MULTIPLE_STATEMENTS__",
    ]
}
