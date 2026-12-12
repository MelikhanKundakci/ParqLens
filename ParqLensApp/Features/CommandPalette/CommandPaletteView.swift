import ParqLensCore
import SwiftUI

struct CommandPaletteAction: Identifiable {
    let id: String
    let title: String
    let subtitle: String?
    let systemImage: String
    let perform: () -> Void
}

struct CommandPaletteView: View {
    @ObservedObject var workspace: WorkspaceModel

    @State private var query = ""
    @State private var selection = 0

    private var actions: [CommandPaletteAction] {
        guard let tab = workspace.activeTab else { return [] }
        var result: [CommandPaletteAction] = []

        let columns = tab.schema?.columns ?? []
        for column in columns {
            result.append(
                CommandPaletteAction(
                    id: "jump-\(column.name)",
                    title: "Jump to Column: \(column.name)",
                    subtitle: column.typeName,
                    systemImage: "arrow.right.to.line"
                ) {
                    tab.focusColumn(named: column.name)
                }
            )
        }

        for column in columns {
            let hidden = tab.pipeline.state.hiddenColumns.contains(column.name)
            result.append(
                CommandPaletteAction(
                    id: "visibility-\(column.name)",
                    title: "\(hidden ? "Show" : "Hide") Column: \(column.name)",
                    subtitle: column.typeName,
                    systemImage: hidden ? "eye" : "eye.slash"
                ) {
                    tab.toggleColumnVisibility(column.name)
                }
            )
        }

        if let activeColumn = tab.activeColumn {
            result.append(
                CommandPaletteAction(
                    id: "frequency",
                    title: "Open Frequency Table: \(activeColumn.name)",
                    subtitle: "VisiData-style value counts",
                    systemImage: "chart.bar.xaxis"
                ) {
                    tab.presentFrequencyTable()
                }
            )
        }

        result.append(
            CommandPaletteAction(
                id: "inspector",
                title: tab.isInspectorVisible ? "Close Column Inspector" : "Open Column Inspector",
                subtitle: "SUMMARIZE + Swift Charts",
                systemImage: "sidebar.trailing"
            ) {
                tab.toggleInspector()
            }
        )
        result.append(
            CommandPaletteAction(
                id: "scratchpad",
                title: workspace.isScratchpadPresented ? "Close SQL Scratchpad" : "Open SQL Scratchpad",
                subtitle: "Cross-file SQL over open tabs",
                systemImage: "terminal"
            ) {
                workspace.toggleScratchpad()
            }
        )
        result.append(
            CommandPaletteAction(
                id: "parse-options",
                title: "Edit Parse Options",
                subtitle: tab.source.kind.displayName,
                systemImage: "slider.horizontal.3"
            ) {
                tab.isParseOptionsPresented = true
            }
        )
        result.append(
            CommandPaletteAction(
                id: "copy-sql",
                title: "Copy Active SQL",
                subtitle: "Current filtered view",
                systemImage: "doc.on.doc"
            ) {
                tab.copyActiveSQL()
            }
        )

        for format in ExportFormat.allCases {
            result.append(
                CommandPaletteAction(
                    id: "export-\(format.rawValue)",
                    title: "Export \(format.displayName)",
                    subtitle: "Active filtered grid",
                    systemImage: "square.and.arrow.up"
                ) {
                    tab.exportGrid(format: format)
                }
            )
        }

        result.append(
            CommandPaletteAction(
                id: "copy-cell",
                title: "Copy Active Cell",
                subtitle: "Plain / pretty value",
                systemImage: "doc.on.clipboard"
            ) {
                tab.copyActiveCellToPasteboard()
            }
        )

        return result
    }

    private var visibleActions: [CommandPaletteAction] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return actions }
        return actions
            .compactMap { action -> (CommandPaletteAction, Int)? in
                let haystack = action.title + " " + (action.subtitle ?? "")
                guard let score = Self.fuzzyScore(query: trimmed, candidate: haystack) else {
                    return nil
                }
                return (action, score)
            }
            .sorted { $0.1 > $1.1 }
            .map(\.0)
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.32)
                .ignoresSafeArea()
                .onTapGesture {
                    close()
                }

            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    PaletteSearchField(
                        text: $query,
                        placeholder: "Search actions…",
                        onMove: moveSelection,
                        onSubmit: executeSelection,
                        onCancel: close
                    )
                    .frame(height: 24)
                    Text("⌘K")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)

                Divider()

                if visibleActions.isEmpty {
                    ContentUnavailableView(
                        "No matching actions",
                        systemImage: "magnifyingglass",
                        description: Text("Try a column name or “export”.")
                    )
                    .frame(height: 260)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            VStack(spacing: 2) {
                                ForEach(Array(visibleActions.enumerated()), id: \.element.id) { index, action in
                                    actionRow(action, index: index)
                                        .id(action.id)
                                }
                            }
                            .padding(6)
                        }
                        .frame(height: 360)
                        .onChange(of: selection) { _, newValue in
                            let actions = visibleActions
                            guard newValue >= 0, newValue < actions.count else { return }
                            withAnimation(.easeOut(duration: 0.08)) {
                                proxy.scrollTo(actions[newValue].id, anchor: .center)
                            }
                        }
                    }
                }

                Divider()

                HStack {
                    Text("↑/↓ navigate  •  Enter run  •  Esc close")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                    Spacer()
                    Text("\(visibleActions.count) actions")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
            }
            .frame(width: 640)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.7), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.28), radius: 24, y: 8)
        }
        .onAppear {
            selection = 0
        }
        .onChange(of: query) { _, _ in
            selection = 0
        }
    }

    private func actionRow(_ action: CommandPaletteAction, index: Int) -> some View {
        let isSelected = index == min(selection, max(visibleActions.count - 1, 0))

        return HStack(spacing: 10) {
            Image(systemName: action.systemImage)
                .frame(width: 18)
                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(action.title)
                    .font(.system(size: 12, weight: .medium))
                if let subtitle = action.subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if isSelected {
                Text("↩")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(isSelected ? Color.accentColor.opacity(0.15) : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            selection = index
            executeSelection()
        }
    }

    private func moveSelection(by delta: Int) {
        let count = visibleActions.count
        guard count > 0 else { return }
        selection = min(max(selection + delta, 0), count - 1)
    }

    private func executeSelection() {
        let actions = visibleActions
        guard !actions.isEmpty else { return }
        let index = min(max(selection, 0), actions.count - 1)
        let action = actions[index]
        close()
        action.perform()
    }

    private func close() {
        workspace.isCommandPalettePresented = false
    }

    private static func fuzzyScore(query: String, candidate: String) -> Int? {
        let queryCharacters = Array(query.lowercased())
        let candidateCharacters = Array(candidate.lowercased())
        guard !queryCharacters.isEmpty else { return 0 }

        var score = 0
        var queryIndex = 0
        var previousMatch = -2
        for (index, character) in candidateCharacters.enumerated() {
            guard queryIndex < queryCharacters.count else { break }
            if character == queryCharacters[queryIndex] {
                score += (index == previousMatch + 1) ? 3 : 1
                if index == 0 || candidateCharacters[index - 1] == " " {
                    score += 2
                }
                previousMatch = index
                queryIndex += 1
            }
        }
        return queryIndex == queryCharacters.count ? score : nil
    }
}
