import AppKit
import Foundation
import ParqLensCLIKit
import ParqLensCore
import UniformTypeIdentifiers

@MainActor
final class WorkspaceModel: ObservableObject {
    @Published private(set) var tabs: [TableTab] = []
    @Published var selectedTabID: UUID?
    @Published var isDropTargeted = false
    @Published var openErrorMessage: String?
    @Published var isCommandPalettePresented = false
    @Published var isScratchpadPresented = false
    @Published private(set) var recentFiles: [RecentFile] = []
    let scratchpad = SQLScratchpadModel()
    private let recentFilesStore = RecentFilesStore()

    init() {
        recentFiles = recentFilesStore.load()
    }

    func refreshRecentFiles() {
        let loaded = recentFilesStore.load()
        if loaded != recentFiles {
            recentFiles = loaded
        }
    }

    func clearRecentFiles() {
        recentFilesStore.clear()
        recentFiles = []
    }

    func toggleScratchpad() {
        isScratchpadPresented.toggle()
        if isScratchpadPresented {
            scratchpad.prepareDefaultSQLIfEmpty(candidates: scratchpadCandidates)
        }
    }

    var scratchpadCandidates: [ScratchpadViewCandidate] {
        tabs.compactMap(\.scratchpadCandidate)
    }

    func executeScratchpad() {
        isScratchpadPresented = true
        scratchpad.prepareDefaultSQLIfEmpty(candidates: scratchpadCandidates)
        scratchpad.execute(candidates: scratchpadCandidates)
    }

    func handleScratchpadDrop(providers: [NSItemProvider]) -> Bool {
        var accepted = false

        for provider in providers {
            guard provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) else {
                continue
            }
            accepted = true
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { [weak self] item, _ in
                let url: URL?
                switch item {
                case let data as Data:
                    url = URL(dataRepresentation: data, relativeTo: nil)
                case let nsURL as NSURL:
                    url = nsURL as URL
                case let string as String:
                    url = URL(string: string)
                default:
                    url = nil
                }
                guard let url else { return }
                Task { @MainActor [weak self] in
                    self?.scratchpad.addFiles(urls: [url])
                }
            }
        }
        return accepted
    }

    func shutdownAll() {
        for tab in tabs {
            tab.shutdown()
        }
        scratchpad.shutdown()
    }

    var activeTab: TableTab? {
        guard let selectedTabID else { return tabs.first }
        return tabs.first { $0.id == selectedTabID }
    }

    func open(urls: [URL]) {
        var lastOpened: TableTab?
        var openedURLs: [URL] = []

        for url in urls {
            let standardizedURL = url.standardizedFileURL
            guard let kind = DataSourceKind.detect(from: standardizedURL) else {
                let error = DataSourceError.unsupportedFileType(standardizedURL.pathExtension)
                openErrorMessage = error.localizedDescription
                continue
            }

            openedURLs.append(standardizedURL)

            if let existing = tabs.first(where: { $0.source.url.standardizedFileURL == standardizedURL }) {
                selectedTabID = existing.id
                lastOpened = existing
                continue
            }

            let tab = TableTab(source: DataSource(url: standardizedURL, kind: kind))
            tabs.append(tab)
            selectedTabID = tab.id
            lastOpened = tab
        }

        if let lastOpened {
            selectedTabID = lastOpened.id
        }

        for url in openedURLs where !TemporaryImportStore.isTemporaryImport(url) {
            recentFilesStore.record(url)
        }
        if !openedURLs.isEmpty {
            recentFiles = recentFilesStore.load()
        }
    }

    func close(_ tab: TableTab) {
        guard let index = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        tab.shutdown()
        tabs.remove(at: index)

        if selectedTabID == tab.id {
            if tabs.indices.contains(index) {
                selectedTabID = tabs[index].id
            } else {
                selectedTabID = tabs.last?.id
            }
        }
    }

    func closeActiveTab() {
        guard let activeTab else { return }
        close(activeTab)
    }

    func presentOpenPanel() {
        let panel = NSOpenPanel()
        panel.title = "Open Tabular Data"
        panel.message = "Choose a CSV, TSV, JSONL, Parquet, SQLite, or DuckDB file."
        panel.prompt = "Open"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = Self.allowedContentTypes

        guard panel.runModal() == .OK else { return }
        open(urls: panel.urls)
    }

    func handleDrop(providers: [NSItemProvider]) -> Bool {
        var acceptedAny = false

        for provider in providers {
            guard provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) else {
                continue
            }
            acceptedAny = true

            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { [weak self] item, _ in
                let url: URL?
                switch item {
                case let data as Data:
                    url = URL(dataRepresentation: data, relativeTo: nil)
                case let nsURL as NSURL:
                    url = nsURL as URL
                case let string as String:
                    url = URL(string: string)
                default:
                    url = nil
                }

                guard let url else { return }
                Task { @MainActor [weak self] in
                    self?.open(urls: [url])
                }
            }
        }

        return acceptedAny
    }

    private static var allowedContentTypes: [UTType] {
        let extensions = ["csv", "tsv", "jsonl", "ndjson", "parquet", "sqlite", "sqlite3", "db", "duckdb"]
        let types = extensions.compactMap { UTType(filenameExtension: $0) }
        return types.isEmpty ? [.data] : types
    }
}
