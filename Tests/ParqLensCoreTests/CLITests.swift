import XCTest
@testable import ParqLensCLIKit

final class CLITests: XCTestCase {
    func testHelpAndVersionParsing() throws {
        XCTAssertTrue(
            try CLIInvocationParser.parse(arguments: ["--help"], stdinIsPipe: false).showHelp
        )
        XCTAssertTrue(
            try CLIInvocationParser.parse(arguments: ["--version"], stdinIsPipe: false).showVersion
        )
    }

    func testPathsResolveToAbsoluteAndStdinIsDetected() throws {
        let invocation = try CLIInvocationParser.parse(
            arguments: ["Tests/Fixtures/clean.csv", "/tmp/absolute.parquet"],
            stdinIsPipe: false
        )
        XCTAssertEqual(invocation.paths.count, 2)
        XCTAssertTrue(invocation.paths[0].path.hasPrefix("/"))
        XCTAssertEqual(invocation.paths[1].path, "/tmp/absolute.parquet")
        XCTAssertFalse(invocation.readsStandardInput)

        let piped = try CLIInvocationParser.parse(arguments: [], stdinIsPipe: true)
        XCTAssertTrue(piped.readsStandardInput)
        XCTAssertTrue(piped.paths.isEmpty)
    }

    func testFormatOptionForms() throws {
        let separate = try CLIInvocationParser.parse(
            arguments: ["--format", "jsonl"],
            stdinIsPipe: true
        )
        XCTAssertEqual(separate.format, .jsonl)
        XCTAssertTrue(separate.readsStandardInput)

        let equals = try CLIInvocationParser.parse(
            arguments: ["--format=tsv"],
            stdinIsPipe: true
        )
        XCTAssertEqual(equals.format, .tsv)

        XCTAssertThrowsError(
            try CLIInvocationParser.parse(arguments: ["--format"], stdinIsPipe: true)
        ) { error in
            XCTAssertEqual(error as? CLIError, .missingFormatValue)
        }
        XCTAssertThrowsError(
            try CLIInvocationParser.parse(arguments: ["--format=xml"], stdinIsPipe: true)
        ) { error in
            XCTAssertEqual(error as? CLIError, .unsupportedFormat("xml"))
        }
        XCTAssertThrowsError(
            try CLIInvocationParser.parse(arguments: ["--wat"], stdinIsPipe: false)
        ) { error in
            XCTAssertEqual(error as? CLIError, .unknownOption("--wat"))
        }
    }

    func testStdinFormatDetection() {
        XCTAssertEqual(
            StdinFormatDetector.detect(Data("{\"event\":1}\n{\"event\":2}\n".utf8)),
            .jsonl
        )
        XCTAssertEqual(
            StdinFormatDetector.detect(Data("[{\"event\":1}]\n".utf8)),
            .jsonl
        )
        XCTAssertEqual(
            StdinFormatDetector.detect(Data("name,age\nAda,36\n".utf8)),
            .csv
        )
        XCTAssertEqual(
            StdinFormatDetector.detect(Data("name\tage\nAda\t36\n".utf8)),
            .tsv
        )
        XCTAssertEqual(
            StdinFormatDetector.detect(Data("name;age\nAda;36\n".utf8)),
            .csv
        )
        XCTAssertEqual(StdinFormatDetector.detect(Data()), .csv)
    }

    func testTemporaryImportMarkerAndCleanup() throws {
        let url = try TemporaryImportStore.makeTemporaryURL(format: .jsonl)
        XCTAssertEqual(url.pathExtension, "jsonl")
        XCTAssertTrue(TemporaryImportStore.isTemporaryImport(url))
        XCTAssertFalse(
            TemporaryImportStore.isTemporaryImport(
                URL(fileURLWithPath: "/tmp/not-parqlens.csv")
            )
        )

        try Data("{\"a\":1}\n".utf8).write(to: url)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        TemporaryImportStore.removeTemporaryImport(url)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testAppLocatorHonorsEnvironmentOverride() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ParqLensCLITest-\(UUID().uuidString)", isDirectory: true)
        let app = directory.appendingPathComponent("ParqLens.app", isDirectory: true)
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let located = ParqLensLocator.appBundle(environment: ["PARQLENS_APP": app.path])
        XCTAssertEqual(located?.standardizedFileURL.path, app.standardizedFileURL.path)
    }

    func testVersionReadsInjectedBundleAndFallsBackCleanly() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ParqLensVersion-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let versioned = directory.appendingPathComponent("Versioned.bundle", isDirectory: true)
        let fallback = directory.appendingPathComponent("Fallback.bundle", isDirectory: true)
        try FileManager.default.createDirectory(at: versioned, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: fallback, withIntermediateDirectories: true)

        let versionedPlist: [String: Any] = [
            "CFBundleIdentifier": "com.parqlens.test.versioned",
            "CFBundlePackageType": "BNDL",
            "CFBundleShortVersionString": "9.9.9",
        ]
        let fallbackPlist: [String: Any] = [
            "CFBundleIdentifier": "com.parqlens.test.fallback",
            "CFBundlePackageType": "BNDL",
        ]
        try PropertyListSerialization
            .data(fromPropertyList: versionedPlist, format: .xml, options: 0)
            .write(to: versioned.appendingPathComponent("Info.plist"))
        try PropertyListSerialization
            .data(fromPropertyList: fallbackPlist, format: .xml, options: 0)
            .write(to: fallback.appendingPathComponent("Info.plist"))

        let versionedBundle = try XCTUnwrap(Bundle(path: versioned.path))
        let fallbackBundle = try XCTUnwrap(Bundle(path: fallback.path))
        XCTAssertEqual(CLIVersion.version(in: versionedBundle), "9.9.9")
        XCTAssertEqual(CLIVersion.version(in: fallbackBundle), CLIVersion.fallback)
    }
}
