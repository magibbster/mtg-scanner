import Foundation

/// Saves the library as one JSON file.
public struct CollectionFile: Sendable {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    /// Returns an empty library if nothing has been saved yet. An unreadable file is moved aside
    /// rather than overwritten, and the error is thrown.
    public func load() throws -> Library {
        guard FileManager.default.fileExists(atPath: url.path) else { return Library() }
        let data = try Data(contentsOf: url)
        do {
            // Version 1.0 saved just a list of cards.
            if let entries = try? JSONDecoder().decode([CollectionEntry].self, from: data) {
                return Library(entries: entries)
            }
            return try JSONDecoder().decode(Library.self, from: data)
        } catch {
            let stamp = Int(Date().timeIntervalSince1970)
            let aside = url.deletingPathExtension().appendingPathExtension("unreadable-\(stamp).json")
            try FileManager.default.moveItem(at: url, to: aside)
            throw error
        }
    }

    /// Reads a full backup. Nil if the data isn't one.
    public static func backup(from data: Data) -> Library? {
        try? JSONDecoder().decode(Library.self, from: data)
    }

    public func save(_ library: Library) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(library).write(to: url, options: .atomic)
    }
}
