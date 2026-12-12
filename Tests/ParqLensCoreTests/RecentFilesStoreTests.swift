import XCTest
@testable import ParqLensCore

final class RecentFilesStoreTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var directory: URL!
    private var key: String!

    override func setUpWithError() throws {
        suiteName = "ParqLensRecentTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
        key = "recent-\(UUID().uuidString)"
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ParqLensRecent-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeFile(_ name: String) throws -> URL {
        let url = directory.appendingPathComponent(name)
        try Data("x".utf8).write(to: url)
        return url
    }

    @MainActor
    func testRecordsDeduplicatesAndPersists() throws {
        let store = RecentFilesStore(defaults: defaults, key: key, maxCount: 3)
        let a = try makeFile("a.csv")
        let b = try makeFile("b.parquet")
        let c = try makeFile("c.jsonl")

        _ = store.record(a, at: Date(timeIntervalSince1970: 1))
        _ = store.record(b, at: Date(timeIntervalSince1970: 2))
        _ = store.record(a, at: Date(timeIntervalSince1970: 3))

        let loaded = store.load()
        XCTAssertEqual(loaded.map(\.url.lastPathComponent), ["a.csv", "b.parquet"])
        XCTAssertEqual(loaded.first?.lastOpened, Date(timeIntervalSince1970: 3))

        let reloaded = RecentFilesStore(defaults: defaults, key: key, maxCount: 3).load()
        XCTAssertEqual(reloaded.map(\.url.lastPathComponent), ["a.csv", "b.parquet"])

        _ = store.record(c, at: Date(timeIntervalSince1970: 4))
        XCTAssertEqual(store.load().count, 3)
    }

    @MainActor
    func testPrunesMissingAndCapsCount() throws {
        let store = RecentFilesStore(defaults: defaults, key: key, maxCount: 2)
        let a = try makeFile("a.csv")
        let b = try makeFile("b.csv")
        let c = try makeFile("c.csv")

        _ = store.record(a, at: Date(timeIntervalSince1970: 1))
        _ = store.record(b, at: Date(timeIntervalSince1970: 2))
        _ = store.record(c, at: Date(timeIntervalSince1970: 3))
        XCTAssertEqual(store.load().map(\.url.lastPathComponent), ["c.csv", "b.csv"])

        try FileManager.default.removeItem(at: c)
        XCTAssertEqual(store.load().map(\.url.lastPathComponent), ["b.csv"])
    }

    @MainActor
    func testClear() throws {
        let store = RecentFilesStore(defaults: defaults, key: key)
        _ = store.record(try makeFile("a.csv"))
        XCTAssertFalse(store.load().isEmpty)
        store.clear()
        XCTAssertTrue(store.load().isEmpty)
    }
}
