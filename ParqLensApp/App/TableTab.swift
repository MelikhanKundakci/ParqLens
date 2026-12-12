import AppKit
import Foundation
import ParqLensCLIKit
import ParqLensCore
import UniformTypeIdentifiers

@MainActor
final class TableTab: GridModel, Identifiable {
    let id = UUID()
    let source: DataSource

    @Published private(set) var parseOptions: CSVParseOptions
    @Published private(set) var totalRowCount = 0
    @Published private(set) var isInitialLoading = true
    @Published private(set) var isCounting = false
    @Published private(set) var lastQueryMilliseconds: Double?
    @Published private(set) var error: EngineError?
    @Published private(set) var pipeline: QueryPipeline

    @Published var searchText = "" {
        didSet {
            guard !isSyncingSearchText, searchText != oldValue else { return }
            scheduleSearch()
        }
    }

    @Published var isParseOptionsPresented = false
    @Published var frequencyTableModel: FrequencyTableModel?
    @Published var isInspectorVisible = false
    @Published var profileModel: ColumnProfileModel?
    @Published private(set) var exportMessage: String?
    @Published private(set) var tables: [DatabaseTable] = []
    @Published private(set) var activeTable: DatabaseTable?

    private var engine: (any TabularDataSource)?
    private var effectiveQuerySource: DataSource
    private var convertedCSVURL: URL?
    private let ownsTemporaryImport: Bool
    private var loadTask: Task<Void, Never>?
    private var countTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    private var frequencyTask: Task<Void, Never>?
    private var profileTask: Task<Void, Never>?
    private var exportService: ExportService?
    private var generation: UInt64 = 0
    private var frequencyGeneration: UInt64 = 0
    private var profileGeneration: UInt64 = 0
    private var isSyncingSearchText = false

    init(source: DataSource) {
        self.source = source
        self.effectiveQuerySource = source
        self.ownsTemporaryImport = TemporaryImportStore.isTemporaryImport(source.url)
        let options = CSVParseOptions(
            delimiter: source.kind == .tsv ? "\t" : nil,
            hasHeader: true,
            ignoreErrors: false,
            skipRows: 0,
            encoding: .utf8
        )
        self.parseOptions = options
        self.pipeline = QueryPipeline(state: QueryState(source: source, parseOptions: options))
        super.init()
        reloadAll()
    }

    // MARK: - Derived state

    override var visibleColumns: [ColumnSchema] {
        guard let schema else { return [] }
        return schema.columns.filter { !pipeline.state.hiddenColumns.contains($0.name) }
    }

    override var currentSort: QuerySort? {
        pipeline.state.sorts.first
    }

    var activeColumn: ColumnSchema? {
        guard let activeCell, activeCell.column >= 0, activeCell.column < visibleColumns.count else {
            return nil
        }
        return visibleColumns[activeCell.column]
    }

    var isDatabaseSource: Bool {
        source.kind == .sqlite || source.kind == .duckdb
    }

    var activeTableDisplayName: String? {
        activeTable?.displayName ?? schema?.tableName
    }

    var fileSizeDescription: String {
        guard let bytes = source.fileSizeBytes else { return "—" }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    var rowCountSummary: String {
        if isCounting {
            return "Counting…"
        }
        return "\(Self.numberFormatter.string(from: NSNumber(value: filteredRowCount)) ?? "\(filteredRowCount)") / "
            + "\(Self.numberFormatter.string(from: NSNumber(value: totalRowCount)) ?? "\(totalRowCount)") rows"
    }

    var canRecoverCSV: Bool {
        guard error != nil, source.kind.isCSVLike else { return false }
        return !pipeline.state.parseOptions.ignoreErrors
    }

    var isEmptyResult: Bool {
        schema != nil && !isInitialLoading && !isCounting && filteredRowCount == 0 && error == nil
    }

    // MARK: - Loading

    func reloadAll() {
        loadTask?.cancel()
        countTask?.cancel()
        searchTask?.cancel()
        generation &+= 1
        let generation = self.generation

        detachCache()
        error = nil
        isInitialLoading = (schema == nil)
        isCounting = true
        filteredRowCount = 0
        activeCell = nil
        detailCell = nil

        loadTask = Task { [weak self] in
            guard let self else { return }
            do {
                let engine = try await self.ensureEngine()
                let options = self.pipeline.state.parseOptions
                let querySource: DataSource

                if self.isDatabaseSource {
                    _ = try await self.loadTablesIfNeeded(engine: engine)
                    guard let activeTable = self.activeTable else {
                        throw EngineError(
                            category: .schema,
                            message: "The database contains no readable tables or views."
                        )
                    }
                    querySource = self.source.selecting(table: activeTable)
                } else {
                    querySource = try await self.prepareQuerySource(for: options)
                }

                try Task.checkCancellation()
                guard generation == self.generation else { return }
                self.effectiveQuerySource = querySource

                if self.source.kind.isCSVLike, self.pipeline.state.parseOptions.delimiter == nil {
                    if let delimiter = try? await engine.detectedDelimiter(
                        for: querySource,
                        parseOptions: self.pipeline.state.parseOptions
                    ) {
                        self.applyDetectedDelimiter(delimiter)
                    }
                }

                try Task.checkCancellation()
                guard generation == self.generation else { return }

                let currentOptions = self.pipeline.state.parseOptions
                let schema = try await engine.schema(for: querySource, parseOptions: currentOptions)

                try Task.checkCancellation()
                guard generation == self.generation else { return }

                self.schema = schema
                self.parseOptions = currentOptions
                self.isInitialLoading = false
                self.setupRows(
                    engine: engine,
                    schema: schema,
                    state: self.makeQueryState(),
                    includeTotalCount: true,
                    generation: generation
                )
            } catch is CancellationError {
                return
            } catch {
                guard generation == self.generation else { return }
                self.handle(error)
            }
        }
    }

    func selectTable(_ table: DatabaseTable) {
        guard isDatabaseSource, table.id != activeTable?.id else { return }

        loadTask?.cancel()
        countTask?.cancel()
        searchTask?.cancel()
        frequencyTask?.cancel()
        profileTask?.cancel()
        detachCache()

        generation &+= 1
        activeTable = table
        effectiveQuerySource = source.selecting(table: table)
        schema = nil
        error = nil
        totalRowCount = 0
        filteredRowCount = 0
        activeCell = nil
        detailCell = nil
        isInitialLoading = true
        isCounting = true
        frequencyTableModel = nil
        profileModel = nil
        pipeline = QueryPipeline(
            state: QueryState(
                source: effectiveQuerySource,
                parseOptions: pipeline.state.parseOptions
            )
        )
        if !searchText.isEmpty {
            isSyncingSearchText = true
            searchText = ""
            isSyncingSearchText = false
        }
        reloadAll()
    }

    private func loadTablesIfNeeded(engine: any TabularDataSource) async throws -> [DatabaseTable] {
        if !tables.isEmpty { return tables }

        let loaded = try await engine.tables(for: source)
        guard !loaded.isEmpty else {
            throw EngineError(
                category: .schema,
                message: "The database contains no readable tables or views."
            )
        }

        tables = loaded
        if activeTable == nil || !loaded.contains(where: { $0.id == activeTable?.id }) {
            activeTable = loaded.first(where: { $0.kind == .table }) ?? loaded.first
        }
        return loaded
    }

    func applyParseOptions(_ options: CSVParseOptions) {
        pipeline.setParseOptions(options)
        parseOptions = options
        reloadAll()
    }

    func retryIgnoringCSVErrors() {
        var options = pipeline.state.parseOptions
        options.ignoreErrors = true
        applyParseOptions(options)
    }

    func dismissError() {
        error = nil
    }

    func shutdown() {
        loadTask?.cancel()
        countTask?.cancel()
        searchTask?.cancel()
        frequencyTask?.cancel()
        profileTask?.cancel()
        detachCache()
        removeConvertedCSV()
        if ownsTemporaryImport {
            TemporaryImportStore.removeTemporaryImport(source.url)
        }
    }

    override func setSort(columnIndex: Int, ascending: Bool) {
        guard columnIndex >= 0, columnIndex < visibleColumns.count else { return }
        let columnName = visibleColumns[columnIndex].name
        pipeline.setSort(columnName: columnName, ascending: ascending)
        applyRowsChange()
    }

    override func setActiveCell(row: Int, column: Int) {
        let previousColumn = activeColumn
        super.setActiveCell(row: row, column: column)
        if isInspectorVisible, previousColumn?.name != activeColumn?.name {
            refreshProfileForActiveColumn()
        }
    }

    override func sortActiveColumn(preferDescending: Bool) {
        guard let column = activeColumn else { return }
        if let current = pipeline.state.sorts.first, current.columnName == column.name {
            if preferDescending {
                if current.ascending {
                    pipeline.setSorts([])
                } else {
                    pipeline.setSorts([QuerySort(columnName: column.name, ascending: true)])
                }
            } else {
                if current.ascending {
                    pipeline.setSorts([QuerySort(columnName: column.name, ascending: false)])
                } else {
                    pipeline.setSorts([])
                }
            }
        } else {
            pipeline.setSorts([
                QuerySort(columnName: column.name, ascending: !preferDescending),
            ])
        }
        applyRowsChange()
    }

    override func toggleColumnVisibility(_ columnName: String) {
        pipeline.toggleColumnVisibility(columnName)
        applyRowsChange()
        requestScrollToActiveCell()
    }

    override func undoStateChange() {
        applyHistoryChange { $0.undo() }
    }

    override func redoStateChange() {
        applyHistoryChange { $0.redo() }
    }

    private func applyHistoryChange(_ mutate: (inout QueryPipeline) -> Bool) {
        searchTask?.cancel()
        var updated = pipeline
        guard mutate(&updated) else { return }

        let oldOptions = pipeline.state.parseOptions
        pipeline = updated
        let newOptions = pipeline.state.parseOptions
        syncSearchTextFromPipeline()

        if newOptions != oldOptions {
            parseOptions = newOptions
            reloadAll()
        } else {
            applyRowsChange()
        }
    }

    private func syncSearchTextFromPipeline() {
        let desired = pipeline.state.globalSearch ?? ""
        guard searchText != desired else { return }
        isSyncingSearchText = true
        searchText = desired
        isSyncingSearchText = false
    }

    // MARK: - Frequency / Inspector

    func presentFrequencyTable() {
        guard let engine, let schema, let column = activeColumn ?? visibleColumns.first else {
            return
        }

        frequencyTask?.cancel()
        frequencyGeneration &+= 1
        let generation = frequencyGeneration
        let model = FrequencyTableModel(column: column)
        frequencyTableModel = model
        let state = makeQueryState()

        frequencyTask = Task { [weak self] in
            do {
                let entries = try await engine.frequency(
                    state: state,
                    schema: schema,
                    columnName: column.name,
                    limit: 1_000
                )
                guard let self,
                      generation == self.frequencyGeneration,
                      self.frequencyTableModel?.id == model.id else {
                    return
                }
                model.entries = entries
                model.isLoading = false
            } catch is CancellationError {
                return
            } catch {
                guard let self, generation == self.frequencyGeneration else { return }
                model.error = error as? EngineError
                    ?? EngineError(category: .query, message: error.localizedDescription)
                model.isLoading = false
            }
        }
    }

    func dismissFrequencyTable() {
        frequencyTask?.cancel()
        frequencyTableModel = nil
    }

    func applyFrequencyFilter(_ entry: FrequencyEntry, column: ColumnSchema) {
        frequencyTask?.cancel()
        frequencyTableModel = nil
        pipeline.addFilter(entry.filterPredicate(column: column.name))
        applyRowsChange()
    }

    func removeFilter(_ predicate: QueryPredicate) {
        pipeline.removeFilter(id: predicate)
        applyRowsChange()
    }

    func clearFilters() {
        pipeline.clearFilters()
        applyRowsChange()
    }

    func filterDescription(_ predicate: QueryPredicate) -> String {
        switch predicate {
        case .equals(let column, let value):
            return "\(column) = \(value.text)"
        case .equalsText(let column, let value):
            return "\(column) = \(value)"
        case .notEquals(let column, let value):
            return "\(column) ≠ \(value.text)"
        case .contains(let column, let value):
            return "\(column) contains \(value)"
        case .isNull(let column):
            return "\(column) IS NULL"
        case .isNotNull(let column):
            return "\(column) IS NOT NULL"
        case .range(let column, let lower, let upper):
            return "\(column) \(lower?.text ?? "")…\(upper?.text ?? "")"
        }
    }

    func toggleInspector() {
        isInspectorVisible.toggle()
        if isInspectorVisible {
            refreshProfileForActiveColumn(force: true)
        } else {
            profileTask?.cancel()
            profileModel = nil
        }
    }

    private func refreshProfileForActiveColumn(force: Bool = false) {
        guard isInspectorVisible, let engine, let schema else { return }
        guard let column = activeColumn ?? visibleColumns.first else { return }

        if !force,
           let current = profileModel,
           current.column.name == column.name,
           current.isLoading || current.profile != nil || current.error != nil {
            return
        }

        profileTask?.cancel()
        profileGeneration &+= 1
        let generation = profileGeneration
        let model = ColumnProfileModel(column: column)
        profileModel = model
        let state = makeQueryState()

        profileTask = Task { [weak self] in
            do {
                try await Task.sleep(nanoseconds: 100_000_000)
                guard !Task.isCancelled, let self,
                      generation == self.profileGeneration,
                      self.isInspectorVisible else {
                    return
                }

                let profile = try await engine.profile(
                    state: state,
                    schema: schema,
                    columnName: column.name
                )
                guard generation == self.profileGeneration,
                      self.isInspectorVisible,
                      self.profileModel?.id == model.id else {
                    return
                }
                model.profile = profile
                model.isLoading = false
            } catch is CancellationError {
                return
            } catch {
                guard let self, generation == self.profileGeneration else { return }
                model.error = error as? EngineError
                    ?? EngineError(category: .query, message: error.localizedDescription)
                model.isLoading = false
            }
        }
    }

    func focusColumn(named name: String) {
        guard let index = visibleColumns.firstIndex(where: { $0.name == name }) else { return }
        let row = min(max(activeCell?.row ?? 0, 0), max(filteredRowCount - 1, 0))
        setActiveCell(row: row, column: index)
        requestScrollToActiveCell()
    }

    // MARK: - SQL / Export

    var scratchpadCandidate: ScratchpadViewCandidate? {
        if isDatabaseSource {
            guard let activeTable else { return nil }
            let baseName = source.url.deletingPathExtension().lastPathComponent
            let tableName = activeTable.schemaName.flatMap {
                $0.lowercased() == "main" ? nil : $0
            }.map { "\($0)_\(activeTable.name)" } ?? activeTable.name
            return ScratchpadViewCandidate(
                displayName: "\(baseName)_\(tableName)",
                source: source.selecting(table: activeTable),
                parseOptions: pipeline.state.parseOptions
            )
        }

        return ScratchpadViewCandidate(
            displayName: source.displayName,
            source: effectiveQuerySource,
            parseOptions: pipeline.state.parseOptions
        )
    }

    private var scratchpadRegistration: ScratchpadViewRegistration? {
        guard let candidate = scratchpadCandidate else { return nil }
        return ScratchpadViewRegistration(
            alias: ScratchpadViewNaming.sanitizedAlias(from: candidate.displayName),
            displayName: candidate.displayName,
            source: candidate.source,
            parseOptions: candidate.parseOptions
        )
    }

    func currentViewSQL() throws -> String {
        guard let schema else {
            throw EngineError(category: .query, message: "The file is not ready yet.")
        }

        if isDatabaseSource {
            guard let registration = scratchpadRegistration else {
                throw EngineError(category: .query, message: "Select a table first.")
            }
            return try QueryBuilder().duckDBFilteredSelectSQL(
                state: makeQueryState(),
                schema: schema,
                baseFromSQL: SQLIdentifier(registration.alias).quoted,
                applySorts: true
            )
        }

        return try QueryBuilder().duckDBFilteredSelectSQL(
            state: makeQueryState(),
            schema: schema,
            applySorts: true
        )
    }

    func copyActiveSQL() {
        do {
            let sql = try currentViewSQL()
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(sql, forType: .string)
            exportMessage = "Copied active SQL"
        } catch {
            handle(error)
        }
    }

    func exportGrid(format: ExportFormat) {
        let querySQL: String
        do {
            querySQL = try currentViewSQL()
        } catch {
            handle(error)
            return
        }

        let panel = NSSavePanel()
        panel.title = "Export \(source.displayName)"
        panel.prompt = "Export"
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = source.url
            .deletingPathExtension()
            .lastPathComponent + "-export." + format.fileExtension
        panel.allowedContentTypes = [
            UTType(filenameExtension: format.fileExtension) ?? .data,
        ]
        guard panel.runModal() == .OK, let destination = panel.url else { return }

        exportMessage = "Exporting \(format.displayName)…"
        Task { [weak self] in
            guard let self else { return }
            do {
                let exporter = try await self.exporter()
                let views = self.isDatabaseSource
                    ? [self.scratchpadRegistration].compactMap { $0 }
                    : []
                let result = try await exporter.export(
                    querySQL: querySQL,
                    views: views,
                    destination: destination,
                    format: format
                )
                let rowCount = result.rowCount.map { String($0) } ?? "all"
                self.exportMessage = "Exported \(rowCount) rows to \(destination.lastPathComponent) "
                    + "(\(format.displayName), \(String(format: "%.0f", result.durationMilliseconds)) ms)"
            } catch {
                self.exportMessage = nil
                self.handle(error)
            }
        }
    }

    private func exporter() async throws -> ExportService {
        if let exportService { return exportService }
        let exporter = try await Task.detached(priority: .userInitiated) {
            try ExportService()
        }.value
        exportService = exporter
        return exporter
    }

    // MARK: - Row refresh

    private func applyRowsChange() {
        guard let engine, let schema, !isInitialLoading else {
            reloadAll()
            return
        }

        generation &+= 1
        let generation = self.generation
        loadTask?.cancel()
        detachCache()
        error = nil
        isCounting = true
        filteredRowCount = 0
        activeCell = nil
        detailCell = nil

        setupRows(
            engine: engine,
            schema: schema,
            state: makeQueryState(),
            includeTotalCount: false,
            generation: generation
        )
    }

    private func setupRows(
        engine: any TabularDataSource,
        schema: TableSchema,
        state: QueryState,
        includeTotalCount: Bool,
        generation: UInt64
    ) {
        let cache = makeCache(engine: engine, schema: schema, state: state, generation: generation)
        self.cache = cache

        countTask?.cancel()
        countTask = Task { [weak self] in
            guard let self else { return }
            do {
                let total: UInt64
                if includeTotalCount {
                    total = try await engine.totalRowCount(
                        for: state.source,
                        parseOptions: state.parseOptions
                    )
                } else {
                    total = UInt64(self.totalRowCount)
                }

                let filtered = try await engine.filteredRowCount(state: state, schema: schema)
                try Task.checkCancellation()
                guard generation == self.generation else { return }

                if includeTotalCount {
                    self.totalRowCount = Self.clampedCount(total)
                }
                self.filteredRowCount = Self.clampedCount(filtered)
                self.isCounting = false

                if self.activeCell == nil, self.filteredRowCount > 0 {
                    self.activeCell = CellAddress(row: 0, column: 0)
                }

                self.markPageLoaded()
                if self.isInspectorVisible {
                    self.refreshProfileForActiveColumn(force: true)
                }
            } catch is CancellationError {
                return
            } catch {
                guard generation == self.generation else { return }
                self.handle(error)
            }
        }
    }

    private func makeCache(
        engine: any TabularDataSource,
        schema: TableSchema,
        state: QueryState,
        generation: UInt64
    ) -> ChunkedRowCache {
        let cache = ChunkedRowCache(generation: generation) { pageIndex, offset, limit in
            try await engine.fetchPage(
                state: state,
                schema: schema,
                limit: limit,
                offset: offset,
                generation: generation
            )
        }

        cache.onPageLoaded = { [weak self] _, page, wasVisible in
            guard let self, generation == self.generation else { return }
            self.lastQueryMilliseconds = page.durationMilliseconds
            if wasVisible {
                self.markPageLoaded()
            }
        }
        cache.onError = { [weak self] error in
            guard let self, generation == self.generation else { return }
            self.handle(error)
        }
        return cache
    }

    private func detachCache() {
        cache?.cancelAll()
        cache?.onPageLoaded = nil
        cache?.onError = nil
        cache = nil
    }

    // MARK: - Engine

    private func ensureEngine() async throws -> any TabularDataSource {
        if let engine { return engine }

        let source = self.source
        let engine: any TabularDataSource = try await Task.detached(priority: .userInitiated) {
            switch source.kind {
            case .sqlite:
                return try SQLiteSourceActor(url: source.url)
            case .duckdb:
                return try DuckDBActor(databaseFile: source.url)
            case .csv, .tsv, .jsonl, .parquet:
                return try DuckDBActor()
            }
        }.value

        self.engine = engine
        return engine
    }

    private func makeQueryState() -> QueryState {
        var state = pipeline.state
        state.source = effectiveQuerySource
        return state
    }

    private func prepareQuerySource(for options: CSVParseOptions) async throws -> DataSource {
        guard source.kind.isCSVLike, options.encoding == .latin1 else {
            removeConvertedCSV()
            return source
        }

        if let convertedCSVURL {
            return DataSource(url: convertedCSVURL, kind: source.kind)
        }

        let originalURL = source.url
        let converted = try await Task.detached(priority: .userInitiated) {
            try CSVSourceConverter.makeUTF8Copy(of: originalURL)
        }.value

        convertedCSVURL = converted
        return DataSource(url: converted, kind: source.kind)
    }

    private func removeConvertedCSV() {
        guard let convertedCSVURL else { return }
        try? FileManager.default.removeItem(at: convertedCSVURL)
        self.convertedCSVURL = nil
    }

    private func applyDetectedDelimiter(_ delimiter: Character) {
        guard pipeline.state.parseOptions.delimiter == nil else { return }
        pipeline.perform { $0.parseOptions.delimiter = delimiter }
        parseOptions = pipeline.state.parseOptions
    }

    // MARK: - Search debounce

    private func scheduleSearch() {
        searchTask?.cancel()
        let term = searchText
        searchTask = Task { [weak self] in
            do {
                try await Task.sleep(nanoseconds: 150_000_000)
            } catch {
                return
            }
            guard !Task.isCancelled, let self else { return }
            self.pipeline.setGlobalSearch(term)
            self.applyRowsChange()
        }
    }

    // MARK: - Errors

    private func handle(_ error: Error) {
        if error is CancellationError { return }
        isInitialLoading = false
        isCounting = false

        if let engineError = error as? EngineError {
            self.error = engineError
        } else {
            self.error = EngineError(category: .query, message: error.localizedDescription)
        }
    }

    // MARK: - Helpers

    private static let numberFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.groupingSeparator = ","
        return formatter
    }()

    private static func clampedCount(_ value: UInt64) -> Int {
        Int(min(value, UInt64(Int.max)))
    }

    private static func isValidJSON(_ text: String) -> Bool {
        guard let data = text.data(using: .utf8) else { return false }
        return (try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) != nil
    }
}
