import XCTest
@testable import ParqLensCore

final class ScratchpadTests: XCTestCase {
    func testSanitizedAliasesAndDuplicates() throws {
        let clean = try Fixtures.source("clean.csv")
        let nested = try Fixtures.source("nested.parquet")
        let sqlite = try Fixtures.source("sample.sqlite")

        let candidates = [
            ScratchpadViewCandidate(displayName: "clean.csv", source: clean, parseOptions: CSVParseOptions()),
            ScratchpadViewCandidate(displayName: "clean.parquet", source: nested, parseOptions: CSVParseOptions()),
            ScratchpadViewCandidate(displayName: "Straße 2026.csv", source: clean, parseOptions: CSVParseOptions()),
            ScratchpadViewCandidate(displayName: "order.csv", source: clean, parseOptions: CSVParseOptions()),
            ScratchpadViewCandidate(displayName: "123.csv", source: clean, parseOptions: CSVParseOptions()),
            ScratchpadViewCandidate(displayName: "sample.sqlite", source: sqlite, parseOptions: CSVParseOptions()),
        ]

        let registrations = ScratchpadViewNaming.makeRegistrations(candidates: candidates)
        XCTAssertEqual(
            registrations.map(\.alias),
            ["clean", "clean_2", "strasse_2026", "v_order", "v_123", "sample"]
        )
        XCTAssertEqual(Set(registrations.map(\.alias)).count, registrations.count)
    }

    func testRegisterViewsAndCrossFileJoinPaging() async throws {
        let session = try await Task.detached {
            try ScratchpadSession()
        }.value

        let clean = try Fixtures.source("clean.csv")
        let nested = try Fixtures.source("nested.parquet")
        let registrations = ScratchpadViewNaming.makeRegistrations(candidates: [
            ScratchpadViewCandidate(displayName: "clean.csv", source: clean, parseOptions: CSVParseOptions()),
            ScratchpadViewCandidate(displayName: "nested.parquet", source: nested, parseOptions: CSVParseOptions()),
        ])
        try await session.registerViews(registrations)

        let sql = """
        SELECT c.id, c.name, n.price
        FROM clean c
        JOIN nested n ON c.id = n.id
        WHERE c.id <= 100
        ORDER BY c.id
        """
        let descriptor = try await session.prepare(sql, generation: 1)
        XCTAssertEqual(descriptor.kind, .tabular)
        XCTAssertEqual(descriptor.totalRowCount, 100)
        XCTAssertEqual(descriptor.schema.columns.map(\.name), ["id", "name", "price"])

        let firstPage = try await session.fetchPage(
            sql: descriptor.normalizedSQL,
            schema: descriptor.schema,
            limit: 50,
            offset: 0,
            generation: 2
        )
        XCTAssertEqual(firstPage.rows.count, 50)
        XCTAssertEqual(firstPage.rows.first?.cells.first, .text("1"))
        XCTAssertEqual(firstPage.rows.first?.cells.last, .null)
        XCTAssertEqual(firstPage.rows[1].cells.last, .text("5.01"))

        let secondPage = try await session.fetchPage(
            sql: descriptor.normalizedSQL,
            schema: descriptor.schema,
            limit: 50,
            offset: 50,
            generation: 3
        )
        XCTAssertEqual(secondPage.rows.count, 50)
        XCTAssertEqual(secondPage.rows.first?.cells.first, .text("51"))
    }

    func testReadOnlyGuardRejectsMutatingScratchpadSQL() async throws {
        let session = try await Task.detached {
            try ScratchpadSession()
        }.value
        let clean = try Fixtures.source("clean.csv")
        try await session.registerViews(
            ScratchpadViewNaming.makeRegistrations(candidates: [
                ScratchpadViewCandidate(displayName: "clean.csv", source: clean, parseOptions: CSVParseOptions()),
            ])
        )

        await assertRejected(session: session, sql: "DELETE FROM clean")
        await assertRejected(session: session, sql: "COPY clean TO '/tmp/leak.csv'")
        await assertRejected(session: session, sql: "SELECT 1; SELECT 2")
        await assertRejected(session: session, sql: "CREATE VIEW v AS SELECT * FROM clean")
    }

    func testMetadataStatementsMaterialize() async throws {
        let session = try await Task.detached {
            try ScratchpadSession()
        }.value
        let clean = try Fixtures.source("clean.csv")
        let nested = try Fixtures.source("nested.parquet")
        try await session.registerViews(
            ScratchpadViewNaming.makeRegistrations(candidates: [
                ScratchpadViewCandidate(displayName: "clean.csv", source: clean, parseOptions: CSVParseOptions()),
                ScratchpadViewCandidate(displayName: "nested.parquet", source: nested, parseOptions: CSVParseOptions()),
            ])
        )

        let summarize = try await session.prepare(
            "SUMMARIZE SELECT price FROM nested",
            generation: 4
        )
        XCTAssertEqual(summarize.kind, .materialized)
        XCTAssertGreaterThan(summarize.totalRowCount, 0)
        XCTAssertEqual(summarize.materializedRows.count, Int(summarize.totalRowCount))
        XCTAssertTrue(summarize.schema.columns.map(\.name).contains("null_percentage"))

        let show = try await session.prepare("SHOW TABLES", generation: 5)
        XCTAssertEqual(show.kind, .materialized)
        let flatValues = show.materializedRows.flatMap { $0.cells.map(\.displayText) }
        XCTAssertTrue(flatValues.contains("clean"))
        XCTAssertTrue(flatValues.contains("nested"))

        let describe = try await session.prepare("DESCRIBE clean", generation: 6)
        XCTAssertEqual(describe.kind, .materialized)
        XCTAssertGreaterThan(describe.totalRowCount, 0)

        let explain = try await session.prepare("EXPLAIN SELECT count(*) FROM clean", generation: 7)
        XCTAssertEqual(explain.kind, .materialized)
        XCTAssertGreaterThan(explain.totalRowCount, 0)
    }

    func testReregisteringViewsDropsStaleAliases() async throws {
        let session = try await Task.detached {
            try ScratchpadSession()
        }.value
        let clean = try Fixtures.source("clean.csv")
        let nested = try Fixtures.source("nested.parquet")

        let both = ScratchpadViewNaming.makeRegistrations(candidates: [
            ScratchpadViewCandidate(displayName: "clean.csv", source: clean, parseOptions: CSVParseOptions()),
            ScratchpadViewCandidate(displayName: "nested.parquet", source: nested, parseOptions: CSVParseOptions()),
        ])
        try await session.registerViews(both)

        let onlyClean = ScratchpadViewNaming.makeRegistrations(candidates: [
            ScratchpadViewCandidate(displayName: "clean.csv", source: clean, parseOptions: CSVParseOptions()),
        ])
        try await session.registerViews(onlyClean)

        do {
            _ = try await session.prepare("SELECT * FROM nested", generation: 8)
            XCTFail("Expected the stale nested view to be dropped")
        } catch {
            XCTAssertTrue(error is EngineError)
        }
    }

    private func assertRejected(session: ScratchpadSession, sql: String) async {
        do {
            _ = try await session.prepare(sql, generation: 9)
            XCTFail("Expected rejection for: \(sql)")
        } catch is SQLGuardError {
            return
        } catch {
            // EngineError is also acceptable for statement-level rejection.
            return
        }
    }
}
