import ParqLensCore
import SwiftUI

struct StatusBarView: View {
    @ObservedObject var tab: TableTab

    var body: some View {
        HStack(spacing: 14) {
            Label(tab.source.kind.displayName, systemImage: iconName)
                .labelStyle(.titleAndIcon)

            Text(tab.fileSizeDescription)

            if let tableName = tab.schema?.tableName {
                Text("Table: \(tableName)")
            }

            Text(tab.rowCountSummary)
                .monospacedDigit()

            if let activeCell = tab.activeCell,
               activeCell.column >= 0,
               activeCell.column < tab.visibleColumns.count {
                let column = tab.visibleColumns[activeCell.column]
                Text("Row \(activeCell.row + 1) • Col: \(column.name) (\(column.typeName))")
                    .lineLimit(1)
                    .truncationMode(.middle)
            } else {
                Text("No cell selected")
            }

            Spacer(minLength: 6)

            if let exportMessage = tab.exportMessage {
                Text(exportMessage)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .foregroundStyle(.green)
            }

            if !tab.searchText.isEmpty {
                Label(tab.searchText, systemImage: "line.3.horizontal.decrease.circle")
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            if tab.isCounting {
                ProgressView()
                    .controlSize(.mini)
            }

            if let milliseconds = tab.lastQueryMilliseconds {
                Text(String(format: "%.0f ms", milliseconds))
                    .monospacedDigit()
            }

            if tab.source.kind.supportsParseOptions {
                Button("Parse Options") {
                    tab.isParseOptionsPresented = true
                }
                .buttonStyle(.link)
                .font(.system(size: 11))
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(.bar)
        .overlay(alignment: .top) {
            Divider()
        }
    }

    private var iconName: String {
        switch tab.source.kind {
        case .csv, .tsv: return "tablecells"
        case .jsonl: return "curlybraces"
        case .parquet: return "square.stack.3d.up"
        case .sqlite: return "cylinder.split.1x2"
        case .duckdb: return "bird"
        }
    }
}
