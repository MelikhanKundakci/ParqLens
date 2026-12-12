import Foundation

@MainActor
public final class ChunkedRowCache {
    public static let pageSize = 500
    public static let maxPages = 20

    public typealias Loader = @Sendable (_ pageIndex: Int, _ offset: Int, _ limit: Int) async throws -> RowPage

    public let generation: UInt64
    public var onPageLoaded: ((Int, RowPage, Bool) -> Void)?
    public var onError: ((EngineError) -> Void)?

    private let loader: Loader
    private var pages: [Int: RowPage] = [:]
    private var recency: [Int] = []
    private var failedPages: Set<Int> = []
    private var visiblePages: [Int] = []
    private var totalRowCount = 0
    private var allowPrefetch = false
    private var loopTask: Task<Void, Never>?
    private var isCancelled = false

    public init(generation: UInt64 = 0, loader: @escaping Loader) {
        self.generation = generation
        self.loader = loader
    }

    public var cachedPageIndices: Set<Int> {
        Set(pages.keys)
    }

    public var isLoadingAnyPage: Bool {
        loopTask != nil
    }

    public func page(at pageIndex: Int) -> RowPage? {
        guard pageIndex >= 0, let page = pages[pageIndex] else { return nil }
        touch(pageIndex)
        return page
    }

    public func row(at rowIndex: Int) -> GridRow? {
        guard rowIndex >= 0 else { return nil }
        let pageIndex = rowIndex / Self.pageSize
        guard let page = pages[pageIndex] else { return nil }
        let localIndex = rowIndex % Self.pageSize
        guard localIndex < page.rows.count else { return nil }
        return page.rows[localIndex]
    }

    /// Replaces the desired page set immediately and lets the single fetch loop
    /// pick up the newest viewport. Obsolete intermediate pages are never sent.
    public func updateViewport(
        visiblePageIndices: Set<Int>,
        totalRowCount: Int,
        allowPrefetch: Bool
    ) {
        guard !isCancelled else { return }
        self.totalRowCount = max(0, totalRowCount)
        self.visiblePages = visiblePageIndices
            .filter { $0 >= 0 }
            .sorted()
        self.allowPrefetch = allowPrefetch
        startLoopIfNeeded()
    }

    @discardableResult
    public func loadPage(
        _ pageIndex: Int,
        totalRowCount: Int,
        prefetchNeighbors: Bool = false
    ) async -> RowPage? {
        updateViewport(
            visiblePageIndices: [pageIndex],
            totalRowCount: totalRowCount,
            allowPrefetch: prefetchNeighbors
        )
        await waitForPendingLoads()
        return pages[pageIndex]
    }

    public func cancelAll() {
        isCancelled = true
        loopTask?.cancel()
        loopTask = nil
    }

    public func waitForPendingLoads() async {
        while let task = loopTask {
            await task.value
        }
    }

    // MARK: - Scheduler

    private func startLoopIfNeeded() {
        guard !isCancelled, loopTask == nil, nextPageToLoad() != nil else { return }

        loopTask = Task { [weak self] in
            guard let self else { return }
            await self.runFetchLoop()
            self.loopTask = nil
            self.startLoopIfNeeded()
        }
    }

    private func runFetchLoop() async {
        while !Task.isCancelled, !isCancelled {
            guard let pageIndex = nextPageToLoad() else { return }
            let offset = pageIndex * Self.pageSize

            do {
                let page = try await loader(pageIndex, offset, Self.pageSize)
                if Task.isCancelled || isCancelled {
                    return
                }
                guard page.generation == generation else {
                    failedPages.insert(pageIndex)
                    continue
                }

                let wasVisible = visiblePages.contains(pageIndex)
                store(page, for: pageIndex)
                onPageLoaded?(pageIndex, page, wasVisible)
            } catch is CancellationError {
                return
            } catch {
                failedPages.insert(pageIndex)
                let engineError = error as? EngineError
                    ?? EngineError(category: .query, message: error.localizedDescription)
                onError?(engineError)
            }
        }
    }

    private func nextPageToLoad() -> Int? {
        guard totalRowCount > 0 else { return nil }

        for pageIndex in visiblePages where isLoadable(pageIndex) {
            return pageIndex
        }

        guard allowPrefetch else { return nil }

        var candidates = Set<Int>()
        for pageIndex in visiblePages {
            if pageIndex > 0 {
                candidates.insert(pageIndex - 1)
            }
            candidates.insert(pageIndex + 1)
        }

        for pageIndex in candidates.sorted() where isLoadable(pageIndex) {
            return pageIndex
        }
        return nil
    }

    private func pageCount() -> Int {
        guard totalRowCount > 0 else { return 0 }
        return (totalRowCount + Self.pageSize - 1) / Self.pageSize
    }

    private func isLoadable(_ pageIndex: Int) -> Bool {
        pageIndex >= 0
            && pageIndex < pageCount()
            && pages[pageIndex] == nil
            && !failedPages.contains(pageIndex)
    }

    private func store(_ page: RowPage, for pageIndex: Int) {
        pages[pageIndex] = page
        touch(pageIndex)

        while pages.count > Self.maxPages {
            guard let evictIndex = recency.first(where: { pages[$0] != nil }) else {
                break
            }
            pages[evictIndex] = nil
            recency.removeAll { $0 == evictIndex }
        }
    }

    private func touch(_ pageIndex: Int) {
        recency.removeAll { $0 == pageIndex }
        recency.append(pageIndex)
    }
}
