import XCTest
@testable import ParqLensCore

final class ScrollPerformanceTests: XCTestCase {
    func testNestedParquetOffset40000PageLatency() async throws {
        let source = try Fixtures.source("nested.parquet")
        let engine = try DuckDBActor()
        let options = CSVParseOptions()
        let schema = try await engine.schema(for: source, parseOptions: options)
        let state = QueryState(source: source, parseOptions: options)
        let sql = try QueryBuilder().duckDBPageSQL(
            state: state,
            schema: schema,
            limit: 500,
            offset: 40_000
        )

        // Warm the parquet metadata/reader before measuring the target page.
        _ = try await engine.fetchPage(
            state: state,
            schema: schema,
            limit: 500,
            offset: 0,
            generation: 0
        )

        let page = try await engine.fetchPage(
            state: state,
            schema: schema,
            limit: 500,
            offset: 40_000,
            generation: 1
        )

        print(
            """
            [SCROLL-PERF] OFFSET 40000 SQL:
            \(sql)
            [SCROLL-PERF] query=\(String(format: "%.1f", page.queryMilliseconds)) ms \
            extraction=\(String(format: "%.1f", page.extractionMilliseconds)) ms \
            total=\(String(format: "%.1f", page.durationMilliseconds)) ms rows=\(page.rows.count)
            """
        )

        XCTAssertTrue(sql.contains("file_row_number = true"))
        XCTAssertEqual(page.rows.count, 500)
        XCTAssertEqual(page.rows.first?.cells.first, .text("40001"))
        XCTAssertLessThan(
            page.durationMilliseconds,
            1_000,
            "A single far-offset page must not take seconds"
        )
    }
}
