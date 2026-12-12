import Foundation

public enum CLIInstallSupport {
    public static let helperRelativePath = "Contents/Helpers/parqlens"
    public static let homebrewBin = URL(fileURLWithPath: "/opt/homebrew/bin", isDirectory: true)
    public static let usrLocalBin = URL(fileURLWithPath: "/usr/local/bin", isDirectory: true)

    public static func bundledHelperURL(appBundle: URL) -> URL {
        appBundle.appendingPathComponent(helperRelativePath)
    }

    public static func appBundleContainingHelper(executable: URL) -> URL? {
        let resolved = executable.resolvingSymlinksInPath().standardizedFileURL
        guard resolved.lastPathComponent == "parqlens",
              resolved.path.contains("/Contents/Helpers/"),
              let appRange = resolved.path.range(of: ".app", options: .backwards) else {
            return nil
        }

        let appURL = URL(fileURLWithPath: String(resolved.path[..<appRange.upperBound]))
        guard FileManager.default.fileExists(atPath: appURL.path) else { return nil }
        return appURL
    }

    /// Prefer a writable Homebrew bin, then a writable /usr/local/bin.
    /// If neither is writable, choose the existing target that needs elevation,
    /// preferring Homebrew when present.
    public static func installTarget(
        homebrewBinExists: Bool,
        homebrewBinWritable: Bool,
        usrLocalBinExists: Bool,
        usrLocalBinWritable: Bool
    ) -> URL? {
        if homebrewBinExists, homebrewBinWritable {
            return homebrewBin
        }
        if usrLocalBinExists, usrLocalBinWritable {
            return usrLocalBin
        }
        if homebrewBinExists {
            return homebrewBin
        }
        if usrLocalBinExists {
            return usrLocalBin
        }
        return nil
    }

    public static func installCommand(helper: URL, destination: URL) -> String {
        "/bin/ln -sfn \(shellQuote(helper.path)) \(shellQuote(destination.path))"
    }

    public static func uninstallCommand(destination: URL) -> String {
        "/bin/rm -f \(shellQuote(destination.path))"
    }

    public static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
