import XCTest
@testable import ParqLensCore

final class ExportServiceTests: XCTestCase {
    private var temporaryDirectory: URL!

    override func setUpWithError() throws {
        temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ParqLensExportTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let temporaryDirectory {
            try? FileManager.default.removeItem(at: temporaryDirectory)
        }
    }

    func testFilteredGridExportRoundTripsAllFormats() async throws {
        let source = try Fixtures.source("clean.csv")
        let engine = try DuckDBActor()
        let schema = try await engine.schema(for: source, parseOptions: CSVParseOptions())
        let state = QueryState(
            source: source,
            filters: [.range(column: "age", lower: .integer(30), upper: nil)],
            sorts: [QuerySort(columnName: "id", ascending: true)]
        )
        let expectedRows = try await engine.filteredRowCount(state: state, schema: schema)
        let query = try QueryBuilder().duckDBFilteredSelectSQL(state: state, schema: schema)
        let exporter = try await Task.detached {
            try ExportService()
        }.value

        let cases: [(ExportFormat, DataSourceKind)] = [
            (.csv, .csv),
            (.jsonl, .jsonl),
            (.parquetSnappy, .parquet),
            (.parquetZstd, .parquet),
        ]

        for (format, kind) in cases {
            let destination = temporaryDirectory
                .appendingPathComponent("filtered-\(format.rawValue).\(format.fileExtension)")
            let result = try await exporter.export(
                querySQL: query,
                views: [],
                destination: destination,
                format: format
            )

            XCTAssertGreaterThan(result.byteCount, 0, format.displayName)
            let readEngine = try DuckDBActor()
            let readSource = DataSource(url: destination, kind: kind)
            let readCount = try await readEngine.totalRowCount(
                for: readSource,
                parseOptions: CSVParseOptions()
            )
            XCTAssertEqual(readCount, expectedRows, format.displayName)
        }
    }

    func testScratchpadJoinExportWithRegisteredViews() async throws {
        let clean = try Fixtures.source("clean.csv")
        let nested = try Fixtures.source("nested.parquet")
        let registrations = ScratchpadViewNaming.makeRegistrations(candidates: [
            ScratchpadViewCandidate(displayName: "clean.csv", source: clean, parseOptions: CSVParseOptions()),
            ScratchpadViewCandidate(displayName: "nested.parquet", source: nested, parseOptions: CSVParseOptions()),
        ])
        let query = """
        SELECT c.id, c.name, n.price, n.address
        FROM clean c
        JOIN nested n ON c.id = n.id
        WHERE c.id <= 20
        ORDER BY c.id
        """
        let destination = temporaryDirectory.appendingPathComponent("join.csv")
        let exporter = try await Task.detached {
            try ExportService()
        }.value
        let result = try await exporter.export(
            querySQL: query,
            views: registrations,
            destination: destination,
            format: .csv
        )
        XCTAssertGreaterThan(result.byteCount, 0)

        let readEngine = try DuckDBActor()
        let readSource = DataSource(url: destination, kind: .csv)
        let count = try await readEngine.totalRowCount(
            for: readSource,
            parseOptions: CSVParseOptions()
        )
        XCTAssertEqual(count, 20)
        let schema = try await readEngine.schema(for: readSource, parseOptions: CSVParseOptions())
        XCTAssertEqual(schema.columns.map(\.name), ["id", "name", "price", "address"])
    }

    func testExportRejectsMutatingQuery() async throws {
        let exporter = try await Task.detached {
            try ExportService()
        }.value
        let destination = temporaryDirectory.appendingPathComponent("rejected.csv")

        do {
            _ = try await exporter.export(
                querySQL: "DELETE FROM clean",
                views: [],
                destination: destination,
                format: .csv
            )
            XCTFail("Expected read-only rejection")
        } catch is SQLGuardError {
            XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
        }
    }

    func testExportReplacesExistingFile() async throws {
        let source = try Fixtures.source("clean.csv")
        let query = "SELECT id, name FROM read_csv_auto(\(SQLLiteral.path(source.url).sql)) LIMIT 5"
        let destination = temporaryDirectory.appendingPathComponent("replace.csv")
        try Data("stale content".utf8).write(to: destination)

        let exporter = try await Task.detached {
            try ExportService()
        }.value
        let result = try await exporter.export(
            querySQL: query,
            views: [],
            destination: destination,
            format: .csv
        )

        let contents = try String(decoding: Data(contentsOf: destination), as: UTF8.self)
        XCTAssertFalse(contents.contains("stale content"))
        XCTAssertGreaterThan(result.byteCount, 0)
    }

    func testSQLiteAndDuckDBRegistrationsExportRoundTrip() async throws {
        let sqliteURL = try Fixtures.url("sample.sqlite")
        let duckURL = try Fixtures.url("sample.duckdb")

        let sqliteBooks = DataSource(url: sqliteURL, kind: .sqlite, tableName: "books")
        let duckEmployees = DataSource(
            url: duckURL,
            kind: .duckdb,
            tableName: "employees",
            schemaName: "main"
        )

        let sqliteRegistration = ScratchpadViewRegistration(
            alias: "sample_books",
            displayName: "sample_books",
            source: sqliteBooks,
            parseOptions: CSVParseOptions()
        )
        let duckRegistration = ScratchpadViewRegistration(
            alias: "sample_employees",
            displayName: "sample_employees",
            source: duckEmployees,
            parseOptions: CSVParseOptions()
        )

        let exporter = try await Task.detached {
            try ExportService()
        }.value
        let csvDestination = temporaryDirectory.appendingPathComponent("sqlite-books.csv")
        let csvResult = try await exporter.export(
            querySQL: "SELECT id, title FROM sample_books WHERE id <= 10 ORDER BY id",
            views: [sqliteRegistration],
            destination: csvDestination,
            format: .csv
        )
        XCTAssertGreaterThan(csvResult.byteCount, 0)
        let csvRowCount = try await DuckDBActor().totalRowCount(
            for: DataSource(url: csvDestination, kind: .csv),
            parseOptions: CSVParseOptions()
        )
        XCTAssertEqual(csvRowCount, 10)

        let parquetDestination = temporaryDirectory.appendingPathComponent("duck-employees.parquet")
        let parquetResult = try await exporter.export(
            querySQL: "SELECT id, name FROM sample_employees WHERE id <= 5 ORDER BY id",
            views: [duckRegistration],
            destination: parquetDestination,
            format: .parquetZstd
        )
        XCTAssertGreaterThan(parquetResult.byteCount, 0)
        let parquetRowCount = try await DuckDBActor().totalRowCount(
            for: DataSource(url: parquetDestination, kind: .parquet),
            parseOptions: CSVParseOptions()
        )
        XCTAssertEqual(parquetRowCount, 5)
    }
}
