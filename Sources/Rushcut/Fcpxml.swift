import Foundation

/// The chosen pieces as a timeline for DaVinci Resolve (File > Import > Timeline).
/// Each piece points at its WHOLE recording with the cut part as in/out, so in Resolve
/// its edges can be pulled out earlier or later, like any clip from the media pool.
func fcpxmlTimeline(_ clips: [Clip], name: String, infos: [String: MediaInfo]) -> String {
    func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
    let first = clips.compactMap { infos[$0.source] }.first ?? MediaInfo()
    let num = first.fpsNum, den = first.fpsDen
    // Time on the timeline's own clock: whole frames.
    func t(_ frames: Int) -> String { frames == 0 ? "0s" : "\(frames * den)/\(num)s" }
    func fr(_ sec: Double, _ info: MediaInfo) -> Int { Int((sec * info.fps).rounded()) }
    func at(_ frames: Int, _ info: MediaInfo) -> String {
        frames == 0 ? "0s" : "\(frames * info.fpsDen)/\(info.fpsNum)s"
    }

    var resources = ["<format id=\"r1\" frameDuration=\"\(den)/\(num)s\" width=\"\(first.width)\" height=\"\(first.height)\"/>"]
    var formatIds: [String: String] = ["\(first.width)x\(first.height)@\(num)/\(den)": "r1"]
    var assetIds: [String: String] = [:]
    func newId() -> String { "r\(resources.count + 1)" }

    func asset(_ path: String) -> String {
        if let id = assetIds[path] { return id }
        let info = infos[path] ?? first
        let key = "\(info.width)x\(info.height)@\(info.fpsNum)/\(info.fpsDen)"
        var formatId = formatIds[key]
        if formatId == nil {
            formatId = newId()
            formatIds[key] = formatId
            resources.append("<format id=\"\(formatId!)\" frameDuration=\"\(info.fpsDen)/\(info.fpsNum)s\" width=\"\(info.width)\" height=\"\(info.height)\"/>")
        }
        let id = newId()
        assetIds[path] = id
        let link = URL(fileURLWithPath: path).absoluteString
        let heard = info.audioCodec != nil
        resources.append(
            "<asset id=\"\(id)\" name=\"\(esc((path as NSString).lastPathComponent))\" start=\"0s\" "
            + "duration=\"\(at(fr(info.duration, info), info))\" hasVideo=\"1\" hasAudio=\"\(heard ? 1 : 0)\" format=\"\(formatId!)\""
            + (heard ? " audioSources=\"1\" audioChannels=\"\(info.audioChannels)\" audioRate=\"\(info.audioRate)\"" : "")
            + "><media-rep kind=\"original-media\" src=\"\(esc(link))\"/></asset>")
        return id
    }

    var spine: [String] = []
    var offset = 0
    for clip in clips {
        let info = infos[clip.source] ?? first
        let ref = asset(clip.source)
        let inF = fr(clip.start, info)
        let length = max(1, fr(clip.end, info) - inF)
        // Length on the timeline's clock (sources of another rate are counted in its frames).
        let onLine = max(1, Int((Double(length) / info.fps * first.fps).rounded()))
        spine.append("<asset-clip ref=\"\(ref)\" offset=\"\(t(offset))\" start=\"\(at(inF, info))\" "
                     + "duration=\"\(t(onLine))\" name=\"\(esc(clip.note.isEmpty ? clip.fileName : clip.note))\"/>")
        offset += onLine
    }

    return """
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE fcpxml>
    <fcpxml version="1.9">
    <resources>
    \(resources.joined(separator: "\n"))
    </resources>
    <library><event name="\(esc(name))"><project name="\(esc(name))">
    <sequence format="r1" duration="\(t(offset))" tcStart="0s" tcFormat="NDF" audioLayout="stereo" audioRate="48k">
    <spine>
    \(spine.joined(separator: "\n"))
    </spine>
    </sequence></project></event></library>
    </fcpxml>

    """
}
