import XCTest
@testable import ParqLensCore

final class FrequencyProfileTests: XCTestCase {
    func testFrequencyIncludesNullBucketAndPercentages() async throws {
        let nestedSource = try Fixtures.source("nested.parquet")
        let engine = try DuckDBActor()
        let schema = try await engine.schema(for: nestedSource, parseOptions: CSVParseOptions())
        let state = QueryState(source: nestedSource)

        let entries = try await engine.frequency(
            state: state,
            schema: schema,
            columnName: "name",
            limit: 1_000
        )

        XCTAssertEqual(entries.first?.value, nil, "NULL should be the largest bucket")
        XCTAssertTrue(entries.contains { $0.isNull })
        let nullCount = entries.first { $0.isNull }?.count ?? 0
        XCTAssertGreaterThan(nullCount, 0)
        XCTAssertGreaterThan(entries.first?.percentage ?? 0, 0)
    }

    func testFrequencyOnTextColumnAndFilterUndo() async throws {
        let source = try Fixtures.source("clean.csv")
        let engine = try DuckDBActor()
        let schema = try await engine.schema(for: source, parseOptions: CSVParseOptions())
        var pipeline = QueryPipeline(state: QueryState(source: source))

        let entries = try await engine.frequency(
            state: pipeline.state,
            schema: schema,
            columnName: "active",
            limit: 1_000
        )
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries.reduce(Int64(0)) { $0 + $1.count }, 10_000)
        XCTAssertEqual(entries.reduce(0.0) { $0 + $1.percentage }, 100.0, accuracy: 0.2)
        let trueEntry = try XCTUnwrap(entries.first { $0.value == "true" })

        pipeline.addFilter(trueEntry.filterPredicate(column: "active"))
        let filtered = try await engine.filteredRowCount(state: pipeline.state, schema: schema)
        XCTAssertEqual(filtered, UInt64(trueEntry.count))

        XCTAssertTrue(pipeline.undo())
        let unfiltered = try await engine.filteredRowCount(state: pipeline.state, schema: schema)
        XCTAssertEqual(unfiltered, 10_000)
    }

    func testNumericFrequencyFilterUsesDisplayEquality() async throws {
        let source = try Fixtures.source("clean.csv")
        let engine = try DuckDBActor()
        let schema = try await engine.schema(for: source, parseOptions: CSVParseOptions())
        let entries = try await engine.frequency(
            state: QueryState(source: source),
            schema: schema,
            columnName: "age",
            limit: 1_000
        )
        let age18 = try XCTUnwrap(entries.first { $0.value == "18" })

        var pipeline = QueryPipeline(state: QueryState(source: source))
        pipeline.addFilter(age18.filterPredicate(column: "age"))
        let count = try await engine.filteredRowCount(state: pipeline.state, schema: schema)
        XCTAssertEqual(count, UInt64(age18.count))
    }

    func testProfileNumericColumnHasStatsAndTwentyBins() async throws {
        let source = try Fixtures.source("clean.csv")
        let engine = try DuckDBActor()
        let schema = try await engine.schema(for: source, parseOptions: CSVParseOptions())

        let profile = try await engine.profile(
            state: QueryState(source: source),
            schema: schema,
            columnName: "age"
        )

        XCTAssertEqual(profile.totalRows, 10_000)
        XCTAssertEqual(profile.nonNullCount, 10_000)
        XCTAssertEqual(profile.nullPercentage, 0, accuracy: 0.0001)
        XCTAssertEqual(profile.minText, "18")
        XCTAssertEqual(profile.maxText, "82")
        XCTAssertNotNil(profile.meanText)
        XCTAssertNotNil(profile.medianText)
        XCTAssertNotNil(profile.p25Text)
        XCTAssertNotNil(profile.p75Text)
        XCTAssertGreaterThan(profile.approxDistinct ?? 0, 0)
        XCTAssertEqual(profile.histogram.count, 20)
        XCTAssertEqual(profile.histogram.reduce(Int64(0)) { $0 + $1.count }, 10_000)
        XCTAssertGreaterThan(profile.durationMilliseconds, 0)
    }

    func testProfileNullsHistogramAndCategoricalStats() async throws {
        let source = try Fixtures.source("nested.parquet")
        let engine = try DuckDBActor()
        let schema = try await engine.schema(for: source, parseOptions: CSVParseOptions())

        let price = try await engine.profile(
            state: QueryState(source: source),
            schema: schema,
            columnName: "price"
        )
        XCTAssertEqual(price.totalRows, 50_000)
        XCTAssertLessThan(price.nonNullCount, 50_000)
        XCTAssertGreaterThan(price.nullPercentage, 0)
        XCTAssertEqual(price.minText, "5.00")
        XCTAssertEqual(price.maxText, "104.99")
        XCTAssertEqual(price.histogram.count, 20)
        XCTAssertEqual(
            price.histogram.reduce(Int64(0)) { $0 + $1.count },
            price.nonNullCount
        )

        let name = try await engine.profile(
            state: QueryState(source: source),
            schema: schema,
            columnName: "name"
        )
        XCTAssertEqual(name.topValues.count, 5)
        XCTAssertNotNil(name.minStringLength)
        XCTAssertNotNil(name.maxStringLength)
        XCTAssertTrue(name.histogram.isEmpty)

        let created = try await engine.profile(
            state: QueryState(source: source),
            schema: schema,
            columnName: "created_at"
        )
        XCTAssertEqual(
            created.histogram.reduce(Int64(0)) { $0 + $1.count },
            created.nonNullCount
        )
        XCTAssertNotNil(created.minText)
        XCTAssertNotNil(created.maxText)
    }

    func testProfileRespectsActiveFilters() async throws {
        let source = try Fixtures.source("clean.csv")
        let engine = try DuckDBActor()
        let schema = try await engine.schema(for: source, parseOptions: CSVParseOptions())
        let state = QueryState(
            source: source,
            filters: [.range(column: "age", lower: .integer(50), upper: nil)]
        )

        let filteredCount = try await engine.filteredRowCount(state: state, schema: schema)
        let profile = try await engine.profile(
            state: state,
            schema: schema,
            columnName: "age"
        )

        XCTAssertEqual(profile.totalRows, Int64(filteredCount))
        XCTAssertLessThan(profile.totalRows, 10_000)
        XCTAssertEqual(profile.minText, "50")
    }

    func testSqliteProfileIsExplicitlyUnsupported() async throws {
        let url = try Fixtures.url("sample.sqlite")
        let engine = try SQLiteSourceActor(url: url)
        let source = try Fixtures.source("sample.sqlite")
        let schema = try await engine.schema(for: source, parseOptions: CSVParseOptions())

        do {
            _ = try await engine.profile(
                state: QueryState(source: source),
                schema: schema,
                columnName: "name"
            )
            XCTFail("Expected unsupported profile error")
        } catch let error as EngineError {
            XCTAssertEqual(error.category, .unsupported)
        }
    }
}
