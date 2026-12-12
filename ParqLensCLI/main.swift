import Foundation
import ParqLensCLIKit

private let commandLineArguments = Array(CommandLine.arguments.dropFirst())
private let standardInputIsPipe = isatty(STDIN_FILENO) == 0

do {
    let invocation = try CLIInvocationParser.parse(
        arguments: commandLineArguments,
        stdinIsPipe: standardInputIsPipe
    )

    if invocation.showHelp {
        print(CLIHelp.text)
        exit(0)
    }

    if invocation.showVersion {
        print("parqlens \(CLIVersion.version)")
        exit(0)
    }

    var urls = invocation.paths

    if invocation.readsStandardInput {
        let stdin = FileHandle.standardInput
        let firstChunk = try stdin.read(upToCount: 256 * 1024) ?? Data()
        let format = invocation.format ?? StdinFormatDetector.detect(firstChunk)
        let temporaryURL = try TemporaryImportStore.makeTemporaryURL(format: format)
        FileManager.default.createFile(atPath: temporaryURL.path, contents: nil)

        let output = try FileHandle(forWritingTo: temporaryURL)
        try output.write(contentsOf: firstChunk)
        while let chunk = try stdin.read(upToCount: 256 * 1024), !chunk.isEmpty {
            try output.write(contentsOf: chunk)
        }
        try output.close()
        urls = [temporaryURL]
    }

    guard !urls.isEmpty else {
        print(CLIHelp.text)
        exit(2)
    }

    for url in urls where !FileManager.default.fileExists(atPath: url.path) {
        FileHandle.standardError.write(Data("parqlens: no such file: \(url.path)\n".utf8))
        exit(1)
    }

    guard let appURL = ParqLensLocator.appBundle() else {
        throw CLIError.missingApp
    }

    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    process.arguments = ["-a", appURL.path] + urls.map(\.path)
    try process.run()
    process.waitUntilExit()

    guard process.terminationStatus == 0 else {
        throw CLIError.launchFailed("open exited with status \(process.terminationStatus)")
    }

    print("Opened \(urls.count) file\(urls.count == 1 ? "" : "s") in ParqLens.")
} catch {
    let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    FileHandle.standardError.write(Data("parqlens: \(message)\n".utf8))
    exit(1)
}
