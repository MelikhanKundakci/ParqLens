import Foundation

public enum DatabaseTableKind: String, Sendable, Equatable {
    case table
    case view
}

public struct DatabaseTable: Sendable, Equatable, Identifiable {
    public let schemaName: String?
    public let name: String
    public let kind: DatabaseTableKind
    public let rowCountHint: UInt64?

    public var id: String {
        "\(schemaName ?? "")|\(name)"
    }

    public var displayName: String {
        guard let schemaName, !schemaName.isEmpty, schemaName.lowercased() != "main" else {
            return name
        }
        return "\(schemaName).\(name)"
    }

    public init(
        schemaName: String? = nil,
        name: String,
        kind: DatabaseTableKind,
        rowCountHint: UInt64? = nil
    ) {
        self.schemaName = schemaName
        self.name = name
        self.kind = kind
        self.rowCountHint = rowCountHint
    }
}
