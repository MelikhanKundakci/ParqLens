import ParqLensCore
import SwiftUI

struct TableTabView: View {
    @ObservedObject var tab: TableTab
    @ObservedObject var workspace: WorkspaceModel
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()

            if let error = tab.error {
                ErrorBannerView(tab: tab, error: error)
                Divider()
            }

            if !tab.pipeline.state.filters.isEmpty {
                FilterChipsView(tab: tab)
                Divider()
            }

            HStack(spacing: 0) {
                if tab.isDatabaseSource {
                    DatabaseTablesSidebar(tab: tab)
                        .frame(width: 215)
                    Divider()
                }

                HStack(spacing: 0) {
                    ZStack {
                        if tab.schema != nil {
                            VirtualizedGridView(
                                model: tab,
                                actions: GridCommandActions(
                                    openFrequencyTable: { tab.presentFrequencyTable() },
                                    openCommandPalette: { workspace.isCommandPalettePresented = true },
                                    toggleScratchpad: { workspace.toggleScratchpad() },
                                    toggleInspector: { tab.toggleInspector() }
                                )
                            )
                        } else if !tab.isInitialLoading {
                            placeholder
                        }

                        if tab.isInitialLoading || (tab.isCounting && tab.filteredRowCount == 0) {
                            loadingOverlay
                        } else if tab.isEmptyResult {
                            emptyOverlay
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .popover(
                        item: $tab.detailCell,
                        attachmentAnchor: .rect(.bounds),
                        arrowEdge: .bottom
                    ) { detail in
                        CellDetailView(detail: detail)
                    }

                    if tab.isInspectorVisible {
                        Divider()
                        ColumnInspectorView(tab: tab)
                            .transition(.move(edge: .trailing))
                    }
                }
            }

            if workspace.isScratchpadPresented {
                Divider()
                SQLScratchpadView(workspace: workspace)
                    .frame(height: 320)
            }

            StatusBarView(tab: tab)
        }
        .background(Color(nsColor: .textBackgroundColor))
        .onChange(of: tab.searchFocusRequest) { _, _ in
            searchFocused = true
        }
        .sheet(item: $tab.frequencyTableModel) { model in
            FrequencyTableView(
                model: model,
                onApply: { entry in
                    tab.applyFrequencyFilter(entry, column: model.column)
                },
                onDismiss: {
                    tab.dismissFrequencyTable()
                },
                onRetry: {
                    tab.presentFrequencyTable()
                }
            )
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(tab.source.displayName)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(tab.source.url.path)

                HStack(spacing: 5) {
                    Text(tab.source.kind.displayName)
                    if let tableName = tab.activeTableDisplayName {
                        Text("•")
                        Text(tableName)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer(minLength: 12)

            searchField

            Button {
                tab.presentFrequencyTable()
            } label: {
                Label("Frequency Table", systemImage: "chart.bar.xaxis")
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)
            .help("Frequency Table (f)")
            .disabled(tab.activeColumn == nil && tab.visibleColumns.isEmpty)

            Button {
                tab.toggleInspector()
            } label: {
                Label("Column Inspector", systemImage: "sidebar.trailing")
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(tab.isInspectorVisible ? Color.accentColor : Color.secondary)
            .help("Column Inspector (⌘I)")

            Button {
                tab.isParseOptionsPresented = true
            } label: {
                Label("Parse Options", systemImage: "slider.horizontal.3")
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)
            .help("CSV / JSONL Parse Options")
            .disabled(!tab.source.kind.supportsParseOptions)
            .popover(isPresented: $tab.isParseOptionsPresented) {
                ParseOptionsView(tab: tab)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)

            TextField("Search  /", text: $tab.searchText)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .focused($searchFocused)
                .frame(width: 240)

            if !tab.searchText.isEmpty {
                Button {
                    tab.searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Clear search")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.6), lineWidth: 1)
        )
    }

    private var loadingOverlay: some View {
        VStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
            Text(tab.isInitialLoading ? "Opening \(tab.source.displayName)…" : "Loading rows…")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
    }

    private var emptyOverlay: some View {
        VStack(spacing: 8) {
            Image(systemName: "line.3.horizontal.decrease.circle")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(.tertiary)
            Text("No rows match the current search or filters.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding(20)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
    }

    private var placeholder: some View {
        VStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(.tertiary)
            Text("The file could not be opened.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct FilterChipsView: View {
    @ObservedObject var tab: TableTab

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Image(systemName: "line.3.horizontal.decrease.circle")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)

                ForEach(Array(tab.pipeline.state.filters.enumerated()), id: \.offset) { _, filter in
                    HStack(spacing: 5) {
                        Text(tab.filterDescription(filter))
                            .font(.system(size: 10, design: .monospaced))
                            .lineLimit(1)
                        Button {
                            tab.removeFilter(filter)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 8, weight: .bold))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(
                        Capsule().fill(Color.accentColor.opacity(0.12))
                    )
                    .overlay(
                        Capsule().strokeBorder(Color.accentColor.opacity(0.28), lineWidth: 1)
                    )
                }

                Button("Clear") {
                    tab.clearFilters()
                }
                .buttonStyle(.link)
                .font(.system(size: 10))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
        }
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.55))
    }
}

struct ErrorBannerView: View {
    @ObservedObject var tab: TableTab
    let error: EngineError

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 3) {
                Text(error.message)
                    .font(.callout)
                    .lineLimit(4)
                    .textSelection(.enabled)

                if error.looksLikeCSVParseFailure || tab.source.kind.isCSVLike {
                    Text("Malformed CSV rows can often be skipped with ignore_errors.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 8)

            if tab.canRecoverCSV {
                Button("Retry with ignore_errors") {
                    tab.retryIgnoringCSVErrors()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }

            if tab.source.kind.supportsParseOptions {
                Button("Parse Options") {
                    tab.isParseOptionsPresented = true
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            Button {
                tab.dismissError()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
            }
            .buttonStyle(.borderless)
            .help("Dismiss")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color.orange.opacity(0.12))
    }
}
