import XCTest
@testable import ParqLensCore

final class DatabaseBrowsingTests: XCTestCase {
    func testSQLiteTableCatalogAndTableSwitching() async throws {
        let url = try Fixtures.url("sample.sqlite")
        let engine = try SQLiteSourceActor(url: url)
        let source = try Fixtures.source("sample.sqlite")

        let tables = try await engine.tables(for: source)
        XCTAssertEqual(
            tables.map(\.name),
            ["authors", "books", "author_book_counts"]
        )
        XCTAssertEqual(tables.first(where: { $0.name == "books" })?.kind, .table)
        XCTAssertEqual(tables.first(where: { $0.name == "author_book_counts" })?.kind, .view)

        let booksSource = DataSource(
            url: url,
            kind: .sqlite,
            tableName: "books"
        )
        let schema = try await engine.schema(for: booksSource, parseOptions: CSVParseOptions())
        XCTAssertEqual(schema.tableName, "books")
        XCTAssertEqual(
            schema.columns.map(\.name),
            ["id", "author_id", "title", "published_year", "price_cents", "rating"]
        )

        let total = try await engine.totalRowCount(for: booksSource, parseOptions: CSVParseOptions())
        XCTAssertEqual(total, 900)
        let state = QueryState(source: booksSource)
        let count = try await engine.filteredRowCount(state: state, schema: schema)
        XCTAssertEqual(count, 900)

        let page = try await engine.fetchPage(
            state: state,
            schema: schema,
            limit: 3,
            offset: 0,
            generation: 1
        )
        XCTAssertEqual(page.rows.count, 3)
        XCTAssertEqual(page.rows.first?.cells.first, .text("1"))
    }

    func testDuckDBTableCatalogViewsAndSwitching() async throws {
        let url = try Fixtures.url("sample.duckdb")
        let source = try Fixtures.source("sample.duckdb")
        let engine = try DuckDBActor(databaseFile: url)

        let tables = try await engine.tables(for: source)
        XCTAssertTrue(tables.contains { $0.name == "employees" && $0.kind == .table })
        XCTAssertTrue(tables.contains { $0.name == "teams" && $0.kind == .table })
        XCTAssertTrue(tables.contains { $0.name == "active_employees" && $0.kind == .view })
        XCTAssertEqual(
            tables.first(where: { $0.name == "employees" })?.rowCountHint,
            120
        )

        let selected = DataSource(
            url: url,
            kind: .duckdb,
            tableName: "employees",
            schemaName: "main"
        )
        let schema = try await engine.schema(for: selected, parseOptions: CSVParseOptions())
        XCTAssertEqual(schema.tableName, "employees")
        XCTAssertEqual(
            schema.columns.map(\.name),
            ["id", "team_id", "name", "salary", "active"]
        )

        let total = try await engine.totalRowCount(for: selected, parseOptions: CSVParseOptions())
        XCTAssertEqual(total, 120)
        let state = QueryState(source: selected)
        let count = try await engine.filteredRowCount(state: state, schema: schema)
        XCTAssertEqual(count, 120)
        let page = try await engine.fetchPage(
            state: state,
            schema: schema,
            limit: 5,
            offset: 0,
            generation: 2
        )
        XCTAssertEqual(page.rows.count, 5)
        XCTAssertEqual(page.rows.first?.cells.first, .text("1"))
    }

    func testScratchpadJoinsSQLiteTablesAndCSV() async throws {
        let sqliteURL = try Fixtures.url("sample.sqlite")
        let clean = try Fixtures.source("clean.csv")
        let authors = DataSource(url: sqliteURL, kind: .sqlite, tableName: "authors")
        let books = DataSource(url: sqliteURL, kind: .sqlite, tableName: "books")

        let registrations = ScratchpadViewNaming.makeRegistrations(candidates: [
            ScratchpadViewCandidate(
                displayName: "sample_authors",
                source: authors,
                parseOptions: CSVParseOptions()
            ),
            ScratchpadViewCandidate(
                displayName: "sample_books",
                source: books,
                parseOptions: CSVParseOptions()
            ),
            ScratchpadViewCandidate(
                displayName: "clean.csv",
                source: clean,
                parseOptions: CSVParseOptions()
            ),
        ])
        XCTAssertEqual(registrations.map(\.alias), ["sample_authors", "sample_books", "clean"])

        let session = try await Task.detached {
            try ScratchpadSession()
        }.value
        try await session.registerViews(registrations)

        let sqliteJoin = """
        SELECT a.name AS author, b.title, b.rating
        FROM sample_books b
        JOIN sample_authors a ON a.id = b.author_id
        ORDER BY b.id
        LIMIT 20
        """
        let descriptor = try await session.prepare(sqliteJoin, generation: 10)
        XCTAssertEqual(descriptor.kind, .tabular)
        XCTAssertEqual(descriptor.totalRowCount, 20)
        XCTAssertEqual(descriptor.schema.columns.map(\.name), ["author", "title", "rating"])

        let page = try await session.fetchPage(
            sql: descriptor.normalizedSQL,
            schema: descriptor.schema,
            limit: 5,
            offset: 0,
            generation: 11
        )
        XCTAssertEqual(page.rows.count, 5)
        XCTAssertNotNil(page.rows.first?.cells.first?.displayText)

        let crossFile = """
        SELECT count(*) AS matches
        FROM sample_books b
        JOIN clean c ON c.id = b.id
        """
        let crossDescriptor = try await session.prepare(crossFile, generation: 12)
        let crossPage = try await session.fetchPage(
            sql: crossDescriptor.normalizedSQL,
            schema: crossDescriptor.schema,
            limit: 1,
            offset: 0,
            generation: 13
        )
        XCTAssertEqual(crossPage.rows.first?.cells.first, .text("900"))

        // Re-registering the same tables exercises the install cache.
        try await session.registerViews(registrations)
        let again = try await session.prepare("SELECT count(*) FROM sample_books", generation: 14)
        XCTAssertEqual(again.totalRowCount, 1)
    }

    func testScratchpadJoinsDuckDBTableWithParquet() async throws {
        let duckURL = try Fixtures.url("sample.duckdb")
        let nested = try Fixtures.source("nested.parquet")
        let employees = DataSource(
            url: duckURL,
            kind: .duckdb,
            tableName: "employees",
            schemaName: "main"
        )
        let registrations = ScratchpadViewNaming.makeRegistrations(candidates: [
            ScratchpadViewCandidate(
                displayName: "sample_employees",
                source: employees,
                parseOptions: CSVParseOptions()
            ),
            ScratchpadViewCandidate(
                displayName: "nested.parquet",
                source: nested,
                parseOptions: CSVParseOptions()
            ),
        ])
        XCTAssertEqual(registrations.map(\.alias), ["sample_employees", "nested"])

        let session = try await Task.detached {
            try ScratchpadSession()
        }.value
        try await session.registerViews(registrations)

        let sql = """
        SELECT e.id, e.name, n.price
        FROM sample_employees e
        JOIN nested n ON n.id = e.id
        WHERE e.id <= 20
        ORDER BY e.id
        """
        let descriptor = try await session.prepare(sql, generation: 20)
        XCTAssertEqual(descriptor.totalRowCount, 20)
        XCTAssertEqual(descriptor.schema.columns.map(\.name), ["id", "name", "price"])

        let page = try await session.fetchPage(
            sql: descriptor.normalizedSQL,
            schema: descriptor.schema,
            limit: 20,
            offset: 0,
            generation: 21
        )
        XCTAssertEqual(page.rows.count, 20)
        XCTAssertEqual(page.rows.first?.cells.first, .text("1"))
    }

    func testSQLiteRegistrationReportsStreamingProgress() async throws {
        let sqliteURL = try Fixtures.url("sample.sqlite")
        let source = DataSource(url: sqliteURL, kind: .sqlite, tableName: "authors")
        let registration = ScratchpadViewRegistration(
            alias: "sample_authors",
            displayName: "sample_authors",
            source: source,
            parseOptions: CSVParseOptions()
        )
        let box = ProgressBox()
        let session = try await Task.detached {
            try ScratchpadSession()
        }.value

        try await session.registerViews([registration]) { progress in
            box.append(progress)
        }

        let updates = box.snapshot()
        XCTAssertTrue(updates.contains { $0.message.contains("Streaming SQLite authors") })
        XCTAssertEqual(updates.compactMap(\.rows).max(), 150)
    }
}

private final class ProgressBox: @unchecked Sendable {
    private let lock = NSLock()
    private var updates: [ScratchpadInstallProgress] = []

    func append(_ update: ScratchpadInstallProgress) {
        lock.lock()
        updates.append(update)
        lock.unlock()
    }

    func snapshot() -> [ScratchpadInstallProgress] {
        lock.lock()
        defer { lock.unlock() }
        return updates
    }
}
