import XCTest
@testable import ParqLensCore

final class DuckDBFixtureTests: XCTestCase {
    func testCleanCSVSchemaCountAndPaging() async throws {
        let source = try Fixtures.source("clean.csv")
        let engine = try DuckDBActor()
        let options = CSVParseOptions()

        let schema = try await engine.schema(for: source, parseOptions: options)
        XCTAssertEqual(
            schema.columns.map(\.name),
            ["id", "name", "email", "age", "salary", "signup_date", "active", "score"]
        )
        XCTAssertEqual(schema.column(named: "id")?.kind, .integer)
        XCTAssertEqual(schema.column(named: "name")?.kind, .text)
        XCTAssertEqual(schema.column(named: "signup_date")?.kind, .date)
        XCTAssertEqual(schema.column(named: "active")?.kind, .boolean)

        let total = try await engine.totalRowCount(for: source, parseOptions: options)
        XCTAssertEqual(total, 10_000)

        let state = QueryState(source: source, parseOptions: options)
        let firstPage = try await engine.fetchPage(
            state: state,
            schema: schema,
            limit: ChunkedRowCache.pageSize,
            offset: 0,
            generation: 11
        )
        XCTAssertEqual(firstPage.rows.count, 500)
        XCTAssertEqual(firstPage.rows.first?.cells.first, .text("1"))
        XCTAssertEqual(firstPage.rows.last?.cells.first, .text("500"))
        XCTAssertEqual(firstPage.generation, 11)

        let lastPage = try await engine.fetchPage(
            state: state,
            schema: schema,
            limit: ChunkedRowCache.pageSize,
            offset: 9_500,
            generation: 12
        )
        XCTAssertEqual(lastPage.rows.first?.cells.first, .text("9501"))
        XCTAssertEqual(lastPage.rows.last?.cells.first, .text("10000"))
    }

    func testCleanCSVSearchAndSort() async throws {
        let source = try Fixtures.source("clean.csv")
        let engine = try DuckDBActor()
        let options = CSVParseOptions()
        let schema = try await engine.schema(for: source, parseOptions: options)

        var state = QueryState(source: source, parseOptions: options)
        state.globalSearch = "user9999@example.com"
        let filtered = try await engine.filteredRowCount(state: state, schema: schema)
        XCTAssertEqual(filtered, 1)

        let searchPage = try await engine.fetchPage(
            state: state,
            schema: schema,
            limit: 500,
            offset: 0,
            generation: 1
        )
        XCTAssertEqual(searchPage.rows.first?.cells.first, .text("10000"))

        state = QueryState(source: source, parseOptions: options)
        state.sorts = [QuerySort(columnName: "id", ascending: false)]
        let sortedPage = try await engine.fetchPage(
            state: state,
            schema: schema,
            limit: 500,
            offset: 0,
            generation: 2
        )
        XCTAssertEqual(sortedPage.rows.first?.cells.first, .text("10000"))
    }

    func testMessyGermanCSVStrictFailureAndTolerantRecovery() async throws {
        let source = try Fixtures.source("messy_german.csv")
        let engine = try DuckDBActor()

        let detectedDelimiter = try await engine.detectedDelimiter(
            for: source,
            parseOptions: CSVParseOptions()
        )
        XCTAssertEqual(detectedDelimiter, ";")

        let strictOptions = CSVParseOptions(delimiter: ";")
        var strictFailure: Error?
        do {
            _ = try await engine.schema(for: source, parseOptions: strictOptions)
            _ = try await engine.totalRowCount(for: source, parseOptions: strictOptions)
        } catch {
            strictFailure = error
        }
        XCTAssertNotNil(strictFailure, "The malformed row must fail a strict read")
        if let engineError = strictFailure as? EngineError {
            XCTAssertTrue(engineError.looksLikeCSVParseFailure)
            XCTAssertFalse(engineError.message.isEmpty)
        }

        var tolerantOptions = strictOptions
        tolerantOptions.ignoreErrors = true
        let tolerantSchema = try await engine.schema(for: source, parseOptions: tolerantOptions)
        XCTAssertEqual(tolerantSchema.columns.count, 9)
        XCTAssertTrue(tolerantSchema.columns.map(\.name).contains("Straße"))
        XCTAssertTrue(tolerantSchema.columns.map(\.name).contains("Größe"))

        let total = try await engine.totalRowCount(for: source, parseOptions: tolerantOptions)
        XCTAssertEqual(total, 249)

        let state = QueryState(
            source: source,
            parseOptions: tolerantOptions,
            filters: [.contains(column: "Straße", value: "Hauptstraße")],
            globalSearch: "Müller"
        )
        let filtered = try await engine.filteredRowCount(state: state, schema: tolerantSchema)
        XCTAssertGreaterThan(filtered, 0)

        let page = try await engine.fetchPage(
            state: state,
            schema: tolerantSchema,
            limit: 500,
            offset: 0,
            generation: 3
        )
        XCTAssertEqual(page.rows.count, Int(filtered))
    }

    func testNestedParquetSchemaAndValues() async throws {
        let source = try Fixtures.source("nested.parquet")
        let engine = try DuckDBActor()
        let schema = try await engine.schema(for: source, parseOptions: CSVParseOptions())

        XCTAssertEqual(schema.column(named: "address")?.kind, .structType)
        XCTAssertEqual(schema.column(named: "tags")?.kind, .list)
        XCTAssertEqual(schema.column(named: "price")?.kind, .decimal)
        XCTAssertEqual(schema.column(named: "payload")?.kind, .json)
        XCTAssertEqual(schema.column(named: "created_at")?.kind, .timestamp)

        let total = try await engine.totalRowCount(for: source, parseOptions: CSVParseOptions())
        XCTAssertEqual(total, 50_000)

        let state = QueryState(source: source)
        let page = try await engine.fetchPage(
            state: state,
            schema: schema,
            limit: 500,
            offset: 0,
            generation: 4
        )
        XCTAssertEqual(page.rows.count, 500)

        let addressIndex = try XCTUnwrap(schema.index(ofColumn: "address"))
        let tagsIndex = try XCTUnwrap(schema.index(ofColumn: "tags"))
        let payloadIndex = try XCTUnwrap(schema.index(ofColumn: "payload"))
        let nameIndex = try XCTUnwrap(schema.index(ofColumn: "name"))

        if case .nested(let kind, let preview, let json) = page.rows[1].cells[addressIndex] {
            XCTAssertEqual(kind, .structValue)
            XCTAssertEqual(preview, "{ 3 keys }")
            XCTAssertTrue(json.contains("\"city\""))
        } else {
            XCTFail("Expected STRUCT badge for address")
        }

        if case .nested(let kind, let preview, _) = page.rows[1].cells[tagsIndex] {
            XCTAssertEqual(kind, .list)
            XCTAssertEqual(preview, "[ 3 items ]")
        } else {
            XCTFail("Expected LIST badge for tags")
        }

        if case .nested(let kind, _, _) = page.rows[1].cells[payloadIndex] {
            XCTAssertEqual(kind, .json)
        } else {
            XCTFail("Expected JSON badge for payload")
        }

        XCTAssertEqual(page.rows[0].cells[payloadIndex], .null)
        XCTAssertEqual(page.rows[0].cells[nameIndex], .null)
        if case .nested(let kind, _, let json) = page.rows[37].cells[addressIndex] {
            XCTAssertEqual(kind, .structValue)
            XCTAssertTrue(json.contains("\"city\":null"))
        } else {
            XCTFail("Expected a STRUCT with NULL members at row 38")
        }
    }

    func testEventsJSONLSchemaAndValues() async throws {
        let source = try Fixtures.source("events.jsonl")
        let engine = try DuckDBActor()
        let schema = try await engine.schema(for: source, parseOptions: CSVParseOptions())

        XCTAssertEqual(schema.column(named: "user")?.kind, .structType)
        XCTAssertEqual(schema.column(named: "tags")?.kind, .list)
        XCTAssertEqual(schema.column(named: "payload")?.kind, .structType)

        let total = try await engine.totalRowCount(for: source, parseOptions: CSVParseOptions())
        XCTAssertEqual(total, 5_000)

        let state = QueryState(source: source)
        let page = try await engine.fetchPage(
            state: state,
            schema: schema,
            limit: 500,
            offset: 0,
            generation: 5
        )
        XCTAssertEqual(page.rows.count, 500)

        let userIndex = try XCTUnwrap(schema.index(ofColumn: "user"))
        if case .nested(let kind, let preview, let json) = page.rows[0].cells[userIndex] {
            XCTAssertEqual(kind, .structValue)
            XCTAssertTrue(preview.contains("keys"))
            XCTAssertTrue(json.contains("\"name\""))
        } else {
            XCTFail("Expected nested user value")
        }

        var searchState = QueryState(source: source, globalSearch: "Jürgen")
        let filtered = try await engine.filteredRowCount(state: searchState, schema: schema)
        XCTAssertGreaterThan(filtered, 0)
        searchState.globalSearch = "no-such-event-anywhere"
        let noResults = try await engine.filteredRowCount(state: searchState, schema: schema)
        XCTAssertEqual(noResults, 0)
    }
}

final class SQLiteFixtureTests: XCTestCase {
    func testSampleSQLiteSchemaCountPagingAndFilters() async throws {
        let url = try Fixtures.url("sample.sqlite")
        let engine = try SQLiteSourceActor(url: url)
        XCTAssertEqual(engine.tableName, "authors")

        let source = try Fixtures.source("sample.sqlite")
        let schema = try await engine.schema(for: source, parseOptions: CSVParseOptions())
        XCTAssertEqual(schema.sourceKind, .sqlite)
        XCTAssertEqual(schema.tableName, "authors")
        XCTAssertEqual(schema.columns.map(\.name), ["id", "name", "country", "born_year"])
        XCTAssertEqual(schema.column(named: "id")?.kind, .integer)
        XCTAssertEqual(schema.column(named: "name")?.kind, .text)

        let total = try await engine.totalRowCount(for: source, parseOptions: CSVParseOptions())
        XCTAssertEqual(total, 150)

        let state = QueryState(source: source)
        let page = try await engine.fetchPage(
            state: state,
            schema: schema,
            limit: 500,
            offset: 0,
            generation: 6
        )
        XCTAssertEqual(page.rows.count, 150)
        XCTAssertEqual(page.rows.first?.cells.first, .text("1"))

        let laterPage = try await engine.fetchPage(
            state: state,
            schema: schema,
            limit: 50,
            offset: 100,
            generation: 7
        )
        XCTAssertEqual(laterPage.rows.count, 50)
        XCTAssertEqual(laterPage.rows.first?.cells.first, .text("101"))

        let filteredState = QueryState(
            source: source,
            filters: [.equals(column: "country", value: .text("DE"))]
        )
        let filtered = try await engine.filteredRowCount(state: filteredState, schema: schema)
        XCTAssertGreaterThan(filtered, 0)
        let filteredPage = try await engine.fetchPage(
            state: filteredState,
            schema: schema,
            limit: 500,
            offset: 0,
            generation: 8
        )
        XCTAssertEqual(filteredPage.rows.count, Int(filtered))

        var searchState = QueryState(source: source, globalSearch: "Müller")
        let searched = try await engine.filteredRowCount(state: searchState, schema: schema)
        XCTAssertGreaterThan(searched, 0)

        let searchPage = try await engine.fetchPage(
            state: searchState,
            schema: schema,
            limit: 500,
            offset: 0,
            generation: 9
        )
        XCTAssertEqual(searchPage.rows.count, Int(searched))

        searchState.globalSearch = "no-such-author"
        let noResults = try await engine.filteredRowCount(state: searchState, schema: schema)
        XCTAssertEqual(noResults, 0)
    }

    func testSampleSQLiteSortingUsesNativeTypes() async throws {
        let url = try Fixtures.url("sample.sqlite")
        let engine = try SQLiteSourceActor(url: url)
        let source = try Fixtures.source("sample.sqlite")
        let schema = try await engine.schema(for: source, parseOptions: CSVParseOptions())

        var state = QueryState(source: source)
        state.sorts = [QuerySort(columnName: "id", ascending: false)]

        let page = try await engine.fetchPage(
            state: state,
            schema: schema,
            limit: 500,
            offset: 0,
            generation: 10
        )
        XCTAssertEqual(page.rows.first?.cells.first, .text("150"))
    }
}

final class MainThreadIsolationTests: XCTestCase {
    @MainActor
    func testEngineQueriesHopOffMainThread() async throws {
        let source = try Fixtures.source("clean.csv")
        let engine = try await Task.detached(priority: .userInitiated) {
            try DuckDBActor()
        }.value

        let schema = try await engine.schema(for: source, parseOptions: CSVParseOptions())
        let page = try await engine.fetchPage(
            state: QueryState(source: source),
            schema: schema,
            limit: 10,
            offset: 0,
            generation: 21
        )

        XCTAssertEqual(page.rows.count, 10)
        XCTAssertEqual(page.rows.first?.cells.first, .text("1"))
    }
}
