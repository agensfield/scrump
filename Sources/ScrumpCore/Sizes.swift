import Foundation

/// Reads sizes such as "500MB" or "1.5 GB" (decimal units, like Finder).
public func parseBytes(_ text: String) -> Int64? {
    let units: [(String, Double)] = [("TB", 1e12), ("GB", 1e9), ("MB", 1e6), ("KB", 1e3), ("B", 1)]
    let clean = text.uppercased().filter { !$0.isWhitespace }
    for (unit, scale) in units where clean.hasSuffix(unit) {
        guard let n = Double(clean.dropLast(unit.count)), n > 0, n.isFinite, n * scale < 9e18 else { return nil }
        return Int64(n * scale)
    }
    return Int64(clean).flatMap { $0 > 0 ? $0 : nil }
}

/// Reads durations such as "90m", "2h" or "45s".
public func parseDuration(_ text: String) -> TimeInterval? {
    guard let unit = text.last, let scale = ["s": 1.0, "m": 60, "h": 3600][unit.lowercased()],
          let n = Double(text.dropLast()), n > 0, n.isFinite else { return nil }
    return n * scale
}

public func describe(bytes: Int64) -> String {
    let n = Double(bytes)
    if n >= 1e9 { return String(format: "%.1f GB", n / 1e9) }
    if n >= 1e6 { return String(format: "%.0f MB", n / 1e6) }
    return String(format: "%.0f KB", n / 1e3)
}
