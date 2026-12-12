import AppKit
import SwiftUI

@main
struct ParqLensApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var workspace = WorkspaceModel()
    @StateObject private var cliInstaller = CLIToolInstallModel()

    var body: some Scene {
        Window("ParqLens", id: "main") {
            MainWindowView(workspace: workspace)
                .onOpenURL { url in
                    workspace.open(urls: [url])
                }
                .onAppear {
                    appDelegate.connect(workspace: workspace)
                }
        }
        .defaultSize(width: 1280, height: 800)
        .commands {
            CommandGroup(after: .appInfo) {
                Divider()
                Button(
                    cliInstaller.isInstalled
                        ? "Reinstall 'parqlens' Command Line Tool…"
                        : "Install 'parqlens' Command Line Tool…"
                ) {
                    cliInstaller.install()
                }
                if cliInstaller.isInstalled, let installedPath = cliInstaller.installedPath {
                    Button("Uninstall 'parqlens' Command Line Tool") {
                        cliInstaller.uninstall()
                    }
                    Button("Installed: \(installedPath.path)") {}
                        .disabled(true)
                }
            }

            CommandGroup(replacing: .newItem) {
                Button("Open…") {
                    workspace.presentOpenPanel()
                }
                .keyboardShortcut("o", modifiers: .command)
            }

            CommandMenu("Table") {
                Button("Focus Search") {
                    workspace.activeTab?.requestSearchFocus()
                }
                .keyboardShortcut("f", modifiers: .command)

                Button("Command Palette") {
                    workspace.isCommandPalettePresented = true
                }
                .keyboardShortcut("k", modifiers: .command)

                Button("Toggle Column Inspector") {
                    workspace.activeTab?.toggleInspector()
                }
                .keyboardShortcut("i", modifiers: .command)

                Button("Toggle SQL Scratchpad") {
                    workspace.toggleScratchpad()
                }
                .keyboardShortcut("j", modifiers: .command)

                Button("Run SQL") {
                    workspace.executeScratchpad()
                }
                .keyboardShortcut(.return, modifiers: .command)

                Button("Open Frequency Table") {
                    workspace.activeTab?.presentFrequencyTable()
                }
                .disabled(workspace.activeTab == nil)

                Button("Reload File") {
                    workspace.activeTab?.reloadAll()
                }
                .keyboardShortcut("r", modifiers: .command)

                Divider()

                Button("Close Tab") {
                    workspace.closeActiveTab()
                }
                .keyboardShortcut("w", modifiers: [.command, .shift])
                .disabled(workspace.activeTab == nil)
            }
        }
    }
}
