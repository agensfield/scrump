import AVFoundation
import ScrumpCore
import Photos

struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ text: String) { description = text }
}

enum Version: String, CaseIterable {
    case original, edited, small
}

struct Item {
    let asset: PHAsset
    let resource: PHAssetResource
    let bytes: Int64?

    var id: String { String(asset.localIdentifier.prefix { $0 != "/" }) }
}

/// Set by Ctrl-C. Checked while waiting, so the current download is cancelled cleanly.
final class Stop: @unchecked Sendable {
    static let shared = Stop()
    private let lock = NSLock()
    private var asked = false
    private var sources: [DispatchSourceSignal] = []
    var requested: Bool { lock.withLock { asked } }

    func listen() {
        for number in [SIGINT, SIGTERM] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
            source.setEventHandler { [self] in lock.withLock { asked = true } }
            source.resume()
            sources.append(source)
        }
    }
}

/// What a running download reports from Photos' own queues.
private final class Transfer: @unchecked Sendable {
    private let lock = NSLock()
    private var moved = Date(), part = 0.0, result: Result<URL?, Error>?

    func progress(_ value: Double) { lock.withLock { if value != part { part = value; moved = Date() } } }
    func data() { lock.withLock { moved = Date() } }
    func finish(_ value: Result<URL?, Error>) { lock.withLock { if result == nil { result = value } } }
    var state: (idle: TimeInterval, part: Double, result: Result<URL?, Error>?) { lock.withLock { (Date().timeIntervalSince(moved), part, result) } }
}

enum Library {
    static let patience: TimeInterval = 120

    static func access() async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else {
            throw Failure("""
                No access to Photos. Allow scrump in System Settings > Privacy & Security > Photos, then run it again.
                If scrump is not listed there, run: tccutil reset Photos com.agensfield.scrump
                """)
        }
    }

    static func assets(kind: PHAssetMediaType?, after: Date?, before: Date?, album: String?, ids: [String]?) throws -> [PHAsset] {
        let options = PHFetchOptions()
        var tests: [NSPredicate] = []
        if let kind { tests.append(NSPredicate(format: "mediaType == %d", kind.rawValue)) }
        if let after { tests.append(NSPredicate(format: "creationDate >= %@", after as NSDate)) }
        if let before { tests.append(NSPredicate(format: "creationDate < %@", before as NSDate)) }
        if !tests.isEmpty { options.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: tests) }
        let found: PHFetchResult<PHAsset>
        if let ids {
            found = PHAsset.fetchAssets(withLocalIdentifiers: ids.map { $0.contains("/") ? $0 : "\($0)/L0/001" }, options: options)
        } else if let album {
            let byName = PHFetchOptions()
            byName.predicate = NSPredicate(format: "localizedTitle == %@", album)
            let albums = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: byName)
            guard albums.count > 0 else { throw Failure("No album is called \"\(album)\".") }
            guard albums.count == 1 else { throw Failure("\(albums.count) albums are called \"\(album)\". Rename one, or choose by date or id.") }
            found = PHAsset.fetchAssets(in: albums.object(at: 0), options: options)
        } else {
            found = PHAsset.fetchAssets(with: options)
        }
        var list: [PHAsset] = []
        found.enumerateObjects { asset, _, _ in list.append(asset) }
        return list
    }

    static func item(_ asset: PHAsset, edited: Bool) -> Item? {
        let resources = PHAssetResource.assetResources(for: asset)
        let video = asset.mediaType == .video
        let original: PHAssetResourceType = video ? .video : .photo, changed: PHAssetResourceType = video ? .fullSizeVideo : .fullSizePhoto
        let pick = (edited ? resources.first { $0.type == changed } : nil) ?? resources.first { $0.type == original }
        guard let resource = pick else { return nil }
        // The size is not in the public API, so ask politely and live without it if it disappears.
        let bytes = resource.responds(to: NSSelectorFromString("fileSize")) ? (resource.value(forKey: "fileSize") as? NSNumber)?.int64Value : nil
        return Item(asset: asset, resource: resource, bytes: bytes.flatMap { $0 > 0 ? $0 : nil })
    }

    /// Writes the exact file from Photos to `part`.
    static func original(_ item: Item, to part: URL, progress: (Double) -> Void) async throws {
        guard FileManager.default.createFile(atPath: part.path, contents: nil) else { throw Failure("Cannot write to \(part.path)") }
        let file = try FileHandle(forWritingTo: part)
        defer { try? file.close() }
        let transfer = Transfer(), options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        options.progressHandler = { transfer.progress($0) }
        let manager = PHAssetResourceManager.default()
        let request = manager.requestData(for: item.resource, options: options) { data in
            transfer.data()
            do { try file.write(contentsOf: data) } catch { transfer.finish(.failure(error)) }
        } completionHandler: { error in
            transfer.finish(error.map { .failure($0) } ?? .success(nil))
        }
        _ = try await wait(transfer, progress: progress) { manager.cancelDataRequest(request) }
        let size = Int64(try file.seekToEnd())
        if let expected = item.bytes, size != expected { throw Failure("got \(size) of \(expected) bytes") }
        guard size > 0 else { throw Failure("Photos returned an empty file") }
    }

    /// Asks Photos for its medium version of a video and copies it. Returns the file extension.
    static func small(_ item: Item, to part: URL, progress: (Double) -> Void) async throws -> String {
        let transfer = Transfer(), options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .mediumQualityFormat
        options.version = .current
        options.progressHandler = { value, _, _, _ in transfer.progress(value) }
        let manager = PHImageManager.default()
        let request = manager.requestAVAsset(forVideo: item.asset, options: options) { asset, _, info in
            if let file = asset as? AVURLAsset { transfer.finish(.success(file.url)) }
            else { transfer.finish(.failure(info?[PHImageErrorKey] as? Error ?? Failure("Photos has no single small file for this video"))) }
        }
        guard let source = try await wait(transfer, progress: progress, cancel: { manager.cancelImageRequest(request) }) else {
            throw Failure("Photos returned no file")
        }
        try? FileManager.default.removeItem(at: part)
        try FileManager.default.copyItem(at: source, to: part)
        return source.pathExtension
    }

    private static func wait(_ transfer: Transfer, progress: (Double) -> Void, cancel: () -> Void) async throws -> URL? {
        while true {
            let now = transfer.state
            if let result = now.result { return try result.get() }
            if Stop.shared.requested || Task.isCancelled { cancel(); throw CancellationError() }
            if now.idle > patience { cancel(); throw Failure("no data for \(Int(patience)) seconds") }
            progress(now.part)
            try? await Task.sleep(for: .milliseconds(200))
        }
    }
}
