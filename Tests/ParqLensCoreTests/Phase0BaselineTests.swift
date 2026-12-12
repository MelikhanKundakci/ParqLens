import XCTest
@testable import ParqLensCore

final class Phase0BaselineTests: XCTestCase {
    func testCoreInfoIsPresent() {
        XCTAssertEqual(ParqLensCoreInfo.version, "1.0.0")
    }

    func testDataSourceDetection() {
        let expectations: [(String, DataSourceKind?)] = [
            ("/tmp/data.csv", .csv),
            ("/tmp/data.tsv", .tsv),
            ("/tmp/data.jsonl", .jsonl),
            ("/tmp/data.ndjson", .jsonl),
            ("/tmp/data.parquet", .parquet),
            ("/tmp/data.sqlite", .sqlite),
            ("/tmp/data.db", .sqlite),
            ("/tmp/data.duckdb", .duckdb),
            ("/tmp/data.txt", nil),
            ("/tmp/DATA.CSV", .csv),
        ]

        for (path, expected) in expectations {
            XCTAssertEqual(DataSourceKind.detect(from: URL(fileURLWithPath: path)), expected, path)
        }
    }

    func testFixturesExist() throws {
        let fixturesURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures", isDirectory: true)

        let names = [
            "clean.csv", "messy_german.csv", "nested.parquet", "events.jsonl",
            "sample.sqlite", "sample.duckdb",
        ]
        for name in names {
            let url = fixturesURL.appendingPathComponent(name)
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "Missing fixture: \(name)")
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
            XCTAssertGreaterThan(size, 0, "Empty fixture: \(name)")
        }
    }
}
