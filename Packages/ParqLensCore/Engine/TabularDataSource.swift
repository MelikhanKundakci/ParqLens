import Foundation

public protocol TabularDataSource: Sendable {
    func schema(for source: DataSource, parseOptions: CSVParseOptions) async throws -> TableSchema
    func totalRowCount(for source: DataSource, parseOptions: CSVParseOptions) async throws -> UInt64
    func filteredRowCount(state: QueryState, schema: TableSchema) async throws -> UInt64
    func fetchPage(
        state: QueryState,
        schema: TableSchema,
        limit: Int,
        offset: Int,
        generation: UInt64
    ) async throws -> RowPage
    func detectedDelimiter(for source: DataSource, parseOptions: CSVParseOptions) async throws -> Character?
    func frequency(
        state: QueryState,
        schema: TableSchema,
        columnName: String,
        limit: Int
    ) async throws -> [FrequencyEntry]
    func profile(
        state: QueryState,
        schema: TableSchema,
        columnName: String
    ) async throws -> ColumnProfile
    func tables(for source: DataSource) async throws -> [DatabaseTable]
}

public extension TabularDataSource {
    func tables(for source: DataSource) async throws -> [DatabaseTable] {
        []
    }
    func detectedDelimiter(
        for source: DataSource,
        parseOptions: CSVParseOptions
    ) async throws -> Character? {
        nil
    }

    func frequency(
        state: QueryState,
        schema: TableSchema,
        columnName: String,
        limit: Int
    ) async throws -> [FrequencyEntry] {
        throw EngineError.unsupported("Frequency tables are not available for this source.")
    }

    func profile(
        state: QueryState,
        schema: TableSchema,
        columnName: String
    ) async throws -> ColumnProfile {
        throw EngineError.unsupported("Column profiling is not available for this source.")
    }
}
