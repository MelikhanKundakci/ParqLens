import XCTest
@testable import ParqLensCore

@MainActor
final class ChunkedRowCacheTests: XCTestCase {
    private actor Counter {
        private var pages: [Int] = []

        func record(_ pageIndex: Int) {
            pages.append(pageIndex)
        }

        func snapshot() -> [Int] {
            pages
        }
    }

    private func makeCache(
        generation: UInt64 = 1,
        pageGeneration: UInt64? = nil,
        delayNanoseconds: UInt64 = 0
    ) -> (ChunkedRowCache, Counter) {
        let counter = Counter()
        let returnedGeneration = pageGeneration ?? generation
        let cache = ChunkedRowCache(generation: generation) { pageIndex, offset, limit in
            await counter.record(pageIndex)
            if delayNanoseconds > 0 {
                try await Task.sleep(nanoseconds: delayNanoseconds)
            }
            let rows = (0..<limit).map { localIndex in
                GridRow(cells: [.text(String(offset + localIndex))])
            }
            return RowPage(
                generation: returnedGeneration,
                offset: offset,
                rows: rows,
                durationMilliseconds: 1
            )
        }
        return (cache, counter)
    }

    func testLoadsPagesOfFiveHundredRows() async {
        let (cache, counter) = makeCache()

        let page = await cache.loadPage(0, totalRowCount: 100_000)

        XCTAssertEqual(page?.rows.count, ChunkedRowCache.pageSize)
        XCTAssertEqual(page?.rows.first?.cells.first, .text("0"))
        XCTAssertEqual(page?.rows.last?.cells.first, .text("499"))
        XCTAssertEqual(page?.generation, 1)
        XCTAssertEqual(cache.cachedPageIndices, [0])

        let calls = await counter.snapshot()
        XCTAssertEqual(calls, [0])
    }

    func testPageRowLookup() async {
        let (cache, _) = makeCache()
        _ = await cache.loadPage(1, totalRowCount: 100_000)

        XCTAssertEqual(cache.row(at: 500)?.cells.first, .text("500"))
        XCTAssertEqual(cache.row(at: 999)?.cells.first, .text("999"))
        XCTAssertNil(cache.row(at: 1000))
    }

    func testLatestWinsRapidScrollNeverFetchesIntermediatePages() async {
        let (cache, counter) = makeCache()

        // Same main-actor turn: the grid overwrites the desired viewport for
        // every transient page during a fling before the fetch loop can start.
        for pageIndex in 0...80 {
            cache.updateViewport(
                visiblePageIndices: [pageIndex],
                totalRowCount: 100_000,
                allowPrefetch: false
            )
        }

        let start = DispatchTime.now().uptimeNanoseconds
        await cache.waitForPendingLoads()
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
        let calls = await counter.snapshot()

        print("[SCROLL-PERF] rapid burst 0...80 -> fetched pages \(calls), elapsed \(String(format: "%.1f", elapsed)) ms")
        XCTAssertEqual(calls, [80])
        XCTAssertEqual(cache.cachedPageIndices, [80])
        XCTAssertNotNil(cache.page(at: 80))
        XCTAssertLessThan(elapsed, 500)
    }

    func testViewportChangeDuringInFlightLoadDropsIntermediatePages() async throws {
        let (cache, counter) = makeCache(delayNanoseconds: 80_000_000)

        cache.updateViewport(
            visiblePageIndices: [0],
            totalRowCount: 100_000,
            allowPrefetch: false
        )

        for _ in 0..<100 {
            if await counter.snapshot().contains(0) { break }
            try? await Task.sleep(nanoseconds: 2_000_000)
        }

        cache.updateViewport(
            visiblePageIndices: [80],
            totalRowCount: 100_000,
            allowPrefetch: false
        )
        await cache.waitForPendingLoads()

        let calls = await counter.snapshot()
        print("[SCROLL-PERF] in-flight page 0 + jump to 80 -> fetched pages \(calls)")
        XCTAssertEqual(calls, [0, 80])
        XCTAssertNotNil(cache.page(at: 80))
    }

    func testLRUEvictsOldestPagesAfterTwenty() async {
        let (cache, _) = makeCache()

        for pageIndex in 0..<25 {
            _ = await cache.loadPage(pageIndex, totalRowCount: 100_000)
        }

        XCTAssertEqual(cache.cachedPageIndices.count, ChunkedRowCache.maxPages)
        XCTAssertFalse(cache.cachedPageIndices.contains(0))
        XCTAssertFalse(cache.cachedPageIndices.contains(4))
        XCTAssertTrue(cache.cachedPageIndices.contains(5))
        XCTAssertTrue(cache.cachedPageIndices.contains(24))
    }

    func testPrefetchesNeighborsOnlyAfterVisiblePageLoads() async {
        let (cache, _) = makeCache()

        _ = await cache.loadPage(5, totalRowCount: 100_000, prefetchNeighbors: true)

        XCTAssertTrue(cache.cachedPageIndices.isSuperset(of: [4, 5, 6]))
    }

    func testStalePageGenerationIsDiscarded() async {
        let (cache, _) = makeCache(generation: 2, pageGeneration: 1)

        let page = await cache.loadPage(0, totalRowCount: 100_000)

        XCTAssertNil(page)
        XCTAssertTrue(cache.cachedPageIndices.isEmpty)
    }

    func testLoaderErrorSurfaces() async {
        let cache = ChunkedRowCache(generation: 1) { _, _, _ in
            throw EngineError(category: .query, message: "boom")
        }
        var captured: EngineError?
        cache.onError = { captured = $0 }

        _ = await cache.loadPage(0, totalRowCount: 100)

        XCTAssertEqual(captured?.message, "boom")
        XCTAssertTrue(cache.cachedPageIndices.isEmpty)
    }

    func testDoesNotRequestPagesPastKnownCount() async {
        let (cache, counter) = makeCache()

        let page = await cache.loadPage(3, totalRowCount: 1_000)

        XCTAssertNil(page)
        let calls = await counter.snapshot()
        XCTAssertTrue(calls.isEmpty)
    }

    func testCachedViewportDoesNotRefetch() async {
        let (cache, counter) = makeCache()

        _ = await cache.loadPage(0, totalRowCount: 100_000)
        cache.updateViewport(
            visiblePageIndices: [0],
            totalRowCount: 100_000,
            allowPrefetch: false
        )
        await cache.waitForPendingLoads()

        let calls = await counter.snapshot()
        XCTAssertEqual(calls, [0])
    }
}
