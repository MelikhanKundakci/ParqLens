import XCTest
@testable import ParqLensCLIKit

final class CLIInstallSupportTests: XCTestCase {
    func testTargetPreference() {
        XCTAssertEqual(
            CLIInstallSupport.installTarget(
                homebrewBinExists: true,
                homebrewBinWritable: true,
                usrLocalBinExists: true,
                usrLocalBinWritable: true
            )?.path,
            "/opt/homebrew/bin"
        )

        XCTAssertEqual(
            CLIInstallSupport.installTarget(
                homebrewBinExists: true,
                homebrewBinWritable: false,
                usrLocalBinExists: true,
                usrLocalBinWritable: true
            )?.path,
            "/usr/local/bin"
        )

        XCTAssertEqual(
            CLIInstallSupport.installTarget(
                homebrewBinExists: true,
                homebrewBinWritable: false,
                usrLocalBinExists: true,
                usrLocalBinWritable: false
            )?.path,
            "/opt/homebrew/bin"
        )

        XCTAssertEqual(
            CLIInstallSupport.installTarget(
                homebrewBinExists: false,
                homebrewBinWritable: false,
                usrLocalBinExists: true,
                usrLocalBinWritable: false
            )?.path,
            "/usr/local/bin"
        )

        XCTAssertNil(
            CLIInstallSupport.installTarget(
                homebrewBinExists: false,
                homebrewBinWritable: false,
                usrLocalBinExists: false,
                usrLocalBinWritable: false
            )
        )
    }

    func testBundledHelperAndContainingAppResolution() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ParqLensCLIInstall-\(UUID().uuidString)", isDirectory: true)
        let app = root.appendingPathComponent("ParqLens.app", isDirectory: true)
        let helper = CLIInstallSupport.bundledHelperURL(appBundle: app)
        try FileManager.default.createDirectory(
            at: helper.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data("cli".utf8).write(to: helper)
        defer { try? FileManager.default.removeItem(at: root) }

        XCTAssertEqual(
            helper.standardizedFileURL.path,
            app.appendingPathComponent("Contents/Helpers/parqlens").standardizedFileURL.path
        )
        XCTAssertEqual(
            CLIInstallSupport.appBundleContainingHelper(executable: helper)?.standardizedFileURL.path,
            app.standardizedFileURL.path
        )
    }

    func testInstallCommandQuotesPaths() {
        let helper = URL(fileURLWithPath: "/Applications/My App/ParqLens.app/Contents/Helpers/parqlens")
        let destination = URL(fileURLWithPath: "/usr/local/bin/parqlens")
        let command = CLIInstallSupport.installCommand(helper: helper, destination: destination)
        XCTAssertEqual(
            command,
            "/bin/ln -sfn '/Applications/My App/ParqLens.app/Contents/Helpers/parqlens' '/usr/local/bin/parqlens'"
        )

        let quoted = CLIInstallSupport.shellQuote("/tmp/it's here/parqlens")
        XCTAssertEqual(quoted, "'/tmp/it'\\''s here/parqlens'")
    }
}
