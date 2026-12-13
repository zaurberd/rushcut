import Foundation

/// Where ffmpeg lives: an app opened from Finder does not get the shell's PATH.
enum Tools {
    static func find(_ name: String) -> String? {
        for dir in ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"] {
            let path = dir + "/" + name
            if FileManager.default.isExecutableFile(atPath: path) { return path }
        }
        return nil
    }
    static let ffmpeg = find("ffmpeg")
    static let ffprobe = find("ffprobe")
}

/// What a video file is, as ffprobe tells it.
struct MediaInfo: Sendable {
    var duration: Double = 0
    var width = 0
    var height = 0
    var fpsNum = 30
    var fpsDen = 1
    var videoCodec = ""
    var pixFmt = ""
    var videoBitrate = 0
    var audioCodec: String?
    var audioChannels = 2
    var audioRate = 48000

    var fps: Double { fpsDen == 0 ? 30 : Double(fpsNum) / Double(fpsDen) }
}

func probe(_ path: String) -> MediaInfo? {
    guard let ffprobe = Tools.ffprobe else { return nil }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: ffprobe)
    p.arguments = ["-v", "error", "-show_entries",
                   "format=duration,bit_rate:stream=codec_type,codec_name,width,height,r_frame_rate,pix_fmt,bit_rate,channels,sample_rate",
                   "-of", "json", path]
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return nil }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
    var m = MediaInfo()
    var formatRate = 0
    if let f = obj["format"] as? [String: Any] {
        m.duration = Double(f["duration"] as? String ?? "") ?? 0
        formatRate = Int(f["bit_rate"] as? String ?? "") ?? 0
    }
    var sawVideo = false
    for s in obj["streams"] as? [[String: Any]] ?? [] {
        let type = s["codec_type"] as? String
        if type == "video" && !sawVideo {
            sawVideo = true
            m.videoCodec = s["codec_name"] as? String ?? ""
            m.width = s["width"] as? Int ?? 0
            m.height = s["height"] as? Int ?? 0
            m.pixFmt = s["pix_fmt"] as? String ?? ""
            m.videoBitrate = Int(s["bit_rate"] as? String ?? "") ?? 0
            let parts = (s["r_frame_rate"] as? String ?? "30/1").split(separator: "/").compactMap { Int($0) }
            if parts.count == 2, parts[0] > 0, parts[1] > 0 { m.fpsNum = parts[0]; m.fpsDen = parts[1] }
        } else if type == "audio" && m.audioCodec == nil {
            m.audioCodec = s["codec_name"] as? String
            m.audioChannels = s["channels"] as? Int ?? 2
            m.audioRate = Int(s["sample_rate"] as? String ?? "") ?? 48000
        }
    }
    if m.videoBitrate == 0 { m.videoBitrate = formatRate }
    return sawVideo ? m : nil
}

/// The last keyframe at or before `t`: a piece copied without re-encoding has to start on one.
/// Game recordings have one every second or two.
func keyframe(atOrBefore t: Double, in path: String) -> Double? {
    guard let ffprobe = Tools.ffprobe else { return nil }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: ffprobe)
    p.arguments = ["-v", "error", "-select_streams", "v:0", "-skip_frame", "nokey",
                   "-read_intervals", String(format: "%.3f%%%.3f", max(0, t - 12), t + 0.05),
                   "-show_entries", "frame=pts_time,best_effort_timestamp_time", "-of", "csv=p=0", path]
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return nil }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    let times = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline)
        .compactMap { $0.split(separator: ",").lazy.compactMap { Double($0) }.first }
    return times.filter { $0 <= t + 0.001 }.max()
}

/// ffmpeg runs that are going now, so quitting the app stops them too.
/// Each run carries the job it works for, so one piece's cut can be stopped alone.
enum Running {
    @TaskLocal static var job: UUID?
    nonisolated(unsafe) private static var list: [(Process, UUID?)] = []
    nonisolated(unsafe) private static var stopped: Set<UUID> = []
    private static let lock = NSLock()
    static func add(_ p: Process) { lock.lock(); list.append((p, job)); lock.unlock() }
    static func remove(_ p: Process) { lock.lock(); list.removeAll { $0.0 === p }; lock.unlock() }
    static func stopAll() { lock.lock(); list.forEach { $0.0.terminate() }; lock.unlock() }
    static func stop(_ id: UUID) {
        lock.lock(); stopped.insert(id); list.filter { $0.1 == id }.forEach { $0.0.terminate() }; lock.unlock()
    }
    static func wasStopped(_ id: UUID?) -> Bool {
        guard let id else { return false }
        lock.lock(); defer { lock.unlock() }; return stopped.contains(id)
    }
}

/// Runs ffmpeg with `-progress`, reporting how far it got (0...1) over `length` seconds of output.
/// Returns nil on success, or the error text.
func runFFmpeg(_ args: [String], length: Double, progress: @escaping @Sendable (Double) -> Void) async -> String? {
    guard let ffmpeg = Tools.ffmpeg else { return "Не нашёл ffmpeg (brew install ffmpeg)" }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: ffmpeg)
    p.arguments = ["-hide_banner", "-nostdin", "-y", "-loglevel", "error", "-nostats", "-progress", "pipe:1"] + args
    let out = Pipe(), err = Pipe()
    p.standardOutput = out
    p.standardError = err
    let errText = ErrBox()
    err.fileHandleForReading.readabilityHandler = { h in
        let d = h.availableData
        if !d.isEmpty { errText.add(String(decoding: d, as: UTF8.self)) }
    }
    do { try p.run() } catch { return "ffmpeg не запустился: \(error.localizedDescription)" }
    Running.add(p)
    defer { Running.remove(p) }
    do {
        for try await line in out.fileHandleForReading.bytes.lines {
            if line.hasPrefix("out_time_us="), let us = Double(line.dropFirst(12)), length > 0 {
                progress(min(1, max(0, us / 1_000_000 / length)))
            }
        }
    } catch {}
    p.waitUntilExit()
    err.fileHandleForReading.readabilityHandler = nil
    if p.terminationStatus == 0 { return nil }
    let text = errText.text.trimmingCharacters(in: .whitespacesAndNewlines)
    return text.isEmpty ? "ffmpeg закончил с ошибкой \(p.terminationStatus)" : String(text.suffix(400))
}

final class ErrBox: @unchecked Sendable {
    private let lock = NSLock()
    private var buf = ""
    func add(_ s: String) { lock.lock(); buf += s; lock.unlock() }
    var text: String { lock.lock(); defer { lock.unlock() }; return buf }
}

/// Cuts [start, end] of the source into `file`, frame-exact, with the hardware encoder
/// at a bitrate above the source's so nothing is lost to the eye. The source, the moments
/// and the note ride inside the file (its comment), so the file itself knows where it came from.
func cutClip(_ clip: Clip, info: MediaInfo, progress: @escaping @Sendable (Double) -> Void) async -> String? {
    let out = URL(fileURLWithPath: clip.file)
    let dir = out.deletingLastPathComponent()
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let part = dir.appendingPathComponent("." + out.deletingPathExtension().lastPathComponent + ".part.mp4")
    let meta: [String: Any] = ["rushcut": 1, "source": clip.source, "start": clip.start, "end": clip.end, "note": clip.note]
    let comment = (try? JSONSerialization.data(withJSONObject: meta)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    let tags = ["-metadata", "title=\(clip.note)", "-metadata", "comment=\(comment)", "-movflags", "+faststart", part.path]
    let audio = info.audioCodec == "aac" ? ["-c:a", "copy"] : ["-c:a", "aac", "-b:a", "320k"]

    // Fast way: the picture is copied as it is, from the keyframe the piece starts on (the store
    // put the start there). Seconds, not minutes, and not a pixel changes.
    if clip.fastCopy {
        var args = ["-ss", String(format: "%.4f", clip.start + 0.001), "-i", clip.source,
                    "-t", String(format: "%.4f", clip.end - clip.start),
                    "-map", "0:v:0", "-map", "0:a?", "-map_metadata", "-1", "-c:v", "copy"]
        if info.videoCodec == "hevc" { args += ["-tag:v", "hvc1"] }
        args += audio + ["-avoid_negative_ts", "make_zero"] + tags
        if await runFFmpeg(args, length: clip.end - clip.start, progress: progress) == nil {
            return finish(part, out)
        }
        try? FileManager.default.removeItem(at: part)
        if Running.wasStopped(Running.job) { return "остановлено" }
    }

    // Slow way, frame-exact: the picture is encoded again.
    let hevc = info.videoCodec == "hevc"
    let tenBit = info.pixFmt.contains("10")
    let rate = max(info.videoBitrate * 13 / 10, 8_000_000)
    var args = ["-ss", String(format: "%.4f", clip.start), "-i", clip.source,
                "-t", String(format: "%.4f", clip.end - clip.start),
                "-map", "0:v:0", "-map", "0:a?", "-map_metadata", "-1",
                "-c:v", hevc ? "hevc_videotoolbox" : "h264_videotoolbox",
                "-b:v", String(rate), "-tag:v", hevc ? "hvc1" : "avc1"]
    if hevc && tenBit { args += ["-profile:v", "main10", "-pix_fmt", "p010le"] }
    if !hevc { args += ["-pix_fmt", "yuv420p"] }
    args += audio + tags
    if let error = await runFFmpeg(args, length: clip.end - clip.start, progress: progress) {
        try? FileManager.default.removeItem(at: part)
        return error
    }
    return finish(part, out)
}

private func finish(_ part: URL, _ out: URL) -> String? {
    do {
        if FileManager.default.fileExists(atPath: out.path) {
            _ = try FileManager.default.replaceItemAt(out, withItemAt: part)
        } else {
            try FileManager.default.moveItem(at: part, to: out)
        }
    } catch {
        return "Не смог сохранить файл: \(error.localizedDescription)"
    }
    return nil
}

/// A copy the Mac player can open (for .mkv and other containers it cannot): same picture
/// and sound, only repacked. Kept in the cache; the cut is still made from the original.
func playableCopy(of url: URL, info: MediaInfo, progress: @escaping @Sendable (Double) -> Void) async -> URL? {
    let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Rushcut", isDirectory: true)
    try? FileManager.default.createDirectory(at: caches, withIntermediateDirectories: true)
    let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
    let stamp = "\(url.path)|\((attrs?[.size] as? Int) ?? 0)|\((attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)"
    var hash: UInt64 = 1469598103934665603
    for b in stamp.utf8 { hash = (hash ^ UInt64(b)) &* 1099511628211 }
    let copy = caches.appendingPathComponent(String(hash, radix: 16) + ".mp4")
    if FileManager.default.fileExists(atPath: copy.path) { return copy }
    let part = caches.appendingPathComponent(String(hash, radix: 16) + ".part.mp4")
    var args = ["-i", url.path, "-map", "0:v:0", "-map", "0:a?", "-c", "copy"]
    if info.videoCodec == "hevc" { args += ["-tag:v", "hvc1"] }
    args.append(part.path)
    if await runFFmpeg(args, length: info.duration, progress: progress) != nil {
        // Not every sound can sit in mp4: try again with the sound made AAC.
        var again = ["-i", url.path, "-map", "0:v:0", "-map", "0:a?", "-c:v", "copy", "-c:a", "aac", "-b:a", "320k"]
        if info.videoCodec == "hevc" { again += ["-tag:v", "hvc1"] }
        again.append(part.path)
        if await runFFmpeg(again, length: info.duration, progress: progress) != nil {
            try? FileManager.default.removeItem(at: part)
            return nil
        }
    }
    try? FileManager.default.moveItem(at: part, to: copy)
    return copy
}
