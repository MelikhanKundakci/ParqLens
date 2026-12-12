import ParqLensCore
import SwiftUI

struct DatabaseTablesSidebar: View {
    @ObservedObject var tab: TableTab

    private var tableItems: [DatabaseTable] {
        tab.tables.filter { $0.kind == .table }
    }

    private var viewItems: [DatabaseTable] {
        tab.tables.filter { $0.kind == .view }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text("DATABASE")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(tab.source.displayName)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(tab.source.url.path)
                Text("\(tab.tables.count) tables/views · read-only")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            Divider()

            if tab.tables.isEmpty {
                if tab.isInitialLoading {
                    ProgressView()
                        .controlSize(.small)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 20)
                } else {
                    Text("No tables or views")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(12)
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        if !tableItems.isEmpty {
                            sectionHeader("Tables")
                            ForEach(tableItems) { table in
                                row(table)
                            }
                        }
                        if !viewItems.isEmpty {
                            sectionHeader("Views")
                                .padding(.top, 8)
                            ForEach(viewItems) { view in
                                row(view)
                            }
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 6)
                }
            }

            Spacer(minLength: 0)

            Divider()
            Text("Read-only · active table registered in SQL Scratchpad")
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(10)
        }
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.45))
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.top, 4)
            .padding(.bottom, 2)
    }

    private func row(_ item: DatabaseTable) -> some View {
        let isActive = tab.activeTable?.id == item.id
        let count: UInt64? = isActive && tab.totalRowCount > 0
            ? UInt64(tab.totalRowCount)
            : item.rowCountHint

        return Button {
            tab.selectTable(item)
        } label: {
            HStack(spacing: 7) {
                Image(systemName: item.kind == .view ? "eye" : "tablecells")
                    .font(.system(size: 10))
                    .frame(width: 14)
                    .foregroundStyle(isActive ? Color.accentColor : Color.secondary)

                Text(item.displayName)
                    .font(.system(size: 11, weight: isActive ? .semibold : .regular))
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 4)

                if let count {
                    Text(count.formatted())
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 5)
                    .fill(isActive ? Color.accentColor.opacity(0.15) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(item.kind == .view ? "View \(item.displayName)" : "Table \(item.displayName)")
    }
}
