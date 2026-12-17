# SoloTeacher

SoloTeacher is a macOS menu bar companion for Zoom Desktop that keeps your teacher's voice at full volume while muting or lowering other students for you only. It is built for online music and vocal classes where a teacher sings a line and other students repeat it while you practice muted.

- Repository: https://github.com/sreenivasanac/SoloTeacher
- Releases: https://github.com/sreenivasanac/SoloTeacher/releases

## Screenshots

| Menu bar popover | Floating mini bar |
| --- | --- |
| ![SoloTeacher menu bar popover showing active speaker ducked to 12%, Teacher and Other Students sliders, fade speed, and teacher picker](docs/screenshots/popover.png) | ![SoloTeacher floating always-on-top mini bar showing active speaker, ducked level, and Solo toggle](docs/screenshots/minibar.png) |
| *Menu bar popover with demo class data* | *Always-on-top mini bar (does not steal focus from Zoom)* |

## Features

- Independent **Teacher** and **Other Students** volume sliders (from 0% mute to 100%).
- Automatic active-speaker ducking via Zoom Desktop's Accessibility tree, with no host permission and no changes to what anyone else in the meeting hears.
- Native macOS CoreAudio Process Tap (`AudioHardwareCreateProcessTap`), so no virtual audio driver (BlackHole, Loopback) is needed and Zoom's Original Sound for Musicians stays intact.
- Overlap and silence protection: stays at Teacher volume when the teacher overlaps a student and during silence between lines so the next phrase is not clipped.
- Configurable smooth fade (50 ms, 90 ms, or 150 ms) to avoid abrupt cuts.
- Global keyboard shortcut (`⌘⇧E`) to toggle **Hear Everyone** on and off without requiring Input Monitoring permission.
- Saved teacher name(s) remembered across classes, with automatic Host badge highlighting.
- Optional floating always-on-top mini bar showing who is speaking and the current gain level.

## How it works and current limits

Zoom Meetings mix participant audio server-side into a single stream for attendees, and Zoom's in-client Apps SDK restricts active-speaker events to hosts. SoloTeacher works around this locally on macOS:

1. It reads the active speaker from Zoom Desktop (`us.zoom.xos`) through macOS Accessibility.
2. It taps Zoom's audio process with CoreAudio Process Tap (`mutedWhenTapped`) and replays it to your current output device through a smooth gain ramper. If SoloTeacher quits, macOS removes the tap and normal Zoom audio returns immediately.

Known limits:

- **Overlap:** If a student sings at the exact same second as the teacher, Zoom delivers both in one mixed stream. SoloTeacher keeps Teacher volume up during overlap so you do not miss the teacher.
- **Speaker View recommended on Zoom 7.x:** In Zoom 7.x Gallery View, Zoom's accessibility labels do not always mark who is talking when multiple people are unmuted. Switch Zoom to **Speaker View** (without pinning a student) for automatic speaker detection.

## Status

- Verified: Swift 6 build, 15 unit tests (`DuckingEngine`, `GainRamper`, `ZoomAXParser`), signed `.app` bundle (`Developer ID Application`), `--dump` Zoom audio process discovery on macOS 26.7.4 (Apple Silicon) with Zoom 7.1.9, and offscreen Retina UI renders.
- Not yet tested live: an active multi-participant Zoom music class session (both Accessibility active-speaker switching and live CoreAudio Process Tap output with real singing), Intel Macs, and notarized download on a second Mac.

## Quick start

Requirements: macOS 14.2 or later, Zoom Desktop, and Swift 6.2+ (Xcode or Command Line Tools).

```bash
git clone https://github.com/sreenivasanac/SoloTeacher.git
cd SoloTeacher
swift test
./scripts/build-app.sh release
open dist/SoloTeacher.app
```

To install into `/Applications`:

```bash
INSTALL_TO_APPS=1 ./scripts/build-app.sh release
open /Applications/SoloTeacher.app
```

On first launch, grant two one-time macOS permissions in **System Settings > Privacy & Security**:

1. **Accessibility** so SoloTeacher can read the active speaker name from Zoom.
2. **Screen & System Audio Recording** (System Audio Recording Only) so CoreAudio Process Tap can duck Zoom's audio.

### Diagnostic CLI flags

```bash
./dist/SoloTeacher.app/Contents/MacOS/SoloTeacher --dump
./dist/SoloTeacher.app/Contents/MacOS/SoloTeacher --inspect-zoom
./dist/SoloTeacher.app/Contents/MacOS/SoloTeacher --demo
```

## Repo layout

```text
Package.swift
scripts/
  build-app.sh                  # Builds, signs, and verifies dist/SoloTeacher.app
Sources/
  SoloTeacherCore/
    AppConfig.swift             # App name, bundle ID, version, Zoom bundle prefixes
    AppSettings.swift           # Persisted settings JSON
    DuckingEngine.swift         # Speaker -> target gain state machine
    GainRamper.swift            # Sample-accurate smooth fade ramper
    ZoomAXParser.swift          # Zoom 6.x/7.x AXTabGroup & Speaker View parser
  SoloTeacher/
    SoloTeacherApp.swift        # Entry point, menu bar status item, CLI modes
    Audio/
      CoreAudioHelpers.swift    # Output device & process list discovery
      ZoomAudioTap.swift        # CoreAudio Process Tap + Aggregate Device IOProc
    Detection/
      ZoomAXReader.swift        # Live AXUIElement traversal for us.zoom.xos
    State/
      AppModel.swift            # MainActor state coordinator
    System/
      GlobalHotKeyManager.swift # Carbon RegisterEventHotKey global shortcut
      PermissionsManager.swift  # Accessibility & System Settings helpers
    UI/
      Theme.swift               # Color and layout tokens
      MenuBarPopoverView.swift  # Menu bar popover UI
      MiniBarPanel.swift        # Always-on-top non-activating floating mini bar
Tests/
  SoloTeacherCoreTests/         # Swift Testing suite for core audio & AX logic
```

## Distribution

SoloTeacher is distributed as a direct macOS `.app` bundle built with `./scripts/build-app.sh release` (Mac App Store sandboxing does not allow Accessibility reading of other apps). If you build from source without a Developer ID certificate and Gatekeeper blocks the first launch, try opening the app once, then go to **System Settings > Privacy & Security > Open Anyway** and confirm (macOS 15+ removed the right-click Open override).

## Privacy and data

SoloTeacher makes no network requests, collects no analytics, and sends no audio or participant names anywhere. It stores only your local preferences (saved teacher names, volume levels, fade speed, mini bar toggle, and shortcut) in `~/Library/Application Support/SoloTeacher/settings.json`.

## License

MIT License. See [LICENSE](LICENSE).
