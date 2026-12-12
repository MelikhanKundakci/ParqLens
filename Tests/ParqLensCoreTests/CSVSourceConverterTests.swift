import XCTest
@testable import ParqLensCore

final class CSVSourceConverterTests: XCTestCase {
    func testLatin1CSVBecomesUTF8AndIsReadableByDuckDB() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ParqLensTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let latin1URL = directory.appendingPathComponent("latin1.csv")
        let originalText = "name,city\nMüller,Köln\n"
        let latin1Data = try XCTUnwrap(originalText.data(using: .isoLatin1))
        try latin1Data.write(to: latin1URL)

        let convertedURL = try CSVSourceConverter.makeUTF8Copy(of: latin1URL)
        XCTAssertEqual(
            String(decoding: try Data(contentsOf: convertedURL), as: UTF8.self),
            originalText
        )

        let source = DataSource(url: convertedURL, kind: .csv)
        let engine = try DuckDBActor()
        let options = CSVParseOptions(delimiter: ",", encoding: .utf8)
        let schema = try await engine.schema(for: source, parseOptions: options)
        XCTAssertEqual(schema.columns.map(\.name), ["name", "city"])

        let page = try await engine.fetchPage(
            state: QueryState(source: source, parseOptions: options),
            schema: schema,
            limit: 10,
            offset: 0,
            generation: 31
        )
        XCTAssertEqual(page.rows.first?.cells, [.text("Müller"), .text("Köln")])
    }
}
