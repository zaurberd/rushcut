<p align="center"><img src="docs/icon.png" width="128" alt="Rushcut icon"></p>

<h1 align="center">Rushcut</h1>

<p align="center">
  A fast macOS player for going through hours of raw footage and pulling out the good parts —<br>
  mark a piece, name it, keep watching. The cutting happens in the background.
</p>

<p align="center">
  <a href="https://github.com/zaurberd/rushcut/actions/workflows/build.yml"><img src="https://github.com/zaurberd/rushcut/actions/workflows/build.yml/badge.svg" alt="build"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-black" alt="macOS 14+">
  <img src="https://img.shields.io/badge/Swift-SwiftUI%20%2B%20AVKit-orange" alt="Swift">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue" alt="MIT"></a>
</p>

<p align="center"><img src="docs/screenshot.png" alt="Rushcut window" width="900"></p>

## Why

Watching an hour-long recording inside an editor, cutting pieces by hand and adding them to a
project one by one is slow. Rushcut turns it into four keys: **I**, **O**, a few words,
**Return** — and the piece is a file in your folder while you keep watching.

## Features

- **Shuttle like an editor** — L faster, J slower (1×, 1.5×, 2×, 4×), K back to 1×, arrows for frames,
  seconds and minutes. Thumbnails of the whole recording plus a one-minute loupe for exact marks.
- **Cut in the background** — frame-exact, with the Mac's hardware encoder (HEVC stays HEVC) at a
  bitrate above the source's. The queue sits on the left, in the Pieces tab, above the finished pieces; you keep watching and marking while it cuts.
- **Name it and pick a folder** — the piece is saved as `<what you typed>.mp4` in the folder you
  chose; recent folders are one click away.
- **Every piece remembers its source** — the recording and the exact moments are kept in the
  library and written into the file itself (`comment` tag as JSON).
- **Widen it later** — double-click a piece: the recording opens with its edges marked, move
  them earlier or later and press **Replace**.
- **Send to DaVinci Resolve** — export the chosen pieces as an FCPXML timeline whose clips point at
  the *whole* recordings, so their edges can be pulled out in Resolve
  (`File > Import > Timeline`).
- **Any container** — files the Mac player can't open (e.g. `.mkv` from OBS) are repacked into a
  cached copy for viewing; cuts are always made from the original.
- Shows **how many pieces** each recording already gave.
- Keys work by their **position on the keyboard**, so non-Latin layouts work too.

> The interface is in Russian for now.

## Keys

| Key | Action |
| --- | --- |
| `Space` | play / pause |
| `K` | back to normal speed |
| `L` / `J` | faster / slower: 1×, 1.5×, 2×, 4× (kept after a pause) |
| `Shift` + `J` | play backward, press again to go faster |
| `←` / `→` | one frame (with `Shift`: one second) |
| `↑` / `↓` | 10 seconds (with `Shift`: one minute) |
| `I` / `O` | mark start / end (with `Shift`: jump to it) |
| `F` | type what the piece is |
| `Return` | cut |
| `Esc` | clear the marks |

## Install

**Download:** grab `Rushcut-macOS.zip` from [Releases](https://github.com/zaurberd/rushcut/releases),
unzip it and move `Rushcut.app` to Applications. The app is not notarized, so the first time
right-click it and choose **Open** (or run `xattr -dr com.apple.quarantine /Applications/Rushcut.app`).

**Needs** [ffmpeg](https://ffmpeg.org): `brew install ffmpeg`.

**Build from source** (macOS 14+, Xcode or the command line tools):

```sh
git clone https://github.com/zaurberd/rushcut.git
cd rushcut
./build.sh                 # -> ~/Applications/Rushcut.app
./build.sh /Applications   # or anywhere else
```

## How it works

| Part | File |
| --- | --- |
| Window, sidebar, library | `Sources/Rushcut/Views.swift` |
| Timeline with thumbnails, loupe | `Sources/Rushcut/Timeline.swift` |
| Playback, marks, queue, keys | `Sources/Rushcut/Store.swift` |
| ffprobe / ffmpeg: probe, cut, repack | `Sources/Rushcut/Media.swift` |
| Library model | `Sources/Rushcut/Library.swift` |
| DaVinci timeline (FCPXML 1.9) | `Sources/Rushcut/Fcpxml.swift` |

The library lives in `~/Library/Application Support/Rushcut/library.json`. Each entry:

```json
{ "file": "/Footage/clips/Car chase.mp4", "source": "/Recordings/2026-11-19 03-00-22.mp4",
  "start": 125.5, "end": 135.5, "note": "Car chase" }
```

## По-русски

Rushcut — плеер для Mac, чтобы отсматривать длинные записи и сразу вырезать нужные куски.
Ставишь начало (**I**) и конец (**O**), пишешь, что это за кусок, жмёшь **Enter** — кусок
вырезается в выбранную папку в фоне, а ты смотришь дальше. Каждый кусок помнит, из какой записи и
с какой секунды он взят: его можно открыть снова и раздвинуть раньше или позже, а кнопка
«В DaVinci» отдаёт таймлайн, где края кусков тянутся, как у обычных клипов.

## License

[MIT](LICENSE)
