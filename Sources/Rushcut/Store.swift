import AppKit
import AVFoundation
import SwiftUI

/// The playhead, apart from the rest so 30 updates a second redraw only what shows time.
@MainActor final class Clock: ObservableObject {
    @Published var now: Double = 0
    @Published var rate: Float = 0
    /// What play (space) starts with: set by L, J and the speed buttons.
    @Published var speed: Float = 1
}

struct Job: Identifiable {
    enum State: Equatable { case waiting, running, done, failed(String) }
    let id = UUID()
    var clip: Clip
    var replacing: Bool
    var progress: Double = 0
    var state: State = .waiting
}

@MainActor final class Store: ObservableObject {
    static let shared = Store()

    let player = AVPlayer()
    let clock = Clock()

    @Published var source: URL?
    @Published var info: MediaInfo?
    @Published var duration: Double = 0
    @Published var loading: String?
    @Published var markIn: Double?
    @Published var markOut: Double?
    @Published var note = ""
    @Published var folder: URL?
    @Published var recentFolders: [URL] = []
    @Published var browseFolder: URL?
    @Published var browseFiles: [URL] = []
    @Published var clips: [Clip] = [] { didSet { LibraryFile.save(clips) } }
    @Published var jobs: [Job] = []
    @Published var editing: Clip?
    @Published var thumbs: [(Double, CGImage)] = []
    @Published var message: String?
    @Published var focusNote = false
    @Published var tab = 0
    @Published var selection: Set<UUID> = []

    private var infos: [String: MediaInfo] = [:]
    private var seeking = false
    private var scrubbing = false
    private var resumeRate: Float = 0
    private var pendingSeek: Double?
    private var cutting = false
    private var thumbTask: Task<Void, Never>?
    /// RUSHCUT_HOME (checks, screenshots) keeps the settings apart from the real ones.
    private let defaults = ProcessInfo.processInfo.environment["RUSHCUT_HOME"] != nil
        ? UserDefaults(suiteName: "rushcut-test")! : UserDefaults.standard

    static let videoTypes: Set<String> = ["mp4", "mov", "m4v", "mkv", "avi", "webm", "mts", "m2ts", "ts", "flv"]

    init() {
        clips = LibraryFile.load()
        defaults.removeObject(forKey: "positions")
        recentFolders = (defaults.stringArray(forKey: "recentFolders") ?? []).map { URL(fileURLWithPath: $0) }
        folder = recentFolders.first
        refreshNames()
        if let b = defaults.string(forKey: "browseFolder") { setBrowse(URL(fileURLWithPath: b)) }
        player.actionAtItemEnd = .pause
        player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time.seconds) }
        }
    }

    private func tick(_ t: Double) {
        // Mid-drag or mid-seek the player still reports the old place.
        guard t.isFinite, !scrubbing, !seeking else { return }
        clock.now = t
        if clock.rate != player.rate { clock.rate = player.rate }
    }

    var fps: Double { info?.fps ?? 30 }

    // MARK: opening

    func setBrowse(_ dir: URL) {
        browseFolder = dir
        defaults.set(dir.path, forKey: "browseFolder")
        let items = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil,
                                                                  options: [.skipsHiddenFiles])) ?? []
        browseFiles = items.filter { Self.videoTypes.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    func chooseBrowseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Открыть"
        panel.message = "Папка с записями"
        if panel.runModal() == .OK, let u = panel.url { setBrowse(u) }
    }

    func chooseFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.movie, .video, .mpeg4Movie, .quickTimeMovie]
        panel.allowsOtherFileTypes = true
        if panel.runModal() == .OK, let u = panel.url { open(u) }
    }

    func open(_ url: URL, at start: Double? = nil, marks: (Double, Double)? = nil) {
        if url == source {
            if let marks { markIn = marks.0; markOut = marks.1 }
            if let start { seek(start) }
            return
        }
        rate = 0
        player.replaceCurrentItem(with: nil)
        source = url
        info = nil
        duration = 0
        markIn = marks?.0
        markOut = marks?.1
        thumbs = []
        thumbTask?.cancel()
        message = nil
        if url.deletingLastPathComponent() != browseFolder { setBrowse(url.deletingLastPathComponent()) }
        Task {
            loading = "Открываю…"
            let found = await Task.detached { probe(url.path) }.value
            guard source == url else { return }
            guard let found else {
                loading = nil
                message = FileManager.default.fileExists(atPath: url.path)
                    ? "Не смог прочитать видео: \(url.lastPathComponent)"
                    : "Файла нет на месте (диск не подключён?): \(url.path)"
                return
            }
            info = found
            infos[url.path] = found
            duration = found.duration
            var playURL = url
            let playable = (try? await AVURLAsset(url: url).load(.isPlayable)) ?? false
            if !playable {
                loading = "Готовлю запись к просмотру… 0%"
                let copy = await playableCopy(of: url, info: found) { p in
                    Task { @MainActor in
                        if Store.shared.source == url { Store.shared.loading = "Готовлю запись к просмотру… \(Int(p * 100))%" }
                    }
                }
                guard source == url else { return }
                guard let copy else { loading = nil; message = "Этот файл не открывается даже через ffmpeg"; return }
                playURL = copy
            }
            loading = nil
            let asset = AVURLAsset(url: playURL)
            player.replaceCurrentItem(with: AVPlayerItem(asset: asset))
            seeking = false
            pendingSeek = nil
            let resume = start ?? (marks.map { max(0, $0.0 - 2) }) ?? 0
            seek(resume < duration - 1 ? resume : 0)
            makeThumbs(asset, for: url)
        }
    }

    private func makeThumbs(_ asset: AVAsset, for url: URL) {
        let length = duration
        thumbTask = Task {
            let gen = AVAssetImageGenerator(asset: asset)
            gen.maximumSize = CGSize(width: 240, height: 136)
            gen.appliesPreferredTrackTransform = true
            gen.requestedTimeToleranceBefore = CMTime(seconds: 20, preferredTimescale: 600)
            gen.requestedTimeToleranceAfter = CMTime(seconds: 20, preferredTimescale: 600)
            let n = 60
            let times = (0..<n).map { CMTime(seconds: (Double($0) + 0.5) * length / Double(n), preferredTimescale: 600) }
            var got: [(Double, CGImage)] = []
            for await result in gen.images(for: times) {
                if Task.isCancelled || source != url { return }
                if let img = try? result.image {
                    got.append((result.requestedTime.seconds, img))
                    if got.count % 10 == 0 || got.count == n { thumbs = got }
                }
            }
            if source == url { thumbs = got }
        }
    }

    // MARK: playing

    func seek(_ t: Double) {
        let t = min(max(0, t), max(0, duration))
        clock.now = t
        if seeking { pendingSeek = t; return }
        seeking = true
        player.seek(to: CMTime(seconds: t, preferredTimescale: 6000), toleranceBefore: .zero, toleranceAfter: .zero) { _ in
            Task { @MainActor in
                let s = Store.shared
                s.seeking = false
                if let next = s.pendingSeek { s.pendingSeek = nil; s.seek(next) }
            }
        }
    }

    /// The speed now; while the playhead is being dragged, the one that comes back on release.
    private var rate: Float {
        get { scrubbing ? resumeRate : player.rate }
        set {
            if scrubbing { resumeRate = newValue } else { player.rate = newValue }
            clock.rate = newValue
        }
    }

    func togglePlay() { rate = rate == 0 ? clock.speed : 0 }

    static let speeds: [Float] = [1, 1.5, 2, 4]

    /// The speed is kept: pausing and playing again goes on with it.
    func setSpeed(_ s: Float) {
        clock.speed = s
        if rate != 0 { rate = s }
    }

    /// L: play, then faster each press.
    func faster() {
        if rate > 0 { setSpeed(Self.speeds.first { $0 > clock.speed } ?? Self.speeds.last!) } else { rate = clock.speed }
    }

    /// J: slower each press, down to normal.
    func slower() {
        setSpeed(Self.speeds.last { $0 < clock.speed } ?? 1)
    }

    /// Shift+J: backwards, faster each press (1, 2, 4, 8, 16).
    func backwards() {
        guard player.currentItem?.canPlayReverse == true else { seek(clock.now - 5); return }
        rate = rate >= 0 ? -1 : max(rate * 2, -16)
    }

    func stop() { rate = 0 }

    /// Dragging the playhead: playback waits, so it does not pull the playhead back, and goes on after.
    func scrub(_ on: Bool) {
        guard on != scrubbing else { return }
        if on {
            resumeRate = player.rate
            scrubbing = true
            player.pause()
        } else {
            scrubbing = false
            rate = resumeRate
        }
    }

    func step(frames: Int) {
        rate = 0
        seek(clock.now + Double(frames) / fps)
    }

    func nudge(_ seconds: Double) { seek(clock.now + seconds) }

    // MARK: name suggestions

    struct Name { let stem: String; let date: Date; let dir: URL }
    /// File names in the target folder (and pieces still in the queue), newest first.
    private(set) var folderNames: [Name] = []

    func refreshNames() {
        var names: [Name] = []
        if let folder {
            // Subfolders too: pieces sorted into "Missions/Mandy" still count.
            let walk = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.contentModificationDateKey],
                                                      options: [.skipsHiddenFiles, .skipsPackageDescendants])
            while let u = walk?.nextObject() as? URL {
                guard Self.videoTypes.contains(u.pathExtension.lowercased()) else { continue }
                let d = (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                names.append(Name(stem: u.deletingPathExtension().lastPathComponent, date: d, dir: u.deletingLastPathComponent()))
            }
        }
        for j in jobs where j.state == .waiting || j.state == .running {
            names.append(Name(stem: (j.clip.fileName as NSString).deletingPathExtension, date: Date(),
                              dir: URL(fileURLWithPath: j.clip.file).deletingLastPathComponent()))
        }
        folderNames = names.sorted { $0.date > $1.date }
        objectWillChange.send()
    }

    /// "Mandy 3" -> ("Mandy", 3); "Golf" -> ("Golf", nil).
    private static func split(_ stem: String) -> (String, Int?) {
        if let r = stem.range(of: #"\s+(\d+)$"#, options: .regularExpression),
           let n = Int(stem[r].trimmingCharacters(in: .whitespaces)) {
            return (String(stem[..<r.lowerBound]), n)
        }
        return (stem, nil)
    }

    /// Where a new piece goes: next to the pieces of the same name ("Mandy 4" joins "Missions/Mandy"),
    /// otherwise the chosen folder.
    func folderFor(_ stem: String) -> URL? {
        let base = Self.split(stem).0.lowercased()
        return folderNames.first { Self.split($0.stem).0.lowercased() == base }?.dir ?? folder
    }

    /// What Tab puts into the note: the name in the folder that starts with what is typed
    /// (the newest one), with the next free number. Empty note: the newest name, next number.
    func suggestion(for typed: String) -> String? {
        let t = typed.trimmingCharacters(in: .whitespaces).lowercased()
        if typed.range(of: #"\d$"#, options: .regularExpression) != nil { return nil }
        var bases: [String: (Int, Date)] = [:]   // lowercased base -> (highest number, newest date)
        var spelled: [String: String] = [:]
        for n in folderNames {
            let (base, num) = Self.split(n.stem)
            let k = base.lowercased()
            let old = bases[k]
            bases[k] = (max(old?.0 ?? 0, num ?? 1), max(old?.1 ?? .distantPast, n.date))
            if spelled[k] == nil { spelled[k] = base }
        }
        let pick = bases.filter { t.isEmpty || ($0.key.hasPrefix(t) && $0.key.count >= t.count) }
            .max { $0.value.1 < $1.value.1 }
        guard let (k, v) = pick, let base = spelled[k] else { return nil }
        let full = "\(base) \(v.0 + 1)"
        return full.lowercased() == typed.lowercased() ? nil : full
    }

    // MARK: marks and cutting

    func setIn() { markIn = clock.now; if let o = markOut, o <= clock.now { markOut = nil } }
    func setOut() { markOut = clock.now; if let i = markIn, i >= clock.now { markIn = nil } }
    func clearMarks() { markIn = nil; markOut = nil; if editing != nil { editing = nil; note = "" } }

    var range: (Double, Double)? {
        guard source != nil else { return nil }
        // Both marks, always: one mark alone used to mean "to the end", and cut hours by mistake.
        guard let a = markIn, let b = markOut, b - a > 0.05 else { return nil }
        return (a, b)
    }

    /// What the timeline highlights: with one mark set, from it to the end (or from the start to it),
    /// so a mark is always seen where it went. Cutting still needs both (`range`).
    var shownRange: (Double, Double)? {
        guard source != nil, markIn != nil || markOut != nil else { return nil }
        let a = markIn ?? 0, b = markOut ?? duration
        return b - a > 0.05 ? (a, b) : nil
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Сохранять сюда"
        panel.message = "Куда класть вырезанные куски"
        if let folder { panel.directoryURL = folder }
        if panel.runModal() == .OK, let u = panel.url { useFolder(u) }
    }

    func useFolder(_ u: URL) {
        folder = u
        refreshNames()
        recentFolders.removeAll { $0 == u }
        recentFolders.insert(u, at: 0)
        recentFolders = Array(recentFolders.prefix(12))
        defaults.set(recentFolders.map(\.path), forKey: "recentFolders")
    }

    /// Return pressed: with marks but no words yet, go type them; otherwise cut.
    func enter() {
        guard range != nil else { message = "Поставь начало (I) и конец (O)"; return }
        if note.trimmingCharacters(in: .whitespaces).isEmpty && editing == nil { focusNote = true } else { cut() }
    }

    func cut(asNew: Bool = false) {
        guard let source, let (a, b) = range else { message = "Поставь начало (I) и конец (O)"; return }
        let replacing = editing != nil && !asNew
        if folder == nil && !replacing {
            chooseFolder()
            if folder == nil { return }
        }
        let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
        var clip: Clip
        if replacing, let e = editing {
            clip = e
            clip.start = a
            clip.end = b
            if !text.isEmpty { clip.note = text }
            if clip.source != source.path { clip.source = source.path }
        } else {
            let stem = fileStem(text.isEmpty ? "\(source.deletingPathExtension().lastPathComponent) \(timecode(a, frames: false).replacingOccurrences(of: ":", with: "-"))" : text)
            clip = Clip(file: freeName(stem, in: folderFor(stem) ?? folder!).path, source: source.path, start: a, end: b, note: text)
        }
        jobs.append(Job(clip: clip, replacing: replacing))
        refreshNames()
        message = nil
        note = ""
        markIn = nil
        markOut = nil
        editing = nil
        focusNote = false
        // Out of the note field, so Space, J/L and I/O drive the player again at once.
        NSApp.keyWindow?.makeFirstResponder(nil)
        pump()
    }

    private func freeName(_ stem: String, in dir: URL) -> URL {
        let taken = Set(jobs.filter { $0.state == .waiting || $0.state == .running }.map(\.clip.file))
        var n = 1
        while true {
            let name = n == 1 ? "\(stem).mp4" : "\(stem) \(n).mp4"
            let u = dir.appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: u.path) && !taken.contains(u.path) { return u }
            n += 1
        }
    }

    private func pump() {
        guard !cutting, let i = jobs.firstIndex(where: { $0.state == .waiting }) else { return }
        cutting = true
        jobs[i].state = .running
        let job = jobs[i]
        let id = job.id
        Task {
            var info = infos[job.clip.source]
            if info == nil {
                info = await Task.detached { probe(job.clip.source) }.value
                if let info { infos[job.clip.source] = info }
            }
            var error: String? = "Исходник не читается: \(job.clip.source)"
            var clip = job.clip
            // Start on the keyframe at or before the mark (a second or two earlier at most):
            // then the piece is copied, not encoded again, in seconds.
            let src = clip.source, from = clip.start
            if let k = await Task.detached(operation: { keyframe(atOrBefore: from, in: src) }).value, from - k < 5 {
                clip.start = k
                clip.fastCopy = true
            }
            if let info {
                let c = clip
                error = await Running.$job.withValue(id) {
                    await cutClip(c, info: info) { p in
                        Task { @MainActor in Store.shared.setProgress(id, p) }
                    }
                }
            }
            // A finished piece leaves the queue: it is in the list of pieces now. A failed one stays, with why.
            if let k = jobs.firstIndex(where: { $0.id == id }) {
                if let error, !Running.wasStopped(id) { jobs[k].state = .failed(error) } else { jobs.remove(at: k) }
            }
            refreshNames()
            if error == nil && !Running.wasStopped(id) {
                clip.fastCopy = false
                clip.created = Date()
                if let k = clips.firstIndex(where: { $0.id == clip.id }) { clips[k] = clip } else { clips.insert(clip, at: 0) }
            }
            cutting = false
            pump()
        }
    }

    func setProgress(_ id: UUID, _ p: Double) {
        if let k = jobs.firstIndex(where: { $0.id == id }), jobs[k].state == .running { jobs[k].progress = p }
    }

    /// Pieces waiting or being cut now.
    var cuttingCount: Int { jobs.filter { $0.state == .waiting || $0.state == .running }.count }

    /// ✕ on a piece: a waiting or failed one leaves the queue, the one being cut is stopped (its half file goes).
    func dismissJob(_ id: UUID) {
        if jobs.first(where: { $0.id == id })?.state == .running { Running.stop(id) } else { jobs.removeAll { $0.id == id } }
    }

    // MARK: library

    /// Back to the recording, with the piece's edges as marks: move them and cut again.
    func reopen(_ clip: Clip) {
        let url = URL(fileURLWithPath: clip.source)
        guard FileManager.default.fileExists(atPath: clip.source) else {
            message = "Исходника нет на месте (диск не подключён?): \(clip.source)"
            return
        }
        editing = clip
        note = clip.note
        open(url, at: max(0, clip.start - 2), marks: (clip.start, clip.end))
    }

    func widen(start: Double = 0, end: Double = 0) {
        if start != 0 { markIn = max(0, (markIn ?? 0) + start); seek(markIn!) }
        if end != 0 { markOut = min(duration, (markOut ?? duration) + end); seek(max(0, markOut! - 2)) }
    }

    func reveal(_ clip: Clip) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: clip.file)]) }

    func forget(_ ids: Set<UUID>) { clips.removeAll { ids.contains($0.id) }; selection.subtract(ids) }

    func clips(of url: URL?) -> [Clip] {
        guard let url else { return [] }
        return clips.filter { $0.source == url.path }
    }

    /// The chosen pieces (or all of them) as a DaVinci timeline.
    func exportToResolve(_ chosen: [Clip]) {
        guard !chosen.isEmpty else { message = "Выбери куски в библиотеке (⌘ или Shift + клик)"; return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.init(filenameExtension: "fcpxml")!]
        panel.nameFieldStringValue = "Rushcut \(DateFormatter.localizedString(from: Date(), dateStyle: .short, timeStyle: .none).replacingOccurrences(of: "/", with: "-")).fcpxml"
        panel.message = "Потом в DaVinci: File > Import > Timeline"
        if let folder { panel.directoryURL = folder }
        guard panel.runModal() == .OK, let out = panel.url else { return }
        let ordered = chosen.sorted { ($0.source, $0.start) < ($1.source, $1.start) }
        Task {
            var known = infos
            for c in ordered where known[c.source] == nil {
                if let i = await Task.detached(operation: { probe(c.source) }).value { known[c.source] = i }
            }
            let missing = ordered.filter { known[$0.source] == nil }
            let usable = ordered.filter { known[$0.source] != nil }
            guard !usable.isEmpty else { message = "Исходники не найдены (диск не подключён?)"; return }
            let xml = fcpxmlTimeline(usable, name: out.deletingPathExtension().lastPathComponent, infos: known)
            do {
                try xml.write(to: out, atomically: true, encoding: .utf8)
                message = "Готово: \(out.lastPathComponent). В DaVinci: File > Import > Timeline"
                    + (missing.isEmpty ? "" : ". Без исходника пропущено: \(missing.count)")
                NSWorkspace.shared.activateFileViewerSelecting([out])
            } catch {
                message = "Не смог записать: \(error.localizedDescription)"
            }
        }
    }

    // MARK: keys

    /// Keys by their place on the keyboard, so they work in the Russian layout too.
    func handleKey(_ e: NSEvent) -> Bool {
        let mods = e.modifierFlags.intersection([.command, .control, .option, .shift])
        if mods.contains(.command) || mods.contains(.control) { return false }
        let shift = mods.contains(.shift)
        switch e.keyCode {
        case 49: togglePlay()                                   // space
        case 40: setSpeed(1)                                    // K: normal speed
        case 38: if shift { backwards() } else { slower() }     // J
        case 37: faster()                                       // L
        case 34: if shift { if let i = markIn { seek(i) } } else { setIn() }    // I
        case 31: if shift { if let o = markOut { seek(o) } } else { setOut() }  // O
        case 123: if shift { nudge(-1) } else { step(frames: -1) }             // ←
        case 124: if shift { nudge(1) } else { step(frames: 1) }               // →
        case 126: nudge(shift ? -60 : -10)                      // ↑
        case 125: nudge(shift ? 60 : 10)                        // ↓
        case 36, 76: enter()                                    // Return
        case 53: clearMarks()                                   // Esc
        case 3: if source != nil { focusNote = true }           // F: words for the piece
        default: return false
        }
        return true
    }
}
