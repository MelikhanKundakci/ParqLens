import Foundation

public struct ScratchpadInstallProgress: Sendable, Equatable {
    public let message: String
    public let rows: UInt64?

    public init(message: String, rows: UInt64? = nil) {
        self.message = message
        self.rows = rows
    }
}

public struct ScratchpadViewCandidate: Sendable, Equatable {
    public let displayName: String
    public let source: DataSource
    public let parseOptions: CSVParseOptions

    public init(displayName: String, source: DataSource, parseOptions: CSVParseOptions) {
        self.displayName = displayName
        self.source = source
        self.parseOptions = parseOptions
    }
}

public struct ScratchpadViewRegistration: Sendable, Equatable, Identifiable {
    public let alias: String
    public let displayName: String
    public let source: DataSource
    public let parseOptions: CSVParseOptions

    public var id: String { alias }

    public init(
        alias: String,
        displayName: String,
        source: DataSource,
        parseOptions: CSVParseOptions
    ) {
        self.alias = alias
        self.displayName = displayName
        self.source = source
        self.parseOptions = parseOptions
    }
}

public enum ScratchpadViewNaming {
    public static func makeRegistrations(
        candidates: [ScratchpadViewCandidate]
    ) -> [ScratchpadViewRegistration] {
        var usedAliases: Set<String> = []
        var registrations: [ScratchpadViewRegistration] = []

        for candidate in candidates {
            let base = sanitizedAlias(from: candidate.displayName)
            var alias = base
            var suffix = 2
            while usedAliases.contains(alias) {
                alias = "\(base)_\(suffix)"
                suffix += 1
            }
            usedAliases.insert(alias)

            registrations.append(
                ScratchpadViewRegistration(
                    alias: alias,
                    displayName: candidate.displayName,
                    source: candidate.source,
                    parseOptions: candidate.parseOptions
                )
            )
        }
        return registrations
    }

    public static func sanitizedAlias(from displayName: String) -> String {
        let baseName = (displayName as NSString).deletingPathExtension
        let folded = baseName
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US"))
            .lowercased()

        var scalars: [Character] = []
        var lastWasUnderscore = false
        for character in folded {
            if character.isASCII, character.isLetter || character.isNumber {
                scalars.append(character)
                lastWasUnderscore = false
            } else if !lastWasUnderscore {
                scalars.append("_")
                lastWasUnderscore = true
            }
        }

        var alias = String(scalars).trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        if alias.isEmpty {
            alias = "view"
        }
        if let first = alias.first, first.isNumber {
            alias = "v_" + alias
        }
        if reservedWords.contains(alias.uppercased()) {
            alias = "v_" + alias
        }
        return alias
    }

    private static let reservedWords: Set<String> = [
        "ALL", "ALTER", "AND", "ANY", "AS", "ASC", "ATTACH", "BETWEEN", "BY", "CASE",
        "CAST", "CHECK", "COLUMN", "COPY", "CREATE", "DEFAULT", "DELETE", "DESC",
        "DESCRIBE", "DISTINCT", "DROP", "ELSE", "END", "EXPLAIN", "FALSE", "FROM",
        "FULL", "GROUP", "HAVING", "IN", "INDEX", "INNER", "INSERT", "INTERSECT",
        "INTO", "IS", "JOIN", "LEFT", "LIKE", "LIMIT", "NATURAL", "NOT", "NULL",
        "OFFSET", "ON", "OR", "ORDER", "OUTER", "PRAGMA", "RIGHT", "SELECT", "SET",
        "SHOW", "SUMMARIZE", "TABLE", "THEN", "TRUE", "UNION", "UNIQUE", "UPDATE",
        "USER", "USING", "VALUES", "VIEW", "WHEN", "WHERE", "WITH",
    ]
}
