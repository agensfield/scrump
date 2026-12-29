import Foundation
import Testing

@testable import ScrumpCore

@Test func sizes() {
    #expect(parseBytes("500MB") == 500_000_000)
    #expect(parseBytes("1.5 gb") == 1_500_000_000)
    #expect(parseBytes("42") == 42)
    for bad in ["", "GB", "-1GB", "0", "ten", "1e30GB"] { #expect(parseBytes(bad) == nil, "\(bad)") }
    #expect(parseDuration("90m") == 5400)
    for bad in ["", "h", "5", "-2h", "2d"] { #expect(parseDuration(bad) == nil, "\(bad)") }
}

@Test func namesAreSafeAndDistinct() {
    let name = fileName(taken: nil, original: "../a:b.MOV", id: "12345678-AAAA/L0/001", version: "original")
    #expect(name == "undated_.._a_b_12345678.mov")
    #expect(!name.contains("/"))
    #expect(fileName(taken: nil, original: "a.MOV", id: "12345678", version: "small") != fileName(taken: nil, original: "a.MOV", id: "12345678", version: "original"))
}

@Test func resumesAfterACrash() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    var first = try Manifest(folder: folder)
    try Data(count: 10).write(to: folder.appending(path: "a.mov"))
    try first.add(Pulled(id: "a", version: "original", file: "a.mov", bytes: 10, taken: nil))
    // Cut a line short, as a power loss would.
    let log = try FileHandle(forWritingTo: folder.appending(path: Manifest.name))
    try log.seekToEnd()
    try log.write(contentsOf: Data(#"{"id":"b","ver"#.utf8))
    try log.close()

    var second = try Manifest(folder: folder)
    #expect(second.finished(id: "a", version: "original") != nil)
    #expect(second.finished(id: "a", version: "small") == nil)
    try Data(count: 5).write(to: folder.appending(path: "c.mov"))
    try second.add(Pulled(id: "c", version: "original", file: "c.mov", bytes: 5, taken: nil))

    let third = try Manifest(folder: folder)
    #expect(third.finished(id: "c", version: "original") != nil)
    try Data(count: 3).write(to: folder.appending(path: "a.mov"))
    #expect(third.finished(id: "a", version: "original") == nil, "a damaged file must be fetched again")
}
