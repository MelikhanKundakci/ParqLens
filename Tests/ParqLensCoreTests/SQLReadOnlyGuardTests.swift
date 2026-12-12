import XCTest
@testable import ParqLensCore

final class SQLReadOnlyGuardTests: XCTestCase {
    func testAllowsScratchpadReadOnlyStatements() throws {
        for sql in [
            "SELECT 1",
            "WITH x AS (SELECT 1) SELECT * FROM x",
            "SUMMARIZE SELECT age FROM clean",
            "DESCRIBE clean",
            "EXPLAIN SELECT count(*) FROM clean",
            "SHOW TABLES",
        ] {
            XCTAssertNoThrow(try SQLReadOnlyGuard.validate(sql, mode: .scratchpad), sql)
        }
    }

    func testQueryOnlyModeRejectsMetadataStatements() {
        XCTAssertNoThrow(try SQLReadOnlyGuard.validate("SELECT 1", mode: .queryOnly))
        XCTAssertThrowsError(try SQLReadOnlyGuard.validate("SUMMARIZE SELECT age FROM clean", mode: .queryOnly))
        XCTAssertThrowsError(try SQLReadOnlyGuard.validate("EXPLAIN SELECT 1", mode: .queryOnly))
    }

    func testRejectsMutatingStatements() {
        for sql in [
            "INSERT INTO t VALUES (1)",
            "UPDATE t SET a = 1",
            "DELETE FROM t",
            "CREATE VIEW v AS SELECT 1",
            "DROP TABLE t",
            "ALTER TABLE t ADD COLUMN x INTEGER",
            "COPY (SELECT 1) TO '/tmp/x.csv'",
            "ATTACH 'x.db'",
            "PRAGMA table_info('t')",
            "SET threads = 1",
            "WITH x AS (SELECT 1) DELETE FROM t",
        ] {
            XCTAssertThrowsError(try SQLReadOnlyGuard.validate(sql), sql)
        }
    }

    func testRejectsMultipleStatements() {
        XCTAssertThrowsError(try SQLReadOnlyGuard.validate("SELECT 1; SELECT 2")) { error in
            XCTAssertEqual(error as? SQLGuardError, .multipleStatements)
        }
    }

    func testAllowsTrailingSemicolonAndComments() throws {
        XCTAssertNoThrow(try SQLReadOnlyGuard.validate("SELECT 1;"))
        XCTAssertNoThrow(try SQLReadOnlyGuard.validate("-- lead\nSELECT 1; -- tail"))
        XCTAssertNoThrow(try SQLReadOnlyGuard.validate("/* lead */ SELECT 1"))
    }

    func testIgnoresKeywordsInsideStringsAndQuotedIdentifiers() throws {
        XCTAssertNoThrow(try SQLReadOnlyGuard.validate("SELECT 'DROP TABLE t; DELETE' FROM clean"))
        XCTAssertNoThrow(try SQLReadOnlyGuard.validate("SELECT \"delete\" FROM clean"))
    }

    func testEmptyStatementRejected() {
        XCTAssertThrowsError(try SQLReadOnlyGuard.validate("   -- only a comment"))
        XCTAssertThrowsError(try SQLReadOnlyGuard.validate(""))
    }

    func testFirstKeyword() {
        XCTAssertEqual(SQLReadOnlyGuard.firstKeyword("  -- c\nSELECT 1"), "SELECT")
        XCTAssertEqual(SQLReadOnlyGuard.firstKeyword("/* c */ WITH x AS (SELECT 1) SELECT * FROM x"), "WITH")
    }
}
