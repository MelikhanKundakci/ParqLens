import DuckDB
import Foundation

@main
struct FixtureGenerator {
    static func main() {
        do {
            try run()
        } catch {
            FileHandle.standardError.write(Data("Fixture generation failed: \(error)\n".utf8))
            exit(1)
        }
    }

    private static func run() throws {
        let outputDirectory = resolveOutputDirectory()
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        print("Generating fixtures in \(outputDirectory.path)")

        let database = try Database(store: .inMemory)
        let connection = try database.connect()

        try generateCleanCSV(connection: connection, outputDirectory: outputDirectory)
        try generateNestedParquet(connection: connection, outputDirectory: outputDirectory)
        try generateMessyGermanCSV(outputDirectory: outputDirectory)
        try generateEventsJSONL(outputDirectory: outputDirectory)
        try generateSQLiteDatabase(outputDirectory: outputDirectory)
        try generateDuckDBDatabase(outputDirectory: outputDirectory)
        try validate(connection: connection, outputDirectory: outputDirectory)

        print("Fixture generation complete.")
    }

    // MARK: - Paths

    private static func resolveOutputDirectory() -> URL {
        let argument = CommandLine.arguments.dropFirst().first ?? "Tests/Fixtures"
        return URL(fileURLWithPath: argument).standardizedFileURL
    }

    private static func prepare(_ url: URL) throws {
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    private static func size(of url: URL) -> String {
        let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
        if bytes >= 1_000_000 {
            return String(format: "%.1f MB", Double(bytes) / 1_000_000)
        }
        return String(format: "%.1f KB", Double(bytes) / 1_000)
    }

    // MARK: - clean.csv

    private static func generateCleanCSV(connection: Connection, outputDirectory: URL) throws {
        let url = outputDirectory.appendingPathComponent("clean.csv")
        try prepare(url)

        let sql = """
        COPY (
          SELECT
            CAST(i + 1 AS BIGINT) AS id,
            'Person ' || CAST(i % 5000 AS VARCHAR) AS name,
            'user' || CAST(i % 10000 AS VARCHAR) || '@example.com' AS email,
            CAST(18 + (i % 65) AS SMALLINT) AS age,
            ROUND(35000 + (i % 90000) * 0.87, 2) AS salary,
            DATE '2024-01-01' + CAST(i % 365 AS INTEGER) AS signup_date,
            (i % 3 = 0) AS active,
            ROUND((i % 1000) / 10.0, 2) AS score
          FROM range(10000) AS t(i)
        ) TO \(sqlLiteral(url.path)) (FORMAT CSV, HEADER)
        """
        try connection.execute(sql)

        let rows = try fetchInt64(connection, "SELECT count(*) FROM read_csv_auto(\(sqlLiteral(url.path)))")
        print("clean.csv: \(rows) rows, \(size(of: url))")
    }

    // MARK: - nested.parquet

    private static func generateNestedParquet(connection: Connection, outputDirectory: URL) throws {
        let url = outputDirectory.appendingPathComponent("nested.parquet")
        try prepare(url)

        let sql = """
        COPY (
          SELECT
            CAST(i + 1 AS BIGINT) AS id,
            CASE WHEN i % 19 = 0 THEN CAST(NULL AS VARCHAR)
                 ELSE 'item_' || CAST(i % 250 AS VARCHAR) END AS name,
            CASE WHEN i % 23 = 0 THEN CAST(NULL AS DECIMAL(12,2))
                 ELSE CAST(ROUND(5 + (i % 10000) / 100.0, 2) AS DECIMAL(12,2)) END AS price,
            TIMESTAMP '2025-01-01 00:00:00' + CAST(i % 525600 AS BIGINT) * INTERVAL 1 MINUTE AS created_at,
            CASE WHEN i % 37 = 0 THEN {
                   'city': CAST(NULL AS VARCHAR),
                   'zip': CAST(NULL AS INTEGER),
                   'geo': {
                     'lat': CAST(NULL AS DOUBLE),
                     'lon': CAST(NULL AS DOUBLE)
                   }
                 }
                 ELSE {
                   'city': CASE WHEN i % 11 = 0 THEN CAST(NULL AS VARCHAR) ELSE 'Berlin' END,
                   'zip': CAST(10115 + (i % 89) AS INTEGER),
                   'geo': {
                     'lat': 52.5 + CAST(i % 100 AS DOUBLE) / 1000.0,
                     'lon': 13.4 + CAST(i % 100 AS DOUBLE) / 1000.0
                   }
                 }
            END AS address,
            LIST_VALUE(
              'tag_' || CAST(i % 10 AS VARCHAR),
              'tag_' || CAST((i + 3) % 10 AS VARCHAR),
              CASE WHEN i % 7 = 0 THEN CAST(NULL AS VARCHAR)
                   ELSE 'tag_' || CAST(i % 5 AS VARCHAR) END
            ) AS tags,
            CASE WHEN i % 29 = 0 THEN CAST(NULL AS JSON)
                 ELSE CAST('{"key":"value_' || CAST(i % 100 AS VARCHAR) || '","n":' || CAST(i AS VARCHAR) || '}' AS JSON) END AS payload,
            CASE WHEN i % 31 = 0 THEN CAST(NULL AS BOOLEAN) ELSE TRUE END AS active
          FROM range(50000) AS t(i)
        ) TO \(sqlLiteral(url.path)) (FORMAT PARQUET, COMPRESSION ZSTD)
        """
        try connection.execute(sql)

        let rows = try fetchInt64(connection, "SELECT count(*) FROM read_parquet(\(sqlLiteral(url.path)))")
        print("nested.parquet: \(rows) rows, \(size(of: url))")
    }

    // MARK: - messy_german.csv

    private static func generateMessyGermanCSV(outputDirectory: URL) throws {
        let url = outputDirectory.appendingPathComponent("messy_german.csv")
        try prepare(url)

        let firstNames = ["Jürgen", "Björn", "Änne", "Renée", "Matthias", "Zoë", "Karl-Heinz", "İlknur"]
        let lastNames = ["Müller", "Schröder", "Weiß", "Özdemir", "Groß", "Kröger", "Çelik", "Lüdenscheidt"]
        let streets = ["Hauptstraße 12", "Königsallee 4b", "Mühlenweg 7", "Bahnhofplatz 1", "Äußere Ringstraße 99"]
        let cities = ["München", "Köln", "Düsseldorf", "Gießen", "Zürich"]

        var csv = "ID;Vorname;Nachname;Straße;Stadt;Größe;Gehalt;Notiz;Registriert\n"

        for index in 1...250 {
            if index == 199 {
                csv.append("199;Jörg;Krüger;Nur-vier-Felder;Berlin\n")
                continue
            }

            let firstName = firstNames[index % firstNames.count]
            let lastName = lastNames[index % lastNames.count]
            var street = streets[index % streets.count]
            var note: String
            var salary = String(format: "%d,%02d", 40_000 + (index * 313) % 60_000, (index * 17) % 100)
            let height = String(format: "1,%02d", 50 + index % 45)
            let registration = String(format: "2025-%02d-%02d", 1 + index % 12, 1 + index % 28)

            switch index {
            case 42:
                street = "Straße des 17. Juni; Hinterhaus"
                note = "Mehrzeilige Notiz;\nzweite Zeile mit \"Anführungszeichen\" und Emoji 😀"
            case 77:
                note = "Größe: 1,78 m – café crème, naïve façade"
                salary = "88.500,00"
            case 120:
                note = "Er sagte \"Hallo\" – Preis: 19,99 €"
            case 151:
                note = "Nordische Zeichen: Ægir, Øyvind, Åsa – Straße"
            default:
                note = "Notiz \(index) – äöüß ÄÖÜ"
            }

            let fields = [
                String(index),
                firstName,
                lastName,
                street,
                cities[index % cities.count],
                height,
                salary,
                note,
                registration,
            ]

            csv.append(fields.map { csvField($0) }.joined(separator: ";"))
            csv.append("\n")
        }

        try csv.write(to: url, atomically: true, encoding: .utf8)
        let writtenLines = csv.split(separator: "\n", omittingEmptySubsequences: true).count
        print("messy_german.csv: \(writtenLines - 1) data rows (1 intentionally malformed), \(size(of: url))")
    }

    private static func csvField(_ value: String) -> String {
        let needsQuotes = value.contains(";") || value.contains("\"") || value.contains("\n") || value.contains("\r")
        guard needsQuotes else { return value }
        return "\"\(value.replacingOccurrences(of: "\"", with: "\"\""))\""
    }

    // MARK: - events.jsonl

    private static func generateEventsJSONL(outputDirectory: URL) throws {
        let url = outputDirectory.appendingPathComponent("events.jsonl")
        try prepare(url)

        let names = ["Jürgen Müller", "Björn Weiß", "Zoë Çelik", "Matthias Groß", "Renée Özdemir"]
        let eventTypes = ["click", "view", "purchase"]
        let routes = ["/products", "/checkout", "/search", "/account", "/docs"]
        var buffer = String()
        buffer.reserveCapacity(2_000_000)

        for index in 0..<5000 {
            let timestamp = String(
                format: "2026-%02d-%02dT%02d:%02d:%02dZ",
                1 + (index / 28) % 12,
                1 + index % 28,
                index % 24,
                (index * 7) % 60,
                (index * 13) % 60
            )
            let user: [String: Any] = [
                "id": 1000 + index % 750,
                "name": names[index % names.count],
                "premium": index % 4 == 0,
            ]
            let payload: [String: Any] = [
                "path": "\(routes[index % routes.count])/\(index % 97)",
                "value": Double(index % 20_000) / 100.0,
                "metadata": [
                    "referrer": index % 5 == 0
                        ? NSNull() as Any
                        : "https://example.com/\(index % 31)" as Any,
                    "session_ms": index % 600_000,
                ],
            ]
            var object: [String: Any] = [
                "event_id": index + 1,
                "type": eventTypes[index % eventTypes.count],
                "timestamp": timestamp,
                "user": user,
                "tags": ["tag_\(index % 12)", "segment_\(index % 4)"],
                "payload": payload,
                "note": index % 9 == 0
                    ? NSNull() as Any
                    : "Ereignis \(index + 1) – äöüß" as Any,
            ]
            if index % 7 == 0 {
                object["discount"] = Double(index % 500) / 10.0
            }

            let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
            buffer.append(String(decoding: data, as: UTF8.self))
            buffer.append("\n")
        }

        try buffer.write(to: url, atomically: true, encoding: .utf8)
        print("events.jsonl: 5000 events, \(size(of: url))")
    }

    // MARK: - sample.sqlite

    private static func generateSQLiteDatabase(outputDirectory: URL) throws {
        let url = outputDirectory.appendingPathComponent("sample.sqlite")
        try prepare(url)

        var sql = """
        PRAGMA foreign_keys = ON;
        CREATE TABLE authors (
          id INTEGER PRIMARY KEY,
          name TEXT NOT NULL,
          country TEXT,
          born_year INTEGER
        );
        CREATE TABLE books (
          id INTEGER PRIMARY KEY,
          author_id INTEGER NOT NULL REFERENCES authors(id),
          title TEXT NOT NULL,
          published_year INTEGER,
          price_cents INTEGER,
          rating REAL
        );
        CREATE INDEX idx_books_author_id ON books(author_id);
        BEGIN;
        """

        let authorNames = [
            "Jürgen Müller", "Björn Weiß", "Zoë Çelik", "Matthias Groß",
            "Renée Özdemir", "Karl-Heinz Schröder", "Änne Kröger", "İlknur Yılmaz",
        ]
        let countries = ["DE", "AT", "CH", "TR", "FR"]

        for id in 1...150 {
            let name = authorNames[id % authorNames.count] + " \(id)"
            let country = id % 10 == 0 ? "NULL" : sqlLiteral(countries[id % countries.count])
            let bornYear = String(1930 + (id * 7) % 70)
            sql.append("INSERT INTO authors (id, name, country, born_year) VALUES (\(id), \(sqlLiteral(name)), \(country), \(bornYear));\n")
        }

        let genres = ["Roman", "Sachbuch", "Krimi", "Lyrik", "Science-Fiction"]
        for id in 1...900 {
            let authorID = 1 + (id * 13) % 150
            let title = "Buch \(id) – \(genres[id % genres.count])"
            let year: String = id % 25 == 0 ? "NULL" : String(1990 + (id * 3) % 35)
            let price = 900 + (id * 37) % 3000
            let rating = String(format: "%.1f", Double(10 + id % 40) / 10.0)
            sql.append(
                "INSERT INTO books (id, author_id, title, published_year, price_cents, rating) "
                    + "VALUES (\(id), \(authorID), \(sqlLiteral(title)), \(year), \(price), \(rating));\n"
            )
        }
        sql.append("COMMIT;\n")
        sql.append("""
        CREATE VIEW author_book_counts AS
        SELECT author_id, COUNT(*) AS book_count, ROUND(AVG(rating), 2) AS avg_rating
        FROM books
        GROUP BY author_id;
        """)

        try runSQLite(database: url, sql: sql)

        let counts = try runSQLiteQuery(database: url, query: "SELECT COUNT(*) FROM authors; SELECT COUNT(*) FROM books;")
        print("sample.sqlite: \(counts.replacingOccurrences(of: "\n", with: " / ")) rows (authors / books), \(size(of: url))")
    }

    private static func runSQLite(database: URL, sql: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        process.arguments = [database.path]

        let standardInput = Pipe()
        let standardError = Pipe()
        process.standardInput = standardInput
        process.standardError = standardError

        try process.run()
        try standardInput.fileHandleForWriting.write(contentsOf: Data(sql.utf8))
        try standardInput.fileHandleForWriting.close()
        process.waitUntilExit()

        guard process.terminationStatus == 0 else {
            let errorData = standardError.fileHandleForReading.readDataToEndOfFile()
            throw FixtureError.sqliteFailed(String(decoding: errorData, as: UTF8.self))
        }
    }

    private static func runSQLiteQuery(database: URL, query: String) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        process.arguments = [database.path, query]

        let standardOutput = Pipe()
        let standardError = Pipe()
        process.standardOutput = standardOutput
        process.standardError = standardError

        try process.run()
        process.waitUntilExit()

        guard process.terminationStatus == 0 else {
            let errorData = standardError.fileHandleForReading.readDataToEndOfFile()
            throw FixtureError.sqliteFailed(String(decoding: errorData, as: UTF8.self))
        }

        let outputData = standardOutput.fileHandleForReading.readDataToEndOfFile()
        return String(decoding: outputData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - sample.duckdb

    private static func generateDuckDBDatabase(outputDirectory: URL) throws {
        let url = outputDirectory.appendingPathComponent("sample.duckdb")
        try prepare(url)

        do {
            let database = try Database(store: .file(at: url))
            let connection = try database.connect()

            try connection.execute("""
            CREATE TABLE teams (
              id INTEGER PRIMARY KEY,
              name VARCHAR,
              region VARCHAR
            )
            """)
            try connection.execute("""
            CREATE TABLE employees (
              id INTEGER PRIMARY KEY,
              team_id INTEGER,
              name VARCHAR,
              salary DOUBLE,
              active BOOLEAN
            )
            """)

            let teamNames = ["Core", "Data", "Design", "Platform", "Research", "Support"]
            let regions = ["EU", "US", "APAC"]
            for id in 1...12 {
                let name = teamNames[(id - 1) % teamNames.count] + " \(id)"
                let region = regions[id % regions.count]
                try connection.execute(
                    "INSERT INTO teams VALUES (\(id), \(sqlLiteral(name)), \(sqlLiteral(region)))"
                )
            }

            let employeeNames = [
                "Jürgen Müller", "Björn Weiß", "Zoë Çelik", "Matthias Groß",
                "Renée Özdemir", "Karl-Heinz Schröder",
            ]
            for id in 1...120 {
                let teamID = 1 + (id * 7) % 12
                let name = employeeNames[id % employeeNames.count] + " \(id)"
                let salary = String(format: "%.2f", 45_000 + Double((id * 917) % 70_000))
                let active = id % 9 == 0 ? "false" : "true"
                try connection.execute(
                    "INSERT INTO employees VALUES (\(id), \(teamID), \(sqlLiteral(name)), \(salary), \(active))"
                )
            }

            try connection.execute("""
            CREATE VIEW active_employees AS
            SELECT * FROM employees WHERE active = true
            """)
        }

        let readConfig = Database.Configuration()
        try readConfig.setValue("READ_ONLY", forKey: "access_mode")
        let readDatabase = try Database(store: .file(at: url), configuration: readConfig)
        let readConnection = try readDatabase.connect()
        let teams = try fetchInt64(readConnection, "SELECT count(*) FROM teams")
        let employees = try fetchInt64(readConnection, "SELECT count(*) FROM employees")
        let active = try fetchInt64(readConnection, "SELECT count(*) FROM active_employees")
        print("sample.duckdb: \(teams) teams / \(employees) employees / \(active) active view rows, \(size(of: url))")
    }

    // MARK: - Validation

    private static func validate(connection: Connection, outputDirectory: URL) throws {
        let parquetURL = outputDirectory.appendingPathComponent("nested.parquet")
        let messyCSVURL = outputDirectory.appendingPathComponent("messy_german.csv")
        let jsonURL = outputDirectory.appendingPathComponent("events.jsonl")
        let sqliteURL = outputDirectory.appendingPathComponent("sample.sqlite")
        let duckdbURL = outputDirectory.appendingPathComponent("sample.duckdb")

        let parquetRows = try fetchInt64(connection, "SELECT count(*) FROM read_parquet(\(sqlLiteral(parquetURL.path)))")
        let jsonRows = try fetchInt64(connection, "SELECT count(*) FROM read_json_auto(\(sqlLiteral(jsonURL.path)))")

        guard parquetRows == 50_000 else {
            throw FixtureError.validationFailed("nested.parquet expected 50000 rows, found \(parquetRows)")
        }
        guard jsonRows == 5_000 else {
            throw FixtureError.validationFailed("events.jsonl expected 5000 rows, found \(jsonRows)")
        }

        let typesSQL = """
        SELECT
          typeof(address) AS address,
          typeof(tags) AS tags,
          typeof(created_at) AS created_at,
          typeof(price) AS price,
          typeof(payload) AS payload
        FROM read_parquet(\(sqlLiteral(parquetURL.path)))
        LIMIT 1
        """
        let typesResult = try connection.query(typesSQL)
        let typeDescriptions = (0..<typesResult.columnCount).map { index in
            let name = typesResult.columnName(at: index)
            let value = typesResult.column(at: index).cast(to: String.self)[0] ?? "NULL"
            return "\(name)=\(value)"
        }
        print("nested.parquet types: \(typeDescriptions.joined(separator: ", "))")

        let nestedResult = try connection.query(
            "SELECT address, tags, payload FROM read_parquet(\(sqlLiteral(parquetURL.path))) LIMIT 1"
        )
        let underlyingTypes = (0..<nestedResult.columnCount).map { index in
            let name = nestedResult.columnName(at: index)
            let type = nestedResult.column(at: index).underlyingDatabaseType
            return "\(name)=\(type)(\(type.rawValue))"
        }
        print("nested.parquet C types: \(underlyingTypes.joined(separator: ", "))")

        var strictReadFailed = false
        do {
            _ = try fetchInt64(
                connection,
                "SELECT count(*) FROM read_csv_auto(\(sqlLiteral(messyCSVURL.path)), delim=';', header=true)"
            )
        } catch {
            strictReadFailed = true
        }
        guard strictReadFailed else {
            throw FixtureError.validationFailed("messy_german.csv parsed without error; malformed row not detected")
        }
        let tolerantRows = try fetchInt64(
            connection,
            "SELECT count(*) FROM read_csv_auto(\(sqlLiteral(messyCSVURL.path)), delim=';', header=true, ignore_errors=true)"
        )
        print("messy_german.csv: strict read fails as expected; ignore_errors=true reads \(tolerantRows) rows")

        let foreignKeyCount = try runSQLiteQuery(
            database: sqliteURL,
            query: "SELECT COUNT(*) FROM pragma_foreign_key_list('books');"
        )
        guard foreignKeyCount == "1" else {
            throw FixtureError.validationFailed("sample.sqlite expected 1 books foreign key, found \(foreignKeyCount)")
        }

        let duckConfig = Database.Configuration()
        try duckConfig.setValue("READ_ONLY", forKey: "access_mode")
        let duckDatabase = try Database(store: .file(at: duckdbURL), configuration: duckConfig)
        let duckConnection = try duckDatabase.connect()
        let duckTableCount = try fetchInt64(
            duckConnection,
            "SELECT count(*) FROM duckdb_tables() WHERE schema_name = 'main'"
        )
        let employeeRows = try fetchInt64(duckConnection, "SELECT count(*) FROM employees")
        guard duckTableCount >= 2, employeeRows == 120 else {
            throw FixtureError.validationFailed("sample.duckdb table/row validation failed")
        }
    }

    private static func fetchInt64(_ connection: Connection, _ sql: String) throws -> Int64 {
        let result = try connection.query(sql)
        guard result.columnCount > 0, result.rowCount > 0 else {
            throw FixtureError.validationFailed("query returned no rows: \(sql)")
        }
        let column = result.column(at: 0).cast(to: Int64.self)
        guard let value = column[0] else {
            throw FixtureError.validationFailed("query returned NULL: \(sql)")
        }
        return value
    }

    // MARK: - SQL

    private static func sqlLiteral(_ value: String) -> String {
        "'\(value.replacingOccurrences(of: "'", with: "''"))'"
    }
}

private enum FixtureError: Error, CustomStringConvertible {
    case sqliteFailed(String)
    case validationFailed(String)

    var description: String {
        switch self {
        case .sqliteFailed(let message):
            return "sqlite3 failed: \(message)"
        case .validationFailed(let message):
            return "fixture validation failed: \(message)"
        }
    }
}
