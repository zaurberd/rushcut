import SwiftUI

private let rangeColor = Color(red: 1.0, green: 0.75, blue: 0.2)
private let clipColor = Color(red: 0.3, green: 0.7, blue: 1.0)

/// The whole recording: pictures along it, the pieces already cut (blue), the marks (yellow).
struct Overview: View {
    @ObservedObject var store: Store
    @ObservedObject var clock: Clock
    @GestureState private var dragging = false

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let len = max(store.duration, 0.001)
            Canvas { ctx, size in
                ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(white: 0.08)))
                // Pictures: tiles of the frame's shape, each showing the moment at its middle.
                let tileW = max(40, h * 16 / 9)
                let n = Int((w / tileW).rounded(.up))
                if !store.thumbs.isEmpty {
                    for i in 0..<n {
                        let mid = (Double(i) + 0.5) * tileW / w * len
                        let pick = store.thumbs.min { abs($0.0 - mid) < abs($1.0 - mid) }!
                        ctx.draw(Image(decorative: pick.1, scale: 1),
                                 in: CGRect(x: Double(i) * tileW, y: 0, width: tileW - 1, height: h))
                    }
                    ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black.opacity(0.25)))
                }
                for c in store.clips(of: store.source) {
                    let r = CGRect(x: c.start / len * w, y: h - 8, width: max(2, c.length / len * w), height: 8)
                    ctx.fill(Path(r), with: .color(clipColor))
                }
                for j in store.jobs where j.clip.source == store.source?.path && j.state != .done {
                    let r = CGRect(x: j.clip.start / len * w, y: h - 8, width: max(2, j.clip.length / len * w), height: 8)
                    ctx.fill(Path(r), with: .color(clipColor.opacity(0.5)))
                }
                if let (a, b) = store.shownRange {
                    let r = CGRect(x: a / len * w, y: 0, width: max(2, (b - a) / len * w), height: h)
                    ctx.fill(Path(r), with: .color(rangeColor.opacity(0.28)))
                    ctx.stroke(Path(r), with: .color(rangeColor), lineWidth: 2)
                }
                let x = clock.now / len * w
                ctx.fill(Path(CGRect(x: x - 1, y: 0, width: 2, height: h)), with: .color(.white))
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .updating($dragging) { _, on, _ in on = true }
                .onChanged { v in
                    store.scrub(true)
                    store.seek(Double(v.location.x / w) * len)
                })
            .onChange(of: dragging) { _, on in if !on { store.scrub(false) } }
        }
    }
}

/// A minute around the playhead, for exact marks: drag it like tape.
struct Loupe: View {
    @ObservedObject var store: Store
    @ObservedObject var clock: Clock
    let window: Double = 60
    @State private var dragFrom: (Double, CGFloat)?
    @GestureState private var dragging = false

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let start = clock.now - window / 2
            let px = w / window
            Canvas { ctx, size in
                ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(white: 0.12)))
                for c in store.clips(of: store.source) {
                    let r = CGRect(x: (c.start - start) * px, y: 0, width: c.length * px, height: h)
                    ctx.fill(Path(r), with: .color(clipColor.opacity(0.35)))
                }
                if let (a, b) = store.shownRange {
                    let r = CGRect(x: (a - start) * px, y: 0, width: (b - a) * px, height: h)
                    ctx.fill(Path(r), with: .color(rangeColor.opacity(0.3)))
                    if store.markIn != nil {
                        ctx.fill(Path(CGRect(x: (a - start) * px - 1, y: 0, width: 3, height: h)), with: .color(rangeColor))
                    }
                    if store.markOut != nil {
                        ctx.fill(Path(CGRect(x: (b - start) * px - 1, y: 0, width: 3, height: h)), with: .color(rangeColor))
                    }
                }
                var s = start.rounded(.up)
                while s < start + window {
                    if s >= 0 && s <= store.duration {
                        let x = (s - start) * px
                        let big = Int(s) % 5 == 0
                        ctx.fill(Path(CGRect(x: x, y: 0, width: 1, height: big ? h * 0.55 : h * 0.25)),
                                 with: .color(.white.opacity(big ? 0.6 : 0.3)))
                        if Int(s) % 10 == 0 {
                            ctx.draw(Text(timecode(s, frames: false)).font(.system(size: 9)).foregroundColor(.white.opacity(0.6)),
                                     at: CGPoint(x: x + 3, y: h - 7), anchor: .leading)
                        }
                    }
                    s += 1
                }
                ctx.fill(Path(CGRect(x: w / 2 - 1, y: 0, width: 2, height: h)), with: .color(.white))
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .updating($dragging) { _, on, _ in on = true }
                .onChanged { v in
                    store.scrub(true)
                    if dragFrom == nil { dragFrom = (clock.now, v.startLocation.x) }
                    let (t0, x0) = dragFrom!
                    store.seek(t0 - Double(v.location.x - x0) / px)
                })
            .onChange(of: dragging) { _, on in if !on { dragFrom = nil; store.scrub(false) } }
        }
    }
}

struct TimeLabel: View {
    @ObservedObject var store: Store
    @ObservedObject var clock: Clock

    var body: some View {
        HStack(spacing: 10) {
            Text(timecode(clock.now, fps: store.fps))
                .font(.system(size: 15, weight: .semibold, design: .monospaced))
            Text("/ " + timecode(store.duration, frames: false))
                .font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary)
            HStack(spacing: 2) {
                Text("Скорость").font(.system(size: 12)).foregroundStyle(.secondary).padding(.trailing, 4)
                ForEach(Store.speeds, id: \.self) { s in
                    let on = s == clock.speed && clock.rate >= 0
                    Button { store.setSpeed(s) } label: {
                        Text("×" + String(format: "%g", s))
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(on ? Color.black : .secondary)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(RoundedRectangle(cornerRadius: 5).fill(on ? Color.orange : .secondary.opacity(0.15)))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if clock.rate < 0 {
                    Text("◀︎ ×" + String(format: "%g", -clock.rate))
                        .font(.system(size: 14, weight: .bold)).foregroundStyle(.orange).padding(.leading, 4)
                }
            }
            .help("L — быстрее, J — медленнее, K — ×1")
            .fixedSize()
        }
    }
}
