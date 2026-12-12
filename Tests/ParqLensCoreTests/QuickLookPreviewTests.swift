import XCTest
@testable import ParqLensCore

final class QuickLookPreviewTests: XCTestCase {
    func testParquetPreviewUsesCapsLimitAndNestedBadges() async throws {
        let url = try Fixtures.url("nested.parquet")
        let preview = try await QuickLookPreviewBuilder.build(for: url)

        XCTAssertEqual(preview.formatName, "Parquet")
        XCTAssertFalse(preview.usedFallback)
        XCTAssertEqual(preview.previewRowCount, QuickLookPreview.previewRowLimit)
        XCTAssertEqual(preview.rows.count, 50)
        XCTAssertEqual(preview.totalRowCount, 50_000)
        XCTAssertTrue(preview.columns.map(\.name).contains("address"))
        XCTAssertTrue(preview.columns.map(\.name).contains("tags"))

        XCTAssertEqual(preview.threadSetting, "1")
        XCTAssertNotNil(preview.memoryLimitSetting)
        XCTAssertFalse(preview.memoryLimitSetting?.contains("GiB") ?? true)
        XCTAssertEqual(QuickLookPreview.memoryLimitRequested, "64MB")

        XCTAssertTrue(preview.html.contains("prefers-color-scheme"))
        XCTAssertTrue(preview.html.contains("LIMIT 50"))
        XCTAssertTrue(preview.html.contains("class=\"null\">NULL"))
        XCTAssertTrue(
            preview.html.contains("keys") || preview.html.contains("items"),
            "Expected compact nested badges"
        )
    }

    func testMessyCSVPreviewDetectsDelimiterAndRecoversRows() async throws {
        let url = try Fixtures.url("messy_german.csv")
        let preview = try await QuickLookPreviewBuilder.build(for: url)

        XCTAssertEqual(preview.formatName, "CSV")
        XCTAssertFalse(preview.usedFallback)
        XCTAssertEqual(preview.previewRowCount, 50)
        XCTAssertEqual(preview.totalRowCount, 249)
        XCTAssertGreaterThan(preview.columns.count, 5)
        XCTAssertTrue(preview.html.contains("Straße") || preview.html.contains("Größe"))
        XCTAssertTrue(preview.html.contains("Müller") || preview.html.contains("Jürgen"))
        XCTAssertTrue(preview.html.contains("prefers-color-scheme"))
        XCTAssertEqual(preview.threadSetting, "1")
    }

    func testJSONLPreviewIsLimitedToFiftyRows() async throws {
        let url = try Fixtures.url("events.jsonl")
        let preview = try await QuickLookPreviewBuilder.build(for: url)

        XCTAssertEqual(preview.formatName, "JSONL")
        XCTAssertFalse(preview.usedFallback)
        XCTAssertEqual(preview.previewRowCount, 50)
        XCTAssertEqual(preview.totalRowCount, 5_000)
        XCTAssertTrue(preview.columns.map(\.name).contains("event_id"))
        XCTAssertTrue(preview.html.contains("50 of"))
        XCTAssertTrue(preview.html.contains("rows shown"))
        XCTAssertEqual(preview.threadSetting, "1")
    }

    func testSQLitePreviewShowsAuthorsAndFiftyRows() async throws {
        let url = try Fixtures.url("sample.sqlite")
        let preview = try await QuickLookPreviewBuilder.build(for: url)

        XCTAssertEqual(preview.formatName, "SQLite")
        XCTAssertFalse(preview.usedFallback)
        XCTAssertEqual(preview.previewRowCount, 50)
        XCTAssertEqual(preview.totalRowCount, 150)
        XCTAssertEqual(
            preview.columns.map(\.name),
            ["id", "name", "country", "born_year"]
        )
        XCTAssertNotNil(preview.rows.first)
        XCTAssertTrue(preview.html.contains("authors"))
        XCTAssertTrue(preview.html.contains("LIMIT 50"))
    }

    func testDuckDBPreviewUsesCapsAndTableViewCatalog() async throws {
        let url = try Fixtures.url("sample.duckdb")
        let preview = try await QuickLookPreviewBuilder.build(for: url)

        XCTAssertEqual(preview.formatName, "DuckDB")
        XCTAssertFalse(preview.usedFallback)
        XCTAssertEqual(preview.previewRowCount, 50)
        XCTAssertEqual(preview.totalRowCount, 120)
        XCTAssertEqual(
            preview.columns.map(\.name),
            ["id", "team_id", "name", "salary", "active"]
        )
        XCTAssertEqual(preview.threadSetting, "1")
        XCTAssertNotNil(preview.memoryLimitSetting)
        XCTAssertTrue(preview.html.contains("employees"))
        XCTAssertTrue(preview.html.contains("prefers-color-scheme"))
    }

    func testFallbackHTMLIsSelfContainedAndDarkModeReady() {
        let preview = QuickLookPreviewBuilder.fallback(
            for: URL(fileURLWithPath: "/tmp/huge.parquet"),
            reason: "Preview exceeded the 2 second limit."
        )
        XCTAssertTrue(preview.usedFallback)
        XCTAssertEqual(preview.previewRowCount, 0)
        XCTAssertTrue(preview.html.contains("prefers-color-scheme"))
        XCTAssertTrue(preview.html.contains("2 second limit"))
        XCTAssertTrue(preview.html.contains("ParqLens"))
    }

    func testLargeCSVSkipsExactCountAndStillRendersPreview() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ParqLensHugeCSV-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let url = directory.appendingPathComponent("large.csv")
        var csv = "id,category,note\n"
        for index in 1...200 {
            csv += "\(index),cat_\(index % 5),\"quoted, note \(index)\"\n"
        }
        try csv.write(to: url, atomically: true, encoding: .utf8)

        let preview = try await QuickLookPreviewBuilder.build(
            for: url,
            largeCSVCountThreshold: 1
        )
        XCTAssertFalse(preview.usedFallback)
        XCTAssertEqual(preview.previewRowCount, 50)
        XCTAssertNil(preview.totalRowCount)
        XCTAssertNotNil(preview.rowCountNote)
        XCTAssertTrue(preview.rowCountNote?.contains("exact row count skipped") ?? false)
        XCTAssertTrue(preview.html.contains("exact row count skipped"))
        XCTAssertEqual(preview.threadSetting, "1")
        XCTAssertNotNil(preview.memoryLimitSetting)
    }

    func testWideCSVPreviewCapsColumnsAtForty() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ParqLensWideCSV-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let url = directory.appendingPathComponent("wide.csv")
        let columns = (0..<50).map { "column_\($0)" }
        var csv = columns.joined(separator: ",") + "\n"
        for row in 0..<3 {
            csv += columns.map { "\($0)_\(row)" }.joined(separator: ",") + "\n"
        }
        try csv.write(to: url, atomically: true, encoding: .utf8)

        let preview = try await QuickLookPreviewBuilder.build(for: url)
        XCTAssertFalse(preview.usedFallback)
        XCTAssertEqual(preview.columns.count, 50)
        XCTAssertEqual(preview.previewColumnCount, 40)
        XCTAssertTrue(preview.isColumnLimited)
        XCTAssertTrue(preview.html.contains("Preview: first 40 of 50 columns"))
        XCTAssertTrue(preview.html.contains("Schema · 50 columns"))
        XCTAssertEqual(preview.previewRowCount, 3)
    }
}
