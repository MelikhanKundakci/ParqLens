import XCTest
@testable import ParqLensCore

final class QueryEscapingTests: XCTestCase {
    func testIdentifiersAreQuoted() {
        let cases: [(String, String)] = [
            ("plain", "\"plain\""),
            ("first name", "\"first name\""),
            ("he\"llo", "\"he\"\"llo\""),
            ("Größe", "\"Größe\""),
            ("emoji 😀", "\"emoji 😀\""),
            ("order", "\"order\""),
            ("group", "\"group\""),
            ("select", "\"select\""),
            ("from", "\"from\""),
            ("where", "\"where\""),
            ("table", "\"table\""),
            ("user", "\"user\""),
            ("index", "\"index\""),
        ]

        for (input, expected) in cases {
            XCTAssertEqual(SQLIdentifier(input).quoted, expected, input)
        }
    }

    func testIdentifierWithMultipleQuotes() {
        XCTAssertEqual(
            SQLIdentifier("a\"b\"c").quoted,
            "\"a\"\"b\"\"c\""
        )
    }

    func testTextLiteralsAreQuoted() {
        XCTAssertEqual(SQLLiteral.text("O'Brien").sql, "'O''Brien'")
        XCTAssertEqual(SQLLiteral.text("it's").sql, "'it''s'")
        XCTAssertEqual(SQLLiteral.text("Größe 😀").sql, "'Größe 😀'")
        XCTAssertEqual(SQLLiteral.text("line one\nline two").sql, "'line one\nline two'")
        XCTAssertEqual(SQLLiteral.text("").sql, "''")
    }

    func testNonTextLiterals() {
        XCTAssertEqual(SQLLiteral.integer(42).sql, "42")
        XCTAssertEqual(SQLLiteral.floatingPoint(19.99).sql, "19.99")
        XCTAssertEqual(SQLLiteral.boolean(true).sql, "TRUE")
        XCTAssertEqual(SQLLiteral.boolean(false).sql, "FALSE")
        XCTAssertEqual(SQLLiteral.null.sql, "NULL")
    }

    func testFilePathsAreEscaped() {
        let url = URL(fileURLWithPath: "/tmp/O'Brien data.csv")
        XCTAssertEqual(SQLLiteral.path(url).sql, "'/tmp/O''Brien data.csv'")
    }
}
