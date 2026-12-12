import Foundation

public struct RecentFile: Sendable, Equatable, Identifiable, Codable {
    public let url: URL
    public let lastOpened: Date

    public var id: String { url.standardizedFileURL.path }

    public init(url: URL, lastOpened: Date = Date()) {
        self.url = url.standardizedFileURL
        self.lastOpened = lastOpened
    }
}

@MainActor
public final class RecentFilesStore {
    public static let defaultKey = "parqlens.recentFiles.v1"

    private let defaults: UserDefaults
    private let key: String
    private let maxCount: Int
    private let fileExists: (URL) -> Bool

    public init(
        defaults: UserDefaults = .standard,
        key: String = RecentFilesStore.defaultKey,
        maxCount: Int = 10,
        fileExists: @escaping (URL) -> Bool = {
            FileManager.default.fileExists(atPath: $0.path)
        }
    ) {
        self.defaults = defaults
        self.key = key
        self.maxCount = max(1, maxCount)
        self.fileExists = fileExists
    }

    public func load() -> [RecentFile] {
        guard let data = defaults.data(forKey: key),
              let decoded = try? JSONDecoder().decode([RecentFile].self, from: data) else {
            return []
        }

        var seen: Set<String> = []
        var cleaned: [RecentFile] = []
        for file in decoded.sorted(by: { $0.lastOpened > $1.lastOpened }) {
            let url = file.url.standardizedFileURL
            guard !seen.contains(url.path), fileExists(url) else { continue }
            seen.insert(url.path)
            cleaned.append(RecentFile(url: url, lastOpened: file.lastOpened))
            if cleaned.count >= maxCount { break }
        }

        if cleaned != decoded {
            persist(cleaned)
        }
        return cleaned
    }

    @discardableResult
    public func record(_ url: URL, at date: Date = Date()) -> [RecentFile] {
        let standardized = url.standardizedFileURL
        guard fileExists(standardized) else { return load() }

        var files = load().filter { $0.url.path != standardized.path }
        files.insert(RecentFile(url: standardized, lastOpened: date), at: 0)
        if files.count > maxCount {
            files.removeLast(files.count - maxCount)
        }
        persist(files)
        return files
    }

    public func clear() {
        defaults.removeObject(forKey: key)
    }

    private func persist(_ files: [RecentFile]) {
        guard !files.isEmpty else {
            defaults.removeObject(forKey: key)
            return
        }
        if let data = try? JSONEncoder().encode(files) {
            defaults.set(data, forKey: key)
        }
    }
}
