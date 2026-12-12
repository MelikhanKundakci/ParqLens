import Foundation
import ParqLensCore

@MainActor
final class ScratchpadResultModel: GridModel, Identifiable {
    let id = UUID()
    let descriptor: ScratchpadResultDescriptor

    @Published var error: EngineError?

    private let session: ScratchpadSession?

    override var supportsSorting: Bool { false }
    override var supportsVimCommands: Bool { false }

    init(descriptor: ScratchpadResultDescriptor, session: ScratchpadSession?) {
        self.descriptor = descriptor
        self.session = session
        super.init()

        schema = descriptor.schema
        filteredRowCount = Int(min(descriptor.totalRowCount, UInt64(Int.max)))

        let generation = UInt64.random(in: 1...UInt64.max)

        if descriptor.kind == .materialized {
            let rows = descriptor.materializedRows
            let cache = ChunkedRowCache(generation: generation) { _, offset, limit in
                let start = min(max(offset, 0), rows.count)
                let end = min(start + limit, rows.count)
                return RowPage(
                    generation: generation,
                    offset: offset,
                    rows: Array(rows[start..<end]),
                    durationMilliseconds: 0
                )
            }
            cache.onPageLoaded = { [weak self] _, _, wasVisible in
                if wasVisible { self?.markPageLoaded() }
            }
            cache.onError = { [weak self] error in
                self?.error = error
            }
            self.cache = cache
        } else if let session {
            let cache = ChunkedRowCache(generation: generation) { _, offset, limit in
                try await session.fetchPage(
                    sql: descriptor.normalizedSQL,
                    schema: descriptor.schema,
                    limit: limit,
                    offset: offset,
                    generation: generation
                )
            }
            cache.onPageLoaded = { [weak self] _, _, wasVisible in
                if wasVisible { self?.markPageLoaded() }
            }
            cache.onError = { [weak self] error in
                self?.error = error
            }
            self.cache = cache
        }

        if filteredRowCount > 0 {
            activeCell = CellAddress(row: 0, column: 0)
        }
    }
}
