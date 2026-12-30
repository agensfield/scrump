import ArgumentParser
import ScrumpCore
import Photos

@main
struct Main {
    static func main() async {
        becomeResponsible()
        await Scrump.main()
    }
}

struct Scrump: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "scrump",
        abstract: "Pull photos and videos from iCloud Photos into a folder.",
        discussion: "Uses the Photos library this Mac is already signed in to. It never changes the library.",
        version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown",
        subcommands: [Get.self, List.self, Access.self]
    )
}

struct Access: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Ask macOS for access to Photos.")
    func run() async throws {
        try await Library.access()
        print("scrump can read your Photos library.")
    }
}

enum Kind: String, ExpressibleByArgument, CaseIterable { case videos, photos, all }
enum Order: String, ExpressibleByArgument, CaseIterable { case smallest, largest, newest, oldest }
extension Version: ExpressibleByArgument {}

struct Choice: ParsableArguments {
    @Option(help: "What to include.") var kind: Kind = .all
    @Option(help: "Taken on or after this day, as YYYY-MM-DD.") var after: String?
    @Option(help: "Taken before this day, as YYYY-MM-DD.") var before: String?
    @Option(help: "Only from the album with this exact name.") var album: String?
    @Option(help: ArgumentHelp("File with one Photos id per line, or - for standard input.", valueName: "file")) var ids: String?
    @Option(help: ArgumentHelp("Skip originals bigger than this, such as 500MB.", valueName: "size")) var maxSize: String?
    @Option(help: "Which to take first.") var order: Order = .smallest
    @Option(help: "Take at most this many.") var limit: Int?

    func validate() throws {
        if let maxSize, parseBytes(maxSize) == nil { throw ValidationError("--max-size needs a size such as 500MB.") }
        if let limit, limit < 1 { throw ValidationError("--limit must be at least 1.") }
        if album != nil, ids != nil { throw ValidationError("Use --album or --ids, not both.") }
        for day in [after, before].compactMap({ $0 }) where Self.day(day) == nil { throw ValidationError("\(day) is not a date like 2026-01-31.") }
    }

    static func day(_ text: String) -> Date? {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd"
        format.isLenient = false
        return format.date(from: text)
    }

    func items(edited: Bool) throws -> [Item] {
        var wanted: [String]?
        if let ids {
            let text = ids == "-" ? String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self) : try String(contentsOfFile: ids, encoding: .utf8)
            wanted = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        let type: PHAssetMediaType? = switch kind { case .videos: .video; case .photos: .image; case .all: nil }
        let assets = try Library.assets(kind: type, after: after.flatMap(Self.day), before: before.flatMap(Self.day), album: album, ids: wanted)
        if let wanted, assets.count < Set(wanted).count { note("\(Set(wanted).count - assets.count) of the ids were not found or did not match the other filters.") }
        var items = assets.compactMap { Library.item($0, edited: edited) }
        if let most = maxSize.flatMap(parseBytes) { items.removeAll { ($0.bytes ?? 0) > most } }
        let taken = { (i: Item) in i.asset.creationDate ?? .distantPast }
        switch order {
        case .smallest: items.sort { ($0.bytes ?? .max) < ($1.bytes ?? .max) }
        case .largest: items.sort { ($0.bytes ?? 0) > ($1.bytes ?? 0) }
        case .newest: items.sort { taken($0) > taken($1) }
        case .oldest: items.sort { taken($0) < taken($1) }
        }
        return limit.map { Array(items.prefix($0)) } ?? items
    }
}

func note(_ text: String) { FileHandle.standardError.write(Data((text + "\n").utf8)) }

/// One JSON object per line, for scripts and agents.
func emit(_ row: [String: Any?]) {
    let data = try? JSONSerialization.data(withJSONObject: row.compactMapValues { $0 }, options: [.sortedKeys, .withoutEscapingSlashes])
    FileHandle.standardOutput.write((data ?? Data()) + Data("\n".utf8))
}

struct List: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Show what would be pulled.")
    @OptionGroup var choice: Choice
    @Flag(help: "Print one JSON object per line.") var json = false

    func run() async throws {
        try await Library.access()
        let items = try choice.items(edited: false)
        for item in items {
            let taken = item.asset.creationDate?.ISO8601Format()
            if json {
                emit(["id": item.id, "kind": item.asset.mediaType == .video ? "video" : "photo", "name": item.resource.originalFilename,
                      "taken": taken, "bytes": item.bytes, "seconds": item.asset.mediaType == .video ? item.asset.duration : nil])
            } else {
                print(item.id, taken ?? "undated", item.bytes.map(describe) ?? "size unknown", item.resource.originalFilename, separator: "  ")
            }
        }
        note("\(items.count) items, \(describe(bytes: items.reduce(0) { $0 + ($1.bytes ?? 0) })) as originals")
    }
}

struct Get: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Download into a folder. Stop with Ctrl-C and run it again to continue.",
        discussion: "Finished files are never downloaded twice. Stopping only loses the file in progress."
    )
    @Argument(help: "The folder to fill. It is created if needed.") var folder: String
    @OptionGroup var choice: Choice
    @Option(help: "original: the untouched file. edited: with your edits, if any. small: Apple's medium version, videos only.") var version: Version = .original
    @Option(name: .customLong("for"), help: ArgumentHelp("Start no new file after this long, such as 45m or 2h.", valueName: "time")) var period: String?
    @Option(help: ArgumentHelp("Stop after downloading about this much, such as 5GB.", valueName: "size")) var maxTotal: String?
    @Option(help: ArgumentHelp("Always leave this much disk space free.", valueName: "size")) var keepFree = "10GB"
    @Option(help: "Files to download at the same time, 1 to 8.") var jobs = 1
    @Flag(help: "Print one JSON object per finished or failed file.") var json = false

    func validate() throws {
        if let period, parseDuration(period) == nil { throw ValidationError("--for needs a time such as 45m or 2h.") }
        for size in [maxTotal, keepFree].compactMap({ $0 }) where parseBytes(size) == nil { throw ValidationError("\(size) is not a size such as 5GB.") }
        if !(1 ... 8).contains(jobs) { throw ValidationError("--jobs must be from 1 to 8.") }
        if version == .small, choice.kind == .photos { throw ValidationError("--version small only works for videos.") }
    }

    func run() async throws {
        try await Library.access()
        Stop.shared.listen()
        let root = URL(filePath: (folder as NSString).expandingTildeInPath, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var manifest = try Manifest(folder: root)
        var all = try choice.items(edited: version == .edited)
        if version == .small { all.removeAll { $0.asset.mediaType != .video } }
        let todo = all.filter { manifest.finished(id: $0.id, version: version.rawValue) == nil }
        note("\(todo.count) to pull, \(all.count - todo.count) already here. Originals: \(describe(bytes: todo.reduce(0) { $0 + ($1.bytes ?? 0) })).")

        let start = Date(), deadline = period.flatMap(parseDuration).map { start.addingTimeInterval($0) }
        let budget = maxTotal.flatMap(parseBytes), reserve = parseBytes(keepFree) ?? 0
        var moved: Int64 = 0, done = 0, failed = 0, reason: String?

        var waiting = todo[...], active: [String: Int64] = [:], ended = 0

        /// Starts the next file, unless there is a reason to end the session here.
        func next(_ group: inout ThrowingTaskGroup<(Item, Result<Pulled, Error>, TimeInterval), Error>) throws {
            guard reason == nil, let item = waiting.first else { return }
            if Stop.shared.requested { reason = "stopped"; return }
            if let deadline, Date() >= deadline { reason = "time is up"; return }
            if let budget, moved >= budget { reason = "reached --max-total"; return }
            let free = try root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage ?? .max
            let claimed = active.values.reduce(item.bytes ?? 0, +)
            if free - claimed < reserve { reason = "disk space would drop below \(keepFree)"; return }
            waiting.removeFirst()
            active[item.id] = item.bytes ?? 0
            let alone = jobs == 1, position = todo.count - waiting.count
            group.addTask {
                let began = Date()
                do {
                    let row = try await fetch(item, into: root) { part in
                        guard alone, isatty(STDERR_FILENO) == 1 else { return }
                        FileHandle.standardError.write(Data("\r\u{1B}[K\(position)/\(todo.count)  \(item.resource.originalFilename)  \(Int(part * 100))%".utf8))
                    }
                    return (item, .success(row), Date().timeIntervalSince(began))
                } catch { return (item, .failure(error), Date().timeIntervalSince(began)) }
            }
        }

        // Only this loop touches the manifest and the totals. The tasks just download.
        try await withThrowingTaskGroup(of: (Item, Result<Pulled, Error>, TimeInterval).self) { group in
            for _ in 0 ..< jobs { try next(&group) }
            while let (item, result, took) = try await group.next() {
                active[item.id] = nil
                clearLine()
                switch result {
                case let .success(row):
                    try manifest.add(row)
                    (moved, done, ended) = (moved + row.bytes, done + 1, ended + 1)
                    if json { emit(["id": row.id, "file": row.file, "bytes": row.bytes, "original_bytes": item.bytes, "seconds": took]) }
                    note("\(ended)/\(todo.count)  \(row.file)  \(describe(bytes: row.bytes))  \(describe(bytes: Int64(Double(row.bytes) / max(took, 0.001))))/s")
                case .failure(is CancellationError):
                    reason = "stopped"
                case let .failure(error):
                    (failed, ended) = (failed + 1, ended + 1)
                    if json { emit(["id": item.id, "error": "\(error)"]) }
                    note("\(ended)/\(todo.count)  \(item.resource.originalFilename) failed: \(error)")
                }
                try next(&group)
            }
        }
        clearLine()
        let rate = Double(moved) / max(Date().timeIntervalSince(start), 0.001)
        note("\(done) pulled, \(describe(bytes: moved)), \(describe(bytes: Int64(rate)))/s. \(todo.count - done) left\(failed > 0 ? ", \(failed) of them failed" : "").")
        if let reason { note("Ended early: \(reason). Run the same command to continue.") }
        if failed > 0 { throw ExitCode(1) }
    }

    private func clearLine() { if isatty(STDERR_FILENO) == 1 { FileHandle.standardError.write(Data("\r\u{1B}[K".utf8)) } }

    private func fetch(_ item: Item, into root: URL, progress: (Double) -> Void) async throws -> Pulled {
        let part = root.appending(path: ".\(item.id).part")
        defer { try? FileManager.default.removeItem(at: part) }
        var attempt = 1
        while true {
            do {
                var ext: String?
                if version == .small { ext = try await Library.small(item, to: part, progress: progress) }
                else { try await Library.original(item, to: part, progress: progress) }
                let name = fileName(taken: item.asset.creationDate, original: item.resource.originalFilename, id: item.id, version: version.rawValue, extension: ext)
                let final = root.appending(path: name)
                // rename() replaces a damaged leftover in one step, so a half file never has the final name.
                guard rename(part.path, final.path) == 0 else { throw Failure("cannot save \(name): \(String(cString: strerror(errno)))") }
                if let taken = item.asset.creationDate { try? FileManager.default.setAttributes([.creationDate: taken, .modificationDate: taken], ofItemAtPath: final.path) }
                let size = try FileManager.default.attributesOfItem(atPath: final.path)[.size] as? Int64 ?? 0
                return Pulled(id: item.id, version: version.rawValue, file: name, bytes: size, taken: item.asset.creationDate?.ISO8601Format())
            } catch let error where !(error is CancellationError) && attempt < 3 {
                for _ in 0 ..< attempt * 25 {
                    if Stop.shared.requested { throw CancellationError() }
                    try? await Task.sleep(for: .milliseconds(200))
                }
                attempt += 1
            }
        }
    }
}
