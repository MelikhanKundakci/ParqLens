import ParqLensCore
import SwiftUI
import UniformTypeIdentifiers

struct SQLScratchpadView: View {
    @ObservedObject var workspace: WorkspaceModel
    @ObservedObject var scratchpad: SQLScratchpadModel
    @State private var isDropTargeted = false
    @State private var keyMonitor: EventMonitorToken?

    init(workspace: WorkspaceModel) {
        _workspace = ObservedObject(wrappedValue: workspace)
        _scratchpad = ObservedObject(wrappedValue: workspace.scratchpad)
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()

            HStack(spacing: 0) {
                viewsSidebar
                    .frame(width: 190)
                Divider()
                editorAndResults
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6]))
                    .padding(4)
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            workspace.handleScratchpadDrop(providers: providers)
        }
        .onAppear {
            installCommandReturnMonitor()
        }
        .onDisappear {
            keyMonitor = nil
        }
    }

    private func installCommandReturnMonitor() {
        guard keyMonitor == nil else { return }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { event in
            guard event.modifierFlags.contains(.command),
                  event.keyCode == 36 || event.keyCode == 76 else {
                return event
            }
            let handled = MainActor.assumeIsolated { () -> Bool in
                workspace.executeScratchpad()
                return true
            }
            return handled ? nil : event
        }) {
            keyMonitor = EventMonitorToken(token: monitor)
        }
    }

    private var toolbar: some View {
        HStack(spacing: 12) {
            Label("SQL Scratchpad", systemImage: "terminal")
                .font(.system(size: 12, weight: .semibold))

            Text("Read-only SQL · ⌘Enter to run")
                .font(.caption)
                .foregroundStyle(.secondary)

            Spacer()

            if let milliseconds = scratchpad.executionMilliseconds {
                Text("\(String(format: "%.0f", milliseconds)) ms")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            if let rowCount = scratchpad.rowCount {
                Text("\(rowCount.formatted()) rows")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            if let message = scratchpad.exportMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if scratchpad.isRunning {
                ProgressView()
                    .controlSize(.mini)
            }
            if let streamingStatus = scratchpad.streamingStatus {
                HStack(spacing: 5) {
                    ProgressView()
                        .controlSize(.mini)
                    Text(streamingStatus)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Menu("Export") {
                ForEach(ExportFormat.allCases) { format in
                    Button(format.displayName) {
                        scratchpad.exportResult(format: format)
                    }
                }
            }
            .disabled(!canExportResult)
            .help(
                canExportResult
                    ? "Export SELECT/WITH results"
                    : "Metadata previews (SUMMARIZE, DESCRIBE, SHOW) are not exportable"
            )
            .menuStyle(.borderlessButton)
            .frame(width: 70)

            Button {
                workspace.executeScratchpad()
            } label: {
                Label("Run", systemImage: "play.fill")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)

            Button {
                workspace.isScratchpadPresented = false
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
            }
            .buttonStyle(.borderless)
            .help("Close SQL Scratchpad (⌘J)")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.bar)
    }

    private var canExportResult: Bool {
        scratchpad.resultModel?.descriptor.kind == .tabular
    }

    private var viewsSidebar: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("REGISTERED VIEWS")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.top, 8)

            if scratchpad.registeredViews.isEmpty {
                Text("Run a query to register every open file tab as a view. Drop files here to add more.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(scratchpad.registeredViews) { view in
                            VStack(alignment: .leading, spacing: 1) {
                                Text(view.alias)
                                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                                Text(view.displayName)
                                    .font(.system(size: 9))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                    }
                }
            }

            if !scratchpad.extraCandidates.isEmpty {
                Text("DROPPED FILES · registered on next Run")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                ForEach(Array(scratchpad.extraCandidates.enumerated()), id: \.offset) { _, candidate in
                    Text(candidate.displayName)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Spacer(minLength: 4)
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.5))
    }

    private var editorAndResults: some View {
        VStack(spacing: 0) {
            TextEditor(text: $scratchpad.sqlText)
                .font(.system(size: 12, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(6)
                .frame(minHeight: 68, idealHeight: 86, maxHeight: 110)
                .background(Color(nsColor: .textBackgroundColor))

            if let error = scratchpad.error {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(error.message)
                        .font(.caption)
                        .lineLimit(3)
                        .textSelection(.enabled)
                    Spacer()
                }
                .padding(8)
                .background(Color.orange.opacity(0.12))
            }

            Divider()

            ZStack {
                if let result = scratchpad.resultModel {
                    ScratchpadResultGridView(model: result)
                        .id(result.id)
                } else {
                    ContentUnavailableView(
                        "No query result",
                        systemImage: "tablecells",
                        description: Text("Write SQL against the registered views and press ⌘Enter.")
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct ScratchpadResultGridView: View {
    @ObservedObject var model: ScratchpadResultModel

    var body: some View {
        ZStack(alignment: .topLeading) {
            VirtualizedGridView(model: model)

            if let error = model.error {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(error.message)
                        .font(.caption)
                        .lineLimit(3)
                    Spacer()
                }
                .padding(8)
                .background(Color.orange.opacity(0.12))
            }
        }
    }
}
