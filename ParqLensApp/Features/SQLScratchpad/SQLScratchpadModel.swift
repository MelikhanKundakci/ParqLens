import AppKit
import Combine
import Foundation
import ParqLensCore
import UniformTypeIdentifiers

@MainActor
final class SQLScratchpadModel: ObservableObject {
    @Published var sqlText = ""
    @Published private(set) var resultModel: ScratchpadResultModel?
    @Published private(set) var error: EngineError?
    @Published private(set) var isRunning = false
    @Published private(set) var executionMilliseconds: Double?
    @Published private(set) var rowCount: UInt64?
    @Published private(set) var registeredViews: [ScratchpadViewRegistration] = []
    @Published private(set) var extraCandidates: [ScratchpadViewCandidate] = []
    @Published private(set) var exportMessage: String?
    @Published private(set) var streamingStatus: String?

    private var session: ScratchpadSession?
    private var exportService: ExportService?
    private var runTask: Task<Void, Never>?
    private var generation: UInt64 = 0

    func execute(candidates: [ScratchpadViewCandidate]) {
        let statement = sqlText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !statement.isEmpty else {
            error = EngineError(category: .query, message: "Enter a SQL statement.")
            return
        }

        runTask?.cancel()
        generation &+= 1
        let generation = generation
        let allCandidates = candidates + extraCandidates
        isRunning = true
        error = nil
        exportMessage = nil

        runTask = Task { [weak self] in
            guard let self else { return }
            do {
                let session = try await self.sessionInstance()
                let registrations = ScratchpadViewNaming.makeRegistrations(candidates: allCandidates)
                guard generation == self.generation else { return }
                self.registeredViews = registrations
                self.streamingStatus = registrations.contains(where: { $0.source.kind == .sqlite })
                    ? "Preparing SQLite views…"
                    : nil

                try await session.registerViews(registrations) { update in
                    Task { @MainActor in
                        guard generation == self.generation else { return }
                        if let rows = update.rows {
                            self.streamingStatus = "Streaming SQLite… \(rows.formatted()) rows"
                        } else {
                            self.streamingStatus = update.message
                        }
                    }
                }
                guard generation == self.generation else { return }
                self.streamingStatus = nil

                let descriptor = try await session.prepare(statement, generation: generation)
                guard generation == self.generation else { return }

                self.resultModel = ScratchpadResultModel(descriptor: descriptor, session: session)
                self.executionMilliseconds = descriptor.durationMilliseconds
                self.rowCount = descriptor.totalRowCount
                self.isRunning = false
            } catch is CancellationError {
                return
            } catch {
                guard generation == self.generation else { return }
                self.streamingStatus = nil
                self.isRunning = false
                self.error = error as? EngineError
                    ?? EngineError(category: .query, message: error.localizedDescription)
            }
        }
    }

    func addFiles(urls: [URL]) {
        for url in urls {
            guard let kind = DataSourceKind.detect(from: url) else { continue }

            if kind == .sqlite || kind == .duckdb {
                Task { [weak self] in
                    do {
                        let candidates = try await Task.detached(priority: .userInitiated) {
                            try await Self.databaseCandidates(url: url, kind: kind)
                        }.value
                        guard let self else { return }
                        for candidate in candidates {
                            self.appendExtraCandidate(candidate)
                        }
                    } catch {
                        self?.error = error as? EngineError
                            ?? EngineError(category: .schema, message: error.localizedDescription)
                    }
                }
                continue
            }

            let source = DataSource(url: url.standardizedFileURL, kind: kind)
            appendExtraCandidate(
                ScratchpadViewCandidate(
                    displayName: source.displayName,
                    source: source,
                    parseOptions: CSVParseOptions()
                )
            )
        }
    }

    private func appendExtraCandidate(_ candidate: ScratchpadViewCandidate) {
        guard !extraCandidates.contains(where: { $0.source.id == candidate.source.id }) else {
            return
        }
        extraCandidates.append(candidate)
    }

    private nonisolated static func databaseCandidates(
        url: URL,
        kind: DataSourceKind
    ) async throws -> [ScratchpadViewCandidate] {
        let source = DataSource(url: url.standardizedFileURL, kind: kind)
        let tables: [DatabaseTable]

        switch kind {
        case .sqlite:
            let engine = try SQLiteSourceActor(url: source.url)
            tables = try await engine.tables(for: source)
        case .duckdb:
            let engine = try DuckDBActor(databaseFile: source.url)
            tables = try await engine.tables(for: source)
        case .csv, .tsv, .jsonl, .parquet:
            return []
        }

        let baseName = source.url.deletingPathExtension().lastPathComponent
        return tables.map { table in
            let tableName = table.schemaName.flatMap {
                $0.lowercased() == "main" ? nil : $0
            }.map { "\($0)_\(table.name)" } ?? table.name
            return ScratchpadViewCandidate(
                displayName: "\(baseName)_\(tableName)",
                source: source.selecting(table: table),
                parseOptions: CSVParseOptions()
            )
        }
    }

    func prepareDefaultSQLIfEmpty(candidates: [ScratchpadViewCandidate]) {
        guard sqlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let registrations = ScratchpadViewNaming.makeRegistrations(
            candidates: candidates + extraCandidates
        )
        registeredViews = registrations
        if let first = registrations.first {
            sqlText = "SELECT * FROM \(SQLIdentifier(first.alias).quoted) LIMIT 500;"
        } else {
            sqlText = "SELECT 42 AS answer;"
        }
    }

    func exportResult(format: ExportFormat) {
        guard let descriptor = resultModel?.descriptor else { return }
        guard descriptor.kind == .tabular else {
            error = EngineError(
                category: .unsupported,
                message: "Export is available for SELECT/WITH results. Metadata statements can be copied from the grid."
            )
            return
        }

        let panel = NSSavePanel()
        panel.title = "Export SQL Result"
        panel.prompt = "Export"
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "query-result." + format.fileExtension
        panel.allowedContentTypes = [
            UTType(filenameExtension: format.fileExtension) ?? .data,
        ]
        guard panel.runModal() == .OK, let destination = panel.url else { return }

        exportMessage = "Exporting \(format.displayName)…"
        Task { [weak self] in
            guard let self else { return }
            do {
                let exporter = try await self.exporterInstance()
                let exportQuery = "SELECT * FROM (\n\(descriptor.normalizedSQL)\n) AS parqlens_export"
                let result = try await exporter.export(
                    querySQL: exportQuery,
                    views: self.registeredViews,
                    destination: destination,
                    format: format
                )
                let count = result.rowCount.map(String.init) ?? self.rowCount.map(String.init) ?? "all"
                self.exportMessage = "Exported \(count) rows (\(format.displayName), "
                    + "\(String(format: "%.0f", result.durationMilliseconds)) ms)"
            } catch {
                self.exportMessage = nil
                self.error = error as? EngineError
                    ?? EngineError(category: .query, message: error.localizedDescription)
            }
        }
    }

    func shutdown() {
        runTask?.cancel()
    }

    private func sessionInstance() async throws -> ScratchpadSession {
        if let session { return session }
        let created = try await Task.detached(priority: .userInitiated) {
            try ScratchpadSession()
        }.value
        session = created
        return created
    }

    private func exporterInstance() async throws -> ExportService {
        if let exportService { return exportService }
        let created = try await Task.detached(priority: .userInitiated) {
            try ExportService()
        }.value
        exportService = created
        return created
    }
}
