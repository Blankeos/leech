<p align="center"><img src="docs/icon.png" width="128" alt="Leech icon: a blood drop with a download arrow"></p>

# Leech 🩸

A Mac app that pulls video and sound off the web, ready for the edit. It is a front end for
[yt-dlp](https://github.com/yt-dlp/yt-dlp), written in [Blood](https://github.com/anomalyco/blood), and it looks the part: every
download is a vein that fills, and the queue drains into a pool at the bottom of the window.

![The queue, with downloads in every state](docs/shots/queue.jpg)

> Early days. The queue, the downloads and the conversions are in daily shape; the rest is still being proven.

## What it does

- **Paste and go.** ⌘V anywhere in the window adds every link on the clipboard. Drag links in, or let Leech offer the
  one you just copied. Titles, thumbnails and lengths show up while you decide.
- **Many at once.** A real queue: several downloads run side by side, each with its own speed, time left and size.
  Pause, resume, cancel, retry, reorder. The queue is still there after you quit.
- **Playlists and channels** open as a list you tick.
- **Presets for editors.** Edit-ready (H.264 and AAC in an MP4, constant frame rate), ProRes proxy, best quality,
  1080p, small, and sound as WAV, MP3 or M4A. Save your own, rename, reorder, import and export them.
- **Every knob.** Quality and frame rate caps, codec, container, HDR, convert after download, trim to a stretch, split by
  chapters, sound format and bitrate, loudness levelling, subtitles, thumbnails, metadata, SponsorBlock, file name
  patterns with a live preview, speed limit, proxy, retries, cookies from a browser, and a field for raw yt-dlp
  arguments. One button copies the exact yt-dlp command a download runs.
- **Errors in plain words**, each with a way out: sign-in needed, not available in your country, yt-dlp out of date.
- **Looks after itself.** On first run it fetches yt-dlp from its official release, checks the SHA-256 the release
  publishes, and keeps it current. It uses the ffmpeg you already have.

| | |
|---|---|
| ![Options](docs/shots/options.jpg) | ![Welcome](docs/shots/welcome.jpg) |
| ![A playlist being picked from](docs/shots/playlist.jpg) | ![Settings](docs/shots/settings.jpg) |

## Install with Homebrew

```sh
brew install --cask blankeos/tap/leech
```

This also installs ffmpeg, which does the merging, converting and trimming. Leech fetches yt-dlp itself on first run.

### First launch

Leech is not notarized by Apple, so macOS blocks it the first time. To allow it:

1. Open Leech and close the warning.
2. Go to **System Settings > Privacy & Security** and scroll down to **Security**.
3. Click **Open Anyway** next to Leech.

macOS asks again after each update. If you would rather not allow it, [build it yourself](#build-it-yourself).

## Build it yourself

You need macOS 15 or later on an Apple silicon Mac, the Xcode Command Line Tools, [Blood](https://github.com/anomalyco/blood) 0.0.20 and [just](https://github.com/casey/just).

```sh
just run      # from source
just bundle   # builds dist/Leech.app
```

Without Homebrew's cask you need ffmpeg yourself: `brew install ffmpeg`. YouTube also wants a
JavaScript runtime for the full list of formats; Leech uses deno, node or bun if one is installed.

Links on the command line go straight into the queue, and `--leave` downloads them and quits:

```sh
./build/leech "https://…" "https://…" --leave
```

## Keys

| | |
|---|---|
| ⌘V | Add the links on the clipboard |
| ⌘↩ | Download everything that is ready |
| ⌘O | Options |
| ↑ ↓ · Space · ⌘⌫ | Select · pause or resume · cancel or remove |
| ⌥↑ ⌥↓ | Move the selected download |
| ⌘. · ⌘R · ⌘K | Pause or resume all · retry what failed · clear what is done |
| ⌘Y · ⌘, · ⌘/ | History · settings · all shortcuts |

## How it is built

Blood holds the logic, the interface and the liquid's shader. A thin Objective-C layer (`mac/`) starts the child
processes, draws through Metal and talks to AppKit. yt-dlp, ffprobe and ffmpeg always get argument arrays, never a
shell. `AGENTS.md` maps the files.

```sh
just test     # queue, progress parsing, arguments, file names, persistence
just shots    # stills of every screen, drawn without a window
```

Only download what you have the right to.

## Licence

MIT
