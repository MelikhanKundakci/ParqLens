import Foundation
@testable import ParqLensCore

enum Fixtures {
    static var directory: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures", isDirectory: true)
    }

    static func url(_ name: String) throws -> URL {
        let url = directory.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw EngineError(category: .schema, message: "Missing fixture \(name) at \(url.path)")
        }
        return url
    }

    static func source(_ name: String) throws -> DataSource {
        try DataSource(url: url(name))
    }
}
