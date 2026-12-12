import AppKit
import Combine
import Foundation
import ParqLensCLIKit

@MainActor
final class CLIToolInstallModel: ObservableObject {
    @Published private(set) var installedPath: URL?

    private let fileManager = FileManager.default

    init() {
        refresh()
    }

    var bundledHelperURL: URL {
        CLIInstallSupport.bundledHelperURL(appBundle: Bundle.main.bundleURL)
    }

    var isInstalled: Bool {
        installedPath != nil
    }

    func refresh() {
        var found: URL?
        for directory in [CLIInstallSupport.homebrewBin, CLIInstallSupport.usrLocalBin] {
            let candidate = directory.appendingPathComponent("parqlens")
            guard fileManager.fileExists(atPath: candidate.path) else { continue }
            let resolved = candidate.resolvingSymlinksInPath().standardizedFileURL
            if resolved.path == bundledHelperURL.standardizedFileURL.path {
                found = candidate
                break
            }
        }
        installedPath = found
    }

    func install() {
        refresh()
        let helper = bundledHelperURL
        guard fileManager.isExecutableFile(atPath: helper.path) else {
            showFailure(
                title: "CLI Helper Missing",
                message: "ParqLens.app does not contain Contents/Helpers/parqlens.",
                command: nil
            )
            return
        }

        guard let target = CLIInstallSupport.installTarget(
            homebrewBinExists: directoryExists(CLIInstallSupport.homebrewBin),
            homebrewBinWritable: directoryWritable(CLIInstallSupport.homebrewBin),
            usrLocalBinExists: directoryExists(CLIInstallSupport.usrLocalBin),
            usrLocalBinWritable: directoryWritable(CLIInstallSupport.usrLocalBin)
        ) else {
            showFailure(
                title: "No Command Line Tool Location",
                message: "Neither /opt/homebrew/bin nor /usr/local/bin exists.",
                command: CLIInstallSupport.installCommand(
                    helper: helper,
                    destination: URL(fileURLWithPath: "/usr/local/bin/parqlens")
                )
            )
            return
        }

        let destination = target.appendingPathComponent("parqlens")
        let command = CLIInstallSupport.installCommand(helper: helper, destination: destination)

        do {
            if directoryWritable(target) {
                try installLocally(helper: helper, destination: destination)
            } else if !runAsAdministrator(command: command) {
                showFailure(
                    title: "Couldn’t Install 'parqlens'",
                    message: "Administrator authorization was cancelled or failed.",
                    command: command
                )
                return
            }
            refresh()
            showSuccess(destination: destination)
        } catch {
            showFailure(
                title: "Couldn’t Install 'parqlens'",
                message: error.localizedDescription,
                command: command
            )
        }
    }

    func uninstall() {
        refresh()
        guard let destination = installedPath else { return }

        do {
            if directoryWritable(destination.deletingLastPathComponent()) {
                try fileManager.removeItem(at: destination)
            } else {
                let command = CLIInstallSupport.uninstallCommand(destination: destination)
                guard runAsAdministrator(command: command) else {
                    showFailure(
                        title: "Couldn’t Uninstall 'parqlens'",
                        message: "Administrator authorization was cancelled or failed.",
                        command: command
                    )
                    return
                }
            }
            refresh()
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = "Command Line Tool Removed"
            alert.informativeText = "Removed \(destination.path)."
            alert.runModal()
        } catch {
            showFailure(
                title: "Couldn’t Uninstall 'parqlens'",
                message: error.localizedDescription,
                command: CLIInstallSupport.uninstallCommand(destination: destination)
            )
        }
    }

    private func installLocally(helper: URL, destination: URL) throws {
        if fileManager.fileExists(atPath: destination.path) {
            let attributes = try? fileManager.attributesOfItem(atPath: destination.path)
            if attributes?[.type] as? FileAttributeType == .typeDirectory {
                throw NSError(
                    domain: "com.parqlens.cli",
                    code: 1,
                    userInfo: [
                        NSLocalizedDescriptionKey: "A directory already exists at \(destination.path).",
                    ]
                )
            }
            try fileManager.removeItem(at: destination)
        }
        try fileManager.createSymbolicLink(at: destination, withDestinationURL: helper)
    }

    private func directoryExists(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    private func directoryWritable(_ url: URL) -> Bool {
        directoryExists(url) && fileManager.isWritableFile(atPath: url.path)
    }

    private func runAsAdministrator(command: String) -> Bool {
        let escaped = command
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let source = "do shell script \"\(escaped)\" with administrator privileges"
        var error: NSDictionary?
        _ = NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error {
            NSLog("ParqLens CLI install authorization failed: %@", error)
            return false
        }
        return true
    }

    private func showSuccess(destination: URL) {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "Command Line Tool Installed"
        alert.informativeText = """
        Installed at:
        \(destination.path)

        Try:
        parqlens data.parquet
        cat events.jsonl | parqlens
        """
        alert.runModal()
    }

    private func showFailure(title: String, message: String, command: String?) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message

        if let command {
            let field = NSTextField(labelWithString: command)
            field.font = NSFont.monospacedSystemFont(ofSize: 10, weight: .regular)
            field.isSelectable = true
            field.lineBreakMode = .byTruncatingMiddle
            field.frame = NSRect(x: 0, y: 0, width: 520, height: 42)
            alert.accessoryView = field
            alert.addButton(withTitle: "OK")
            alert.addButton(withTitle: "Copy Command")
            let response = alert.runModal()
            if response == .alertSecondButtonReturn {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command, forType: .string)
            }
        } else {
            alert.addButton(withTitle: "OK")
            alert.runModal()
        }
    }
}
