import AVKit
import SwiftUI
import UniformTypeIdentifiers

struct PlayerView: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> AVPlayerView {
        let v = AVPlayerView()
        v.player = player
        v.controlsStyle = .none
        v.videoGravity = .resizeAspect
        return v
    }
    func updateNSView(_ v: AVPlayerView, context: Context) {}
}

struct ContentView: View {
    @ObservedObject var store: Store

    var body: some View {
        HSplitView {
            Sidebar(store: store)
                .frame(minWidth: 260, idealWidth: 320, maxWidth: 480)
            Main(store: store)
                .frame(minWidth: 640)
        }
        .onDrop(of: [.fileURL], isTargeted: nil) { items in
            guard let item = items.first else { return false }
            _ = item.loadObject(ofClass: URL.self) { url, _ in
                if let url { Task { @MainActor in Store.shared.open(url) } }
            }
            return true
        }
    }
}

struct Main: View {
    @ObservedObject var store: Store
    @FocusState private var noteFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Color.black
                PlayerView(player: store.player)
                if store.source == nil {
                    VStack(spacing: 8) {
                        Text("Перетащи сюда запись или выбери её слева").font(.title3)
                        Text("⌘O — открыть файл").foregroundStyle(.secondary)
                    }.foregroundStyle(.white.opacity(0.7))
                }
                if let l = store.loading {
                    Text(l).padding(10).background(.black.opacity(0.7)).cornerRadius(8).foregroundStyle(.white)
                }
            }
            .frame(minHeight: 260)

            VStack(spacing: 6) {
                Overview(store: store, clock: store.clock).frame(height: 54).cornerRadius(4)
                Loupe(store: store, clock: store.clock).frame(height: 26).cornerRadius(4)
                HStack {
                    TimeLabel(store: store, clock: store.clock)
                    Spacer()
                    marks
                }
                cutRow
                if let m = store.message {
                    HStack {
                        Text(m).foregroundStyle(.orange).lineLimit(2)
                        Spacer()
                        Button("✕") { store.message = nil }.buttonStyle(.plain)
                    }
                }
                Text("Пробел — пауза · L — быстрее, J — медленнее, K — обычная скорость, Shift+J — назад · ←/→ — кадр, с Shift — секунда · ↑/↓ — 10 с, с Shift — минута · I/O — начало/конец, с Shift — перейти к ним · F — подписать · ⏎ — вырезать · Esc — снять отметки")
                    .font(.system(size: 10)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(10)
        }
        .onChange(of: store.focusNote) { _, v in if v { noteFocused = true; store.focusNote = false } }
    }

    private var marks: some View {
        HStack(spacing: 12) {
            Button("Начало (I)") { store.setIn() }
            Text(store.markIn.map { timecode($0, fps: store.fps) } ?? "—").monospaced()
            Button("Конец (O)") { store.setOut() }
            Text(store.markOut.map { timecode($0, fps: store.fps) } ?? "—").monospaced()
            if let (a, b) = store.range {
                Text(spoken(b - a)).bold().foregroundStyle(.orange)
            }
        }
        .disabled(store.source == nil)
    }

    private var cutRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let e = store.editing {
                HStack(spacing: 8) {
                    Text("Раздвигаю «\(e.note.isEmpty ? e.fileName : e.note)»: двигай начало и конец, потом «Заменить»")
                        .foregroundStyle(.orange)
                    Spacer()
                    Button("Начало −5 с") { store.widen(start: -5) }
                    Button("Конец +5 с") { store.widen(end: 5) }
                }
            }
            HStack(spacing: 8) {
                noteField
                folderMenu
                if store.editing != nil {
                    Button("Заменить") { store.cut() }.keyboardShortcut(.defaultAction)
                    Button("Как новый") { store.cut(asNew: true) }
                    Button("Отмена") { store.clearMarks() }
                } else {
                    Button("Вырезать ⏎") { store.cut() }.disabled(store.range == nil)
                }
            }
        }
    }

    /// The note, with the name Tab would put in shown grey: after what is typed, or alone when empty.
    private var noteField: some View {
        let hint = store.suggestion(for: store.note)
        return ZStack(alignment: .leading) {
            if let hint {
                Group {
                    if store.note.isEmpty {
                        Text(hint).foregroundColor(.secondary) + Text("   Tab — подставить").foregroundColor(.secondary.opacity(0.6))
                    } else {
                        Text(store.note).foregroundColor(.clear)
                            + Text(String(hint.dropFirst(store.note.count))).foregroundColor(.secondary)
                            + Text("   Tab").foregroundColor(.secondary.opacity(0.6))
                    }
                }
                .lineLimit(1).allowsHitTesting(false)
            }
            TextField(hint == nil ? "Что за кусок: «погоня на вертолёте», «смешное падение»…" : "", text: $store.note)
                .textFieldStyle(.plain)
                .focused($noteFocused)
                .onSubmit { store.cut() }
        }
        .padding(.horizontal, 6).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 5).fill(Color(nsColor: .textBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 5).stroke(noteFocused ? Color.accentColor : Color.secondary.opacity(0.3),
                                                          lineWidth: noteFocused ? 2 : 1))
    }

    private var folderMenu: some View {
        Menu {
            ForEach(store.recentFolders, id: \.self) { u in
                Button(u.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")) { store.useFolder(u) }
            }
            if !store.recentFolders.isEmpty { Divider() }
            Button("Выбрать папку…") { store.chooseFolder() }
        } label: {
            Label(store.folder?.lastPathComponent ?? "Куда сохранять…", systemImage: "folder")
        }
        .frame(maxWidth: 220)
        .help(store.folder?.path ?? "Папка для кусков")
    }
}

/// The pieces still being cut: the one now with its bar, the rest waiting, failed ones with why.
struct Queue: View {
    @ObservedObject var store: Store

    var body: some View {
        if !store.jobs.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Режется").font(.caption).bold().foregroundStyle(.secondary)
                ForEach(store.jobs) { j in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(j.clip.note.isEmpty ? j.clip.fileName : j.clip.note).lineLimit(1)
                            Spacer()
                            Text(spoken(j.clip.length)).font(.caption).monospacedDigit()
                                .foregroundStyle(j.clip.length > 600 ? .orange : .secondary)
                            switch j.state {
                            case .waiting: Text("ждёт").font(.caption).foregroundStyle(.secondary)
                            case .running: Text("\(Int(j.progress * 100))%").font(.caption).monospacedDigit()
                            default: EmptyView()
                            }
                            Button("✕") { store.dismissJob(j.id) }.buttonStyle(.plain).foregroundStyle(.secondary)
                                .help(j.state == .running ? "Остановить резку" : "Убрать из очереди")
                        }
                        if j.state == .running { ProgressView(value: j.progress) }
                        if case .failed(let e) = j.state {
                            Text(e).font(.caption).foregroundStyle(.red).lineLimit(3).help(e)
                        }
                    }
                }
            }
            .padding(8)
            .background(Color.accentColor.opacity(0.08))
            .cornerRadius(6)
            .padding(.horizontal, 8)
        }
    }
}

struct Sidebar: View {
    @ObservedObject var store: Store

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $store.tab) {
                Text("Записи").tag(0)
                let n = store.cuttingCount
                Text(n > 0 ? "Куски (\(store.clips.count)) · режу \(n)" : "Куски (\(store.clips.count))").tag(1)
            }
            .pickerStyle(.segmented).labelsHidden().padding(8)
            if store.tab == 0 { Sources(store: store) } else { Library(store: store) }
        }
    }
}

struct Sources: View {
    @ObservedObject var store: Store

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(store.browseFolder?.lastPathComponent ?? "Папка не выбрана").bold().lineLimit(1)
                Spacer()
                Button("Папка…") { store.chooseBrowseFolder() }
            }.padding(.horizontal, 8).padding(.bottom, 6)
            // Not a List: its rows have edges that take no clicks. Here the whole row is the button.
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(store.browseFiles, id: \.self) { u in
                        SourceRow(name: u.deletingPathExtension().lastPathComponent, count: store.clips(of: u).count,
                                  current: u == store.source) { store.open(u) }
                    }
                }
            }
            .background(Color(nsColor: .controlBackgroundColor))
        }
    }
}

struct SourceRow: View {
    let name: String
    let count: Int
    let current: Bool
    let open: () -> Void
    @State private var hover = false

    var body: some View {
        let row = Button(action: open) {
            HStack(spacing: 8) {
                Text(name).fontWeight(current ? .bold : .regular)
                Spacer()
                if count > 0 { Text("(кусков: \(count))").font(.caption).foregroundStyle(.blue) }
            }
            .padding(.horizontal, 16).padding(.vertical, 6)
            .frame(maxWidth: .infinity)
            .background(current ? Color.accentColor.opacity(0.2) : hover ? Color.primary.opacity(0.06) : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        // Also with the first click, when another app is in front.
        if #available(macOS 15, *) { row.allowsWindowActivationEvents(true) } else { row }
    }
}

struct Library: View {
    @ObservedObject var store: Store
    @State private var query = ""

    var shown: [Clip] {
        let q = query.lowercased().split(separator: " ")
        guard !q.isEmpty else { return store.clips }
        return store.clips.filter { c in
            let hay = (c.note + " " + c.fileName + " " + c.folderName + " " + c.sourceName).lowercased()
            return q.allSatisfy { hay.contains($0) }
        }
    }

    var body: some View {
        VStack(spacing: 6) {
            Queue(store: store)
            TextField("Поиск по кускам", text: $query).textFieldStyle(.roundedBorder).padding(.horizontal, 8)
            List(shown, selection: $store.selection) { c in
                ClipRow(clip: c)
                    .contextMenu {
                        Button("Раздвинуть (открыть в исходнике)") { store.reopen(c) }
                        Button("Показать в Finder") { store.reveal(c) }
                        Button("В DaVinci (выбранные)") { store.exportToResolve(chosen(c)) }
                        Divider()
                        Button("Убрать из списка (файл останется)") { store.forget(store.selection.contains(c.id) ? store.selection : [c.id]) }
                    }
                    .tag(c.id)
            }
            .contextMenu(forSelectionType: UUID.self) { _ in } primaryAction: { ids in
                if let id = ids.first, let c = store.clips.first(where: { $0.id == id }) { store.reopen(c) }
            }
            HStack {
                Button("В DaVinci") {
                    store.exportToResolve(store.selection.isEmpty ? shown : store.clips.filter { store.selection.contains($0.id) })
                }
                .help("Таймлайн для DaVinci: куски ссылаются на целые записи, края можно тянуть")
                Spacer()
                Text(store.selection.isEmpty ? "все \(shown.count)" : "выбрано \(store.selection.count)")
                    .font(.caption).foregroundStyle(.secondary)
            }.padding(8)
        }
    }

    private func chosen(_ c: Clip) -> [Clip] {
        store.selection.contains(c.id) ? store.clips.filter { store.selection.contains($0.id) } : [c]
    }
}

struct ClipRow: View {
    let clip: Clip

    var body: some View {
        let here = FileManager.default.fileExists(atPath: clip.file)
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(clip.note.isEmpty ? clip.fileName : clip.note).lineLimit(2)
                    .foregroundStyle(here ? .primary : .secondary)
                Spacer()
                Text(spoken(clip.length)).font(.callout).monospacedDigit().foregroundStyle(.blue)
            }
            Text("\(clip.sourceName) \(timecode(clip.start, frames: false))–\(timecode(clip.end, frames: false))")
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Text("📁 \(clip.folderName)" + (here ? "" : " · файла нет"))
                .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(.vertical, 2)
        .help(clip.file)
    }
}
