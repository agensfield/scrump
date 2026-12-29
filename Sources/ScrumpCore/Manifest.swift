import Foundation

/// One finished file. The manifest is a list of these, one JSON object per line.
public struct Pulled: Codable, Equatable, Sendable {
    public var id: String
    public var version: String
    public var file: String
    public var bytes: Int64
    public var taken: String?

    public init(id: String, version: String, file: String, bytes: Int64, taken: String?) {
        (self.id, self.version, self.file, self.bytes, self.taken) = (id, version, file, bytes, taken)
    }
}

/// Remembers what is already in the folder, so a run can stop at any time and pick up later.
public struct Manifest {
    public static let name = "scrump.jsonl"
    let folder: URL
    private var rows: [String: Pulled] = [:]

    public init(folder: URL) throws {
        self.folder = folder
        let file = folder.appending(path: Self.name)
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        for line in try String(contentsOf: file, encoding: .utf8).split(separator: "\n") {
            // A crash can cut the last line short. Skipping it only means one file is fetched again.
            if let row = try? JSONDecoder().decode(Pulled.self, from: Data(line.utf8)) { rows[Self.key(row.id, row.version)] = row }
        }
    }

    static func key(_ id: String, _ version: String) -> String { "\(version) \(id)" }

    /// The finished file, if it is still in the folder at its full size.
    public func finished(id: String, version: String) -> Pulled? {
        guard let row = rows[Self.key(id, version)],
              let size = try? FileManager.default.attributesOfItem(atPath: folder.appending(path: row.file).path)[.size] as? Int64,
              size == row.bytes else { return nil }
        return row
    }

    public mutating func add(_ row: Pulled) throws {
        let file = folder.appending(path: Self.name)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        if !FileManager.default.fileExists(atPath: file.path) { try Data().write(to: file) }
        let handle = try FileHandle(forUpdating: file)
        defer { try? handle.close() }
        // Start on a fresh line, even if a crash left the previous one unfinished.
        let end = try handle.seekToEnd()
        if end > 0 {
            try handle.seek(toOffset: end - 1)
            if try handle.read(upToCount: 1) != Data("\n".utf8) { try handle.write(contentsOf: Data("\n".utf8)) }
        }
        try handle.write(contentsOf: try encoder.encode(row) + Data("\n".utf8))
        rows[Self.key(row.id, row.version)] = row
    }
}

/// A readable name that cannot clash: when it was taken, its original name, and the start of its Photos id.
public func fileName(taken: Date?, original: String, id: String, version: String, extension ext: String? = nil) -> String {
    let format = DateFormatter()
    format.locale = Locale(identifier: "en_US_POSIX")
    format.dateFormat = "yyyy-MM-dd_HHmmss"
    let original = original as NSString
    let stem = String(original.deletingPathExtension.map { $0 == "/" || $0 == ":" || $0.isNewline || $0 == "\0" ? "_" : $0 })
    let kind = (ext ?? original.pathExtension).lowercased()
    let name = [taken.map(format.string) ?? "undated", String(stem.prefix(80)), String(id.prefix(8)) + (version == "small" ? "-small" : "")]
        .joined(separator: "_")
    return kind.isEmpty ? name : "\(name).\(kind)"
}
