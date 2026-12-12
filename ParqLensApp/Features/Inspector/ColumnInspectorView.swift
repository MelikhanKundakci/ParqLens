import Charts
import ParqLensCore
import SwiftUI

struct ColumnInspectorView: View {
    @ObservedObject var tab: TableTab

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Column Inspector")
                        .font(.headline)
                    Text("SUMMARIZE + Swift Charts")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    tab.toggleInspector()
                } label: {
                    Image(systemName: "sidebar.trailing")
                }
                .buttonStyle(.borderless)
                .help("Close Inspector (⌘I)")
            }
            .padding(12)
            .background(.bar)

            Divider()

            if let model = tab.profileModel {
                ColumnProfileDetailView(model: model)
            } else {
                ContentUnavailableView(
                    "No active column",
                    systemImage: "chart.bar.xaxis",
                    description: Text("Select a cell to profile its column.")
                )
            }
        }
        .frame(width: 330)
        .background(Color(nsColor: .controlBackgroundColor))
    }
}

private struct ColumnProfileDetailView: View {
    @ObservedObject var model: ColumnProfileModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.column.name)
                        .font(.system(size: 15, weight: .semibold))
                    Text(model.column.typeName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if model.isLoading {
                    ProgressView("Profiling on background lane…")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                } else if let error = model.error {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Profile unavailable", systemImage: "exclamationmark.triangle")
                            .font(.callout)
                        Text(error.message)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .fill(Color.orange.opacity(0.12))
                    )
                } else if let profile = model.profile {
                    stats(profile)
                    histogram(profile)
                    topValues(profile)
                    lengths(profile)
                    Text("Profile took \(String(format: "%.0f", profile.durationMilliseconds)) ms")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(12)
        }
    }

    private func stats(_ profile: ColumnProfile) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 5) {
            statRow("Rows", profile.totalRows.formatted())
            statRow("Non-null", profile.nonNullCount.formatted())
            statRow("NULL %", String(format: "%.2f%%", profile.nullPercentage))
            statRow("Approx distinct", profile.approxDistinct?.formatted() ?? "—")
            statRow("Min", profile.minText ?? "—")
            statRow("Max", profile.maxText ?? "—")
            statRow("Mean", profile.meanText ?? "—")
            statRow("Median", profile.medianText ?? "—")
            statRow("P25", profile.p25Text ?? "—")
            statRow("P75", profile.p75Text ?? "—")
        }
        .font(.system(size: 11))
    }

    private func statRow(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 11, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    @ViewBuilder
    private func histogram(_ profile: ColumnProfile) -> some View {
        if !profile.histogram.isEmpty, profile.histogram.contains(where: { $0.count > 0 }) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Distribution · 20 bins")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Chart(profile.histogram) { bin in
                    BarMark(
                        x: .value("Bin", bin.index),
                        y: .value("Rows", bin.count)
                    )
                    .foregroundStyle(Color.accentColor.opacity(0.85))
                }
                .chartXAxis(.hidden)
                .frame(height: 120)

                HStack {
                    Text(profile.minText ?? "")
                    Spacer()
                    Text(profile.maxText ?? "")
                }
                .font(.caption2)
                .foregroundStyle(.tertiary)
            }
        }
    }

    @ViewBuilder
    private func topValues(_ profile: ColumnProfile) -> some View {
        if !profile.topValues.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                Text("Top values")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Chart(profile.topValues) { entry in
                    BarMark(
                        x: .value("Count", entry.count),
                        y: .value("Value", entry.displayValue)
                    )
                    .foregroundStyle(Color.accentColor.opacity(0.72))
                }
                .chartXAxis(.hidden)
                .frame(height: CGFloat(profile.topValues.count) * 24 + 16)
            }
        }
    }

    @ViewBuilder
    private func lengths(_ profile: ColumnProfile) -> some View {
        if let minimum = profile.minStringLength, let maximum = profile.maxStringLength {
            HStack {
                Text("String length")
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(minimum) – \(maximum)")
                    .font(.system(size: 11, design: .monospaced))
            }
            .font(.caption)
        }
    }
}
