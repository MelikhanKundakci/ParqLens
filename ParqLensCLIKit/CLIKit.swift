import Foundation

public enum CLIVersion {
    public static let fallback = "0.0.0-dev"

    public static func version(in bundle: Bundle = .main) -> String {
        guard let value = bundle.infoDictionary?["CFBundleShortVersionString"] as? String,
              !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return fallback
        }
        return value
    }

    public static var version: String {
        version(in: .main)
    }
}

public enum StdinFormat: String, Sendable, CaseIterable {
    case csv
    case tsv
    case jsonl

    public var fileExtension: String {
        rawValue
    }

    public var displayName: String {
        switch self {
        case .csv: return "CSV"
        case .tsv: return "TSV"
        case .jsonl: return "JSONL"
        }
    }
}

public enum StdinFormatDetector {
    public static func detect(_ data: Data) -> StdinFormat {
        var bytes = Array(data.prefix(256 * 1024))
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) {
            bytes.removeFirst(3)
        }

        guard let first = bytes.first(where: { !isWhitespace($0) }) else {
            return .csv
        }
        if first == 0x7B || first == 0x5B {
            return .jsonl
        }

        var tabs = 0
        var commas = 0
        for byte in bytes {
            if byte == 0x09 { tabs += 1 }
            if byte == 0x2C { commas += 1 }
        }
        return tabs > commas ? .tsv : .csv
    }

    private static func isWhitespace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D
    }
}

public struct CLIInvocation: Sendable, Equatable {
    public let paths: [URL]
    public let format: StdinFormat?
    public let showHelp: Bool
    public let showVersion: Bool
    public let readsStandardInput: Bool

    public init(
        paths: [URL],
        format: StdinFormat?,
        showHelp: Bool,
        showVersion: Bool,
        readsStandardInput: Bool
    ) {
        self.paths = paths
        self.format = format
        self.showHelp = showHelp
        self.showVersion = showVersion
        self.readsStandardInput = readsStandardInput
    }
}

public enum CLIError: Error, LocalizedError, Equatable {
    case missingFormatValue
    case unsupportedFormat(String)
    case unknownOption(String)
    case missingApp
    case launchFailed(String)

    public var errorDescription: String? {
        switch self {
        case .missingFormatValue:
            return "--format requires csv, tsv, or jsonl."
        case .unsupportedFormat(let value):
            return "Unsupported stdin format “\(value)”. Use csv, tsv, or jsonl."
        case .unknownOption(let option):
            return "Unknown option “\(option)”."
        case .missingApp:
            return "Could not find ParqLens.app. Set PARQLENS_APP to its path."
        case .launchFailed(let message):
            return "Could not open ParqLens: \(message)"
        }
    }
}

public enum CLIInvocationParser {
    public static func parse(
        arguments: [String],
        stdinIsPipe: Bool
    ) throws -> CLIInvocation {
        var paths: [URL] = []
        var format: StdinFormat?
        var showHelp = false
        var showVersion = false
        var parsingOptions = true
        var index = 0

        while index < arguments.count {
            let argument = arguments[index]

            if parsingOptions, argument == "--" {
                parsingOptions = false
                index += 1
                continue
            }

            if parsingOptions, argument == "--help" || argument == "-h" {
                showHelp = true
                index += 1
                continue
            }

            if parsingOptions, argument == "--version" || argument == "-v" {
                showVersion = true
                index += 1
                continue
            }

            if parsingOptions, argument == "--format" {
                guard index + 1 < arguments.count else {
                    throw CLIError.missingFormatValue
                }
                let value = arguments[index + 1]
                guard let parsed = StdinFormat(rawValue: value.lowercased()) else {
                    throw CLIError.unsupportedFormat(value)
                }
                format = parsed
                index += 2
                continue
            }

            if parsingOptions, argument.hasPrefix("--format=") {
                let value = String(argument.dropFirst("--format=".count))
                guard let parsed = StdinFormat(rawValue: value.lowercased()) else {
                    throw CLIError.unsupportedFormat(value)
                }
                format = parsed
                index += 1
                continue
            }

            if parsingOptions, argument.hasPrefix("-"), argument != "-" {
                throw CLIError.unknownOption(argument)
            }

            let url = URL(fileURLWithPath: argument).standardizedFileURL
            paths.append(url)
            index += 1
        }

        let readsStandardInput = paths.isEmpty && stdinIsPipe
        return CLIInvocation(
            paths: paths,
            format: format,
            showHelp: showHelp,
            showVersion: showVersion,
            readsStandardInput: readsStandardInput
        )
    }
}

public enum TemporaryImportStore {
    public static let directoryName = "ParqLensCLI"

    public static var directoryURL: URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent(directoryName, isDirectory: true)
    }

    public static func makeTemporaryURL(format: StdinFormat) throws -> URL {
        let directory = directoryURL
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        return directory.appendingPathComponent(
            "stdin-\(UUID().uuidString).\(format.fileExtension)"
        )
    }

    public static func isTemporaryImport(_ url: URL) -> Bool {
        let directoryPath = directoryURL.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        return path.hasPrefix(directoryPath + "/")
    }

    public static func removeTemporaryImport(_ url: URL) {
        guard isTemporaryImport(url) else { return }
        try? FileManager.default.removeItem(at: url)
    }
}

public enum CLIHelp {
    public static let text = """
    parqlens \(CLIVersion.version) — open tabular data in ParqLens

    USAGE
      parqlens <path1> [path2 ...]
      cat data.jsonl | parqlens [--format jsonl]

    OPTIONS
      --format csv|tsv|jsonl   Force stdin format (auto-detected by default)
      -h, --help               Show this help
      -v, --version            Show the version

    Paths are resolved to absolute paths. Stdin is streamed to a temporary file
    in \(TemporaryImportStore.directoryURL.path), which ParqLens removes when the
    tab closes or the app terminates.
    """
}

public enum ParqLensLocator {
    public static func appBundle(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL? {
        let fileManager = FileManager.default

        if let configured = environment["PARQLENS_APP"], !configured.isEmpty {
            let url = URL(fileURLWithPath: configured).standardizedFileURL
            if fileManager.fileExists(atPath: url.path) {
                return url
            }
        }

        let executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
            .resolvingSymlinksInPath()

        if let containingApp = CLIInstallSupport.appBundleContainingHelper(executable: executableURL) {
            return containingApp
        }

        let executableDirectory = executableURL.deletingLastPathComponent()
        let candidates = [
            executableDirectory.appendingPathComponent("ParqLens.app"),
            URL(fileURLWithPath: "/Applications/ParqLens.app"),
            fileManager.homeDirectoryForCurrentUser
                .appendingPathComponent("Applications/ParqLens.app"),
            URL(fileURLWithPath: fileManager.currentDirectoryPath)
                .appendingPathComponent("build/Build/Products/Debug/ParqLens.app"),
            URL(fileURLWithPath: fileManager.currentDirectoryPath)
                .appendingPathComponent("build/Build/Products/Release/ParqLens.app"),
        ]

        return candidates.first { fileManager.fileExists(atPath: $0.path) }
    }
}
