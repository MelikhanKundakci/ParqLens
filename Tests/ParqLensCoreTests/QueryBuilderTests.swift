import XCTest
@testable import ParqLensCore

final class QueryBuilderTests: XCTestCase {
    private var schema: TableSchema {
        TableSchema(
            columns: [
                ColumnSchema(name: "order", typeName: "BIGINT", nullable: false),
                ColumnSchema(name: "first name", typeName: "VARCHAR", nullable: true),
                ColumnSchema(name: "Grüße 😀", typeName: "VARCHAR", nullable: true),
                ColumnSchema(name: "payload", typeName: "JSON", nullable: true),
                ColumnSchema(name: "tags", typeName: "VARCHAR[]", nullable: true),
            ],
            sourceKind: .csv
        )
    }

    private var source: DataSource {
        DataSource(
            url: URL(fileURLWithPath: "/tmp/O'Brien data.csv"),
            kind: .csv
        )
    }

    func testPageSQLQuotesEveryIdentifierAndLiteral() throws {
        var state = QueryState(
            source: source,
            parseOptions: CSVParseOptions(
                delimiter: ";",
                hasHeader: true,
                ignoreErrors: true,
                skipRows: 2,
                encoding: .utf8
            )
        )
        state.filters = [
            .equals(column: "first name", value: .text("O'Brien")),
            .isNull(column: "Grüße 😀"),
        ]
        state.globalSearch = "Müller"
        state.sorts = [QuerySort(columnName: "order", ascending: false)]

        let sql = try QueryBuilder().duckDBPageSQL(
            state: state,
            schema: schema,
            limit: 500,
            offset: 1000
        )

        XCTAssertTrue(sql.contains("read_csv_auto('/tmp/O''Brien data.csv'"), sql)
        XCTAssertTrue(sql.contains("delim = ';'"), sql)
        XCTAssertTrue(sql.contains("header = true"), sql)
        XCTAssertTrue(sql.contains("ignore_errors = true"), sql)
        XCTAssertTrue(sql.contains("skip = 2"), sql)
        XCTAssertTrue(sql.contains("\"order\""), sql)
        XCTAssertTrue(sql.contains("\"first name\""), sql)
        XCTAssertTrue(sql.contains("\"Grüße 😀\""), sql)
        XCTAssertTrue(sql.contains("'O''Brien'"), sql)
        XCTAssertTrue(sql.contains("'Müller'"), sql)
        XCTAssertTrue(sql.contains("IS NULL"), sql)
        XCTAssertTrue(sql.contains("CAST(\"payload\" AS VARCHAR) AS \"payload\""), sql)
        XCTAssertTrue(sql.contains("to_json(\"tags\") AS \"tags\""), sql)
        XCTAssertTrue(sql.contains("ORDER BY filtered.\"order\" DESC"), sql)
        XCTAssertTrue(sql.contains("LIMIT 500 OFFSET 1000"), sql)
    }

    func testCSVSampleSizeIsEmittedOnlyWhenRequested() throws {
        let builder = QueryBuilder()
        let sampled = try builder.duckDBSourceSQL(
            for: source,
            parseOptions: CSVParseOptions(),
            csvSampleSize: 2_048
        )
        XCTAssertTrue(sampled.contains("sample_size = 2048"), sampled)

        let unsampled = try builder.duckDBSourceSQL(
            for: source,
            parseOptions: CSVParseOptions()
        )
        XCTAssertFalse(unsampled.contains("sample_size"), unsampled)
    }

    func testCountSQLHasNoLimitAndRetainsFilters() throws {
        var state = QueryState(source: source)
        state.filters = [.contains(column: "first name", value: "it's me")]
        state.globalSearch = "search ' term"

        let sql = try QueryBuilder().duckDBCountSQL(state: state, schema: schema)

        XCTAssertTrue(sql.contains("SELECT COUNT(*)"), sql)
        XCTAssertFalse(sql.contains("LIMIT"), sql)
        XCTAssertTrue(sql.contains("instr(lower(CAST(\"first name\" AS VARCHAR)), lower('it''s me')) > 0"), sql)
        XCTAssertTrue(sql.contains("lower('search '' term')"), sql)
    }

    func testHiddenColumnsAreExcludedFromProjectionOnly() throws {
        var state = QueryState(source: source)
        state.hiddenColumns = ["first name", "payload"]

        let sql = try QueryBuilder().duckDBPageSQL(
            state: state,
            schema: schema,
            limit: 500,
            offset: 0
        )

        XCTAssertFalse(sql.contains("CAST(\"first name\" AS VARCHAR)"), sql)
        XCTAssertFalse(sql.contains("to_json(\"payload\")"), sql)
        XCTAssertTrue(sql.contains("CAST(\"order\" AS VARCHAR) AS \"order\""), sql)
        XCTAssertTrue(sql.contains("to_json(\"tags\") AS \"tags\""), sql)
    }

    func testUnknownColumnFails() {
        var state = QueryState(source: source)
        state.sorts = [QuerySort(columnName: "missing", ascending: true)]

        XCTAssertThrowsError(
            try QueryBuilder().duckDBPageSQL(state: state, schema: schema, limit: 500, offset: 0)
        ) { error in
            XCTAssertEqual(error as? QueryBuildError, .unknownColumn("missing"))
        }
    }

    func testAllColumnsHiddenFails() {
        var state = QueryState(source: source)
        state.hiddenColumns = Set(schema.columns.map(\.name))

        XCTAssertThrowsError(
            try QueryBuilder().duckDBPageSQL(state: state, schema: schema, limit: 500, offset: 0)
        ) { error in
            XCTAssertEqual(error as? QueryBuildError, .noVisibleColumns)
        }
    }

    func testInvalidPaginationFails() {
        let state = QueryState(source: source)
        XCTAssertThrowsError(
            try QueryBuilder().duckDBPageSQL(state: state, schema: schema, limit: 0, offset: 0)
        )
        XCTAssertThrowsError(
            try QueryBuilder().duckDBPageSQL(state: state, schema: schema, limit: 500, offset: -1)
        )
    }

    func testTSVUsesTabDelimiterByDefault() throws {
        let tsvSource = DataSource(
            url: URL(fileURLWithPath: "/tmp/data.tsv"),
            kind: .tsv
        )
        let tsvSchema = TableSchema(
            columns: [ColumnSchema(name: "value", typeName: "VARCHAR", nullable: true)],
            sourceKind: .tsv
        )
        let sql = try QueryBuilder().duckDBPageSQL(
            state: QueryState(source: tsvSource),
            schema: tsvSchema,
            limit: 500,
            offset: 0
        )
        XCTAssertTrue(sql.contains("delim = '\t'"), sql)
    }

    func testEncodingIsHandledBySourceConversionNotSQL() throws {
        let state = QueryState(
            source: source,
            parseOptions: CSVParseOptions(encoding: .latin1)
        )
        let sql = try QueryBuilder().duckDBPageSQL(
            state: state,
            schema: schema,
            limit: 500,
            offset: 0
        )
        XCTAssertFalse(sql.lowercased().contains("encoding"), sql)
    }

    func testPaginationIsAppliedBeforeDisplayFormatting() throws {
        let sql = try QueryBuilder().duckDBPageSQL(
            state: QueryState(source: source),
            schema: schema,
            limit: 500,
            offset: 1000
        )

        let pagedIndex = try XCTUnwrap(sql.range(of: "paged AS (")?.lowerBound)
        let nestedProjectionIndex = try XCTUnwrap(sql.range(of: "to_json(\"tags\")")?.lowerBound)
        XCTAssertLessThan(
            sql.distance(from: sql.startIndex, to: pagedIndex),
            sql.distance(from: sql.startIndex, to: nestedProjectionIndex)
        )
        XCTAssertTrue(sql.contains("LIMIT 500 OFFSET 1000\n)"))
        XCTAssertTrue(sql.contains("FROM paged"))
    }

    func testUnorderedParquetPagesUseFileRowNumberFastPath() throws {
        let parquetSource = DataSource(
            url: URL(fileURLWithPath: "/tmp/nested.parquet"),
            kind: .parquet
        )
        let parquetSchema = TableSchema(
            columns: [
                ColumnSchema(name: "id", typeName: "BIGINT", nullable: false),
                ColumnSchema(name: "address", typeName: "STRUCT(city VARCHAR)", nullable: true),
                ColumnSchema(name: "tags", typeName: "VARCHAR[]", nullable: true),
            ],
            sourceKind: .parquet
        )

        let sql = try QueryBuilder().duckDBPageSQL(
            state: QueryState(source: parquetSource),
            schema: parquetSchema,
            limit: 500,
            offset: 40_000
        )

        XCTAssertTrue(sql.contains("file_row_number = true"), sql)
        XCTAssertTrue(sql.contains("file_row_number >= 40000"), sql)
        XCTAssertTrue(sql.contains("file_row_number < 40500"), sql)
        XCTAssertTrue(sql.contains("ORDER BY file_row_number"), sql)
        XCTAssertFalse(sql.contains("OFFSET"), sql)
    }

    func testFilteredParquetFallsBackToGeneralPagedPath() throws {
        let parquetSource = DataSource(
            url: URL(fileURLWithPath: "/tmp/nested.parquet"),
            kind: .parquet
        )
        let parquetSchema = TableSchema(
            columns: [
                ColumnSchema(name: "id", typeName: "BIGINT", nullable: false),
                ColumnSchema(name: "address", typeName: "STRUCT(city VARCHAR)", nullable: true),
            ],
            sourceKind: .parquet
        )
        var state = QueryState(source: parquetSource)
        state.filters = [.equals(column: "id", value: .integer(42))]

        let sql = try QueryBuilder().duckDBPageSQL(
            state: state,
            schema: parquetSchema,
            limit: 500,
            offset: 500
        )

        XCTAssertFalse(sql.contains("file_row_number"), sql)
        XCTAssertTrue(sql.contains("paged AS ("), sql)
        XCTAssertTrue(sql.contains("LIMIT 500 OFFSET 500"), sql)
    }

    func testDuckDBTableRelationRequiresSelection() {
        let duckDBSource = DataSource(url: URL(fileURLWithPath: "/tmp/db.duckdb"), kind: .duckdb)
        XCTAssertThrowsError(
            try QueryBuilder().duckDBSourceSQL(for: duckDBSource, parseOptions: CSVParseOptions())
        ) { error in
            XCTAssertEqual(
                error as? QueryBuildError,
                .unsupportedOperation("Select a table or view first.")
            )
        }

        let selected = DataSource(
            url: URL(fileURLWithPath: "/tmp/db.duckdb"),
            kind: .duckdb,
            tableName: "order table",
            schemaName: "main"
        )
        XCTAssertEqual(
            try QueryBuilder().duckDBSourceSQL(for: selected, parseOptions: CSVParseOptions()),
            "\"order table\""
        )

        let customSchema = DataSource(
            url: URL(fileURLWithPath: "/tmp/db.duckdb"),
            kind: .duckdb,
            tableName: "events",
            schemaName: "analytics"
        )
        XCTAssertEqual(
            try QueryBuilder().duckDBSourceSQL(for: customSchema, parseOptions: CSVParseOptions()),
            "\"analytics\".\"events\""
        )
    }
}
