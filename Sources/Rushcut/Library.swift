import Foundation

/// One cut piece: the file it became, and the part of the recording it was cut from.
struct Clip: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var file: String
    var source: String
    var start: Double
    var end: Double
    var note: String
    var created = Date()
    /// Set while cutting: the start sits on a keyframe, so the picture can be copied as it is.
    var fastCopy = false

    enum CodingKeys: String, CodingKey { case id, file, source, start, end, note, created }

    var length: Double { end - start }
    var fileName: String { (file as NSString).lastPathComponent }
    var sourceName: String { ((source as NSString).lastPathComponent as NSString).deletingPathExtension }
    var folderName: String { ((file as NSString).deletingLastPathComponent as NSString).lastPathComponent }
}

enum Paths {
    static let support: URL = {
        let u = ProcessInfo.processInfo.environment["RUSHCUT_HOME"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Rushcut", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()
    static let library = support.appendingPathComponent("library.json")
}

enum LibraryFile {
    static func load() -> [Clip] {
        guard let data = try? Data(contentsOf: Paths.library) else { return [] }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return (try? dec.decode([Clip].self, from: data)) ?? []
    }

    static func save(_ clips: [Clip]) {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        if let data = try? enc.encode(clips) { try? data.write(to: Paths.library, options: .atomic) }
    }
}

/// "12:31.15" (minutes:seconds.frames), with hours when there are any.
func timecode(_ t: Double, fps: Double = 30, frames: Bool = true) -> String {
    let t = max(0, t)
    let whole = Int(t)
    let h = whole / 3600, m = (whole % 3600) / 60, s = whole % 60
    let base = h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    guard frames else { return base }
    let f = Int(((t - Double(whole)) * fps).rounded(.down))
    return base + String(format: ".%02d", f)
}

/// Seconds as "14 с" / "1 мин 05 с".
func spoken(_ t: Double) -> String {
    let s = Int(t.rounded())
    if s < 60 { return t < 10 ? String(format: "%.1f с", t) : "\(s) с" }
    if s < 3600 { return "\(s / 60) мин \(String(format: "%02d", s % 60)) с" }
    return "\(s / 3600) ч \(String(format: "%02d", s / 60 % 60)) мин"
}

/// A file name out of what the piece is: no slashes or colons, not too long.
func fileStem(_ note: String) -> String {
    var s = note.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
    s = s.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
    if s.hasPrefix(".") { s = "_" + s.dropFirst() }
    return String(s.prefix(90))
}
