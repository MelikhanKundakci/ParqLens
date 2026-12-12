import AppKit
import ParqLensCore
import SwiftUI
import UniformTypeIdentifiers

struct MainWindowView: View {
    @ObservedObject var workspace: WorkspaceModel

    var body: some View {
        VStack(spacing: 0) {
            TabStripView(workspace: workspace)
            Divider()

            if let tab = workspace.activeTab {
                TableTabView(tab: tab, workspace: workspace)
                    .id(tab.id)
            } else {
                WelcomeView(workspace: workspace)
            }
        }
        .frame(minWidth: 960, minHeight: 600)
        .onDrop(of: [.fileURL], isTargeted: $workspace.isDropTargeted) { providers in
            workspace.handleDrop(providers: providers)
        }
        .overlay {
            if workspace.isDropTargeted {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(
                        Color.accentColor,
                        style: StrokeStyle(lineWidth: 2, dash: [8, 5])
                    )
                    .padding(6)
                    .allowsHitTesting(false)
            }
        }
        .overlay {
            if workspace.isCommandPalettePresented {
                CommandPaletteView(workspace: workspace)
                    .transition(.opacity)
                    .zIndex(10)
            }
        }
        .alert(
            "Couldn’t Open File",
            isPresented: Binding(
                get: { workspace.openErrorMessage != nil },
                set: { newValue in
                    if !newValue { workspace.openErrorMessage = nil }
                }
            )
        ) {
            Button("OK", role: .cancel) {
                workspace.openErrorMessage = nil
            }
        } message: {
            Text(workspace.openErrorMessage ?? "")
        }
    }
}

struct TabStripView: View {
    @ObservedObject var workspace: WorkspaceModel

    var body: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(workspace.tabs) { tab in
                        tabChip(tab)
                    }
                }
                .padding(.vertical, 5)
            }

            Spacer(minLength: 8)

            Button {
                workspace.presentOpenPanel()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .semibold))
            }
            .buttonStyle(.borderless)
            .help("Open file (⌘O)")
        }
        .padding(.horizontal, 10)
        .frame(height: 38)
        .background(.bar)
    }

    private func tabChip(_ tab: TableTab) -> some View {
        let isSelected = workspace.activeTab?.id == tab.id

        return HStack(spacing: 6) {
            Button {
                workspace.selectedTabID = tab.id
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: iconName(for: tab.source.kind))
                        .font(.system(size: 11))
                    Text(tab.source.displayName)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: 190, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(tab.source.url.path)

            Button {
                workspace.close(tab)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Close tab")
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(isSelected ? Color.accentColor.opacity(0.16) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(
                    isSelected ? Color.accentColor.opacity(0.45) : Color.clear,
                    lineWidth: 1
                )
        )
        .contentShape(Rectangle())
        .onTapGesture {
            workspace.selectedTabID = tab.id
        }
    }

    private func iconName(for kind: DataSourceKind) -> String {
        switch kind {
        case .csv, .tsv: return "tablecells"
        case .jsonl: return "curlybraces"
        case .parquet: return "square.stack.3d.up"
        case .sqlite: return "cylinder.split.1x2"
        case .duckdb: return "bird"
        }
    }
}

struct WelcomeView: View {
    @ObservedObject var workspace: WorkspaceModel

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                hero
                dropZone
                if !workspace.recentFiles.isEmpty {
                    recentCard
                }
                shortcutsCard
            }
            .frame(maxWidth: 760)
            .padding(.horizontal, 36)
            .padding(.vertical, 32)
            .frame(maxWidth: .infinity)
        }
        .background(Color(nsColor: .underPageBackgroundColor))
        .onAppear {
            workspace.refreshRecentFiles()
        }
    }

    private var hero: some View {
        VStack(spacing: 10) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 72, height: 72)
                .shadow(color: .black.opacity(0.18), radius: 12, y: 5)

            Text("ParqLens")
                .font(.system(size: 30, weight: .semibold, design: .rounded))
                .tracking(-0.5)

            Text("Fast, native exploration for local tabular data")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
        }
    }

    private var dropZone: some View {
        VStack(spacing: 10) {
            Image(systemName: workspace.isDropTargeted ? "arrow.down.doc.fill" : "arrow.down.doc")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(workspace.isDropTargeted ? Color.accentColor : Color.secondary)

            Text(workspace.isDropTargeted ? "Drop to open" : "Drop files here")
                .font(.system(size: 15, weight: .medium))

            Text("Parquet · CSV · TSV · JSONL/NDJSON · SQLite · DuckDB")
                .font(.caption)
                .foregroundStyle(.secondary)

            Button("Open Files…") {
                workspace.presentOpenPanel()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(workspace.isDropTargeted ? 0.9 : 0.55))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(
                    workspace.isDropTargeted ? Color.accentColor : Color(nsColor: .separatorColor),
                    style: StrokeStyle(
                        lineWidth: workspace.isDropTargeted ? 2 : 1,
                        dash: workspace.isDropTargeted ? [] : [6, 4]
                    )
                )
        )
        .animation(.easeOut(duration: 0.12), value: workspace.isDropTargeted)
    }

    private var recentCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Recent Files")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Button("Clear Recent") {
                    workspace.clearRecentFiles()
                }
                .buttonStyle(.link)
                .font(.caption)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Divider()

            VStack(spacing: 1) {
                ForEach(workspace.recentFiles.prefix(8)) { file in
                    recentRow(file)
                }
            }
            .padding(.vertical, 4)
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 1)
        )
    }

    private func recentRow(_ file: RecentFile) -> some View {
        let kind = DataSourceKind.detect(from: file.url)

        return Button {
            workspace.open(urls: [file.url])
        } label: {
            HStack(spacing: 10) {
                Image(systemName: iconName(for: kind))
                    .font(.system(size: 13))
                    .frame(width: 20)
                    .foregroundStyle(.secondary)

                VStack(alignment: .leading, spacing: 1) {
                    Text(file.url.lastPathComponent)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                    Text((file.url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer()

                if let kind {
                    Text(kind.displayName)
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.secondary.opacity(0.10)))
                }

                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(file.url.path)
    }

    private var shortcutsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Keyboard")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
                .tracking(0.6)

            Grid(horizontalSpacing: 20, verticalSpacing: 9) {
                GridRow {
                    shortcut("⌘O", "Open")
                    shortcut("f", "Frequency Table")
                    shortcut("/", "Search")
                }
                GridRow {
                    shortcut("⌘K", "Command Palette")
                    shortcut("⌘J", "SQL Scratchpad")
                    shortcut("⌘I", "Inspector")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 1)
        )
    }

    private func shortcut(_ keys: String, _ label: String) -> some View {
        HStack(spacing: 7) {
            Text(keys)
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(
                    RoundedRectangle(cornerRadius: 5)
                        .fill(Color(nsColor: .controlBackgroundColor))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 5)
                        .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
                )
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func iconName(for kind: DataSourceKind?) -> String {
        switch kind {
        case .csv, .tsv: return "tablecells"
        case .jsonl: return "curlybraces"
        case .parquet: return "square.stack.3d.up"
        case .sqlite: return "cylinder.split.1x2"
        case .duckdb: return "bird"
        case nil: return "doc"
        }
    }
}
