import AppKit
import Foundation

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private weak var workspace: WorkspaceModel?
    private var pendingURLs: [URL] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        let fileArguments = CommandLine.arguments
            .dropFirst()
            .filter { !$0.hasPrefix("-") && FileManager.default.fileExists(atPath: $0) }
            .map { URL(fileURLWithPath: $0).standardizedFileURL }

        if !fileArguments.isEmpty {
            pendingURLs.append(contentsOf: fileArguments)
        }
        flushPendingURLsIfPossible()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if let workspace {
            workspace.open(urls: urls)
        } else {
            pendingURLs.append(contentsOf: urls)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationWillTerminate(_ notification: Notification) {
        workspace?.shutdownAll()
    }

    func connect(workspace: WorkspaceModel) {
        self.workspace = workspace
        flushPendingURLsIfPossible()
    }

    private func flushPendingURLsIfPossible() {
        guard let workspace, !pendingURLs.isEmpty else { return }
        let urls = pendingURLs
        pendingURLs.removeAll()

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 150_000_000)
            workspace.open(urls: urls)
        }
    }
}
