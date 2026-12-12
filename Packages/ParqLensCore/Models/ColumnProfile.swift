import Foundation

public struct HistogramBin: Sendable, Equatable, Identifiable {
    public let index: Int
    public let lowerBound: Double
    public let upperBound: Double
    public let count: Int64

    public var id: Int { index }

    public init(index: Int, lowerBound: Double, upperBound: Double, count: Int64) {
        self.index = index
        self.lowerBound = lowerBound
        self.upperBound = upperBound
        self.count = count
    }

    public var label: String {
        Self.format(lowerBound) + "–" + Self.format(upperBound)
    }

    private static func format(_ value: Double) -> String {
        if value.rounded() == value, abs(value) < 1e12 {
            return String(format: "%.0f", value)
        }
        return String(format: "%.2f", value)
    }
}

public struct ColumnProfile: Sendable, Equatable {
    public let columnName: String
    public let columnType: String
    public let totalRows: Int64
    public let nonNullCount: Int64
    public let nullPercentage: Double
    public let approxDistinct: Int64?
    public let minText: String?
    public let maxText: String?
    public let meanText: String?
    public let medianText: String?
    public let p25Text: String?
    public let p75Text: String?
    public let histogram: [HistogramBin]
    public let topValues: [FrequencyEntry]
    public let minStringLength: Int64?
    public let maxStringLength: Int64?
    public let durationMilliseconds: Double

    public init(
        columnName: String,
        columnType: String,
        totalRows: Int64,
        nonNullCount: Int64,
        nullPercentage: Double,
        approxDistinct: Int64?,
        minText: String?,
        maxText: String?,
        meanText: String?,
        medianText: String?,
        p25Text: String?,
        p75Text: String?,
        histogram: [HistogramBin] = [],
        topValues: [FrequencyEntry] = [],
        minStringLength: Int64? = nil,
        maxStringLength: Int64? = nil,
        durationMilliseconds: Double
    ) {
        self.columnName = columnName
        self.columnType = columnType
        self.totalRows = totalRows
        self.nonNullCount = nonNullCount
        self.nullPercentage = nullPercentage
        self.approxDistinct = approxDistinct
        self.minText = minText
        self.maxText = maxText
        self.meanText = meanText
        self.medianText = medianText
        self.p25Text = p25Text
        self.p75Text = p75Text
        self.histogram = histogram
        self.topValues = topValues
        self.minStringLength = minStringLength
        self.maxStringLength = maxStringLength
        self.durationMilliseconds = durationMilliseconds
    }
}
