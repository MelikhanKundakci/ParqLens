import Foundation

public enum CSVSourceConverter {
    /// Streams a Latin-1 CSV/TSV file into a UTF-8 temporary file.
    ///
    /// DuckDB 1.1.3's `read_csv_auto` has no `encoding` named parameter, so
    /// non-UTF-8 input is converted on disk before querying. Chunks are read and
    /// written incrementally; the file is never loaded into a Swift array.
    public static func makeUTF8Copy(of sourceURL: URL) throws -> URL {
        let fileManager = FileManager.default
        let directory = fileManager.temporaryDirectory
            .appendingPathComponent("com.parqlens.imports", isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)

        let destination = directory.appendingPathComponent("\(UUID().uuidString).csv")
        guard fileManager.createFile(atPath: destination.path, contents: nil) else {
            throw EngineError(
                category: .schema,
                message: "Could not create a temporary UTF-8 copy for \(sourceURL.lastPathComponent)."
            )
        }

        let input: FileHandle
        let output: FileHandle
        do {
            input = try FileHandle(forReadingFrom: sourceURL)
            output = try FileHandle(forWritingTo: destination)
        } catch {
            try? fileManager.removeItem(at: destination)
            throw EngineError(
                category: .schema,
                message: "Could not read \(sourceURL.lastPathComponent) for Latin-1 conversion."
            )
        }

        defer {
            try? input.close()
            try? output.close()
        }

        do {
            while true {
                guard let data = try input.read(upToCount: 256 * 1024), !data.isEmpty else {
                    break
                }
                guard let chunk = String(data: data, encoding: .isoLatin1) else {
                    throw EngineError(
                        category: .schema,
                        message: "Invalid Latin-1 byte sequence in \(sourceURL.lastPathComponent)."
                    )
                }
                try output.write(contentsOf: Data(chunk.utf8))
            }
        } catch {
            try? fileManager.removeItem(at: destination)
            if let engineError = error as? EngineError {
                throw engineError
            }
            throw EngineError(
                category: .schema,
                message: "Latin-1 conversion failed for \(sourceURL.lastPathComponent): \(error.localizedDescription)"
            )
        }

        return destination
    }
}
