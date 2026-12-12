import Foundation

public struct FrequencyEntry: Sendable, Equatable, Identifiable {
    /// `nil` represents the explicit SQL NULL bucket.
    public let value: String?
    public let count: Int64
    public let percentage: Double

    public var id: String {
        if let value { return "v:\(value)" }
        return "null"
    }

    public var isNull: Bool { value == nil }
    public var displayValue: String { value ?? "NULL" }

    public init(value: String?, count: Int64, percentage: Double) {
        self.value = value
        self.count = count
        self.percentage = percentage
    }

    public func filterPredicate(column: String) -> QueryPredicate {
        if let value {
            return .equalsText(column: column, value: value)
        }
        return .isNull(column: column)
    }
}
