# SoloTeacher

SoloTeacher is a macOS menu bar companion for Zoom Desktop that keeps your teacher's voice at full volume while muting or lowering other students for you only. It is built for online music and vocal classes where a teacher sings a line and other students repeat it while you practice muted.

- Repository: https://github.com/sreenivasanac/SoloTeacher
- Releases: https://github.com/sreenivasanac/SoloTeacher/releases

## Screenshots

| Student ducked (Light) | Teacher singing (Dark) |
| --- | --- |
| ![SoloTeacher popover in Light mode showing student Kavitha Subramanian ducked to 15%, Fade and Lookahead controls, and teacher Meenakshi Sundaram selected](docs/screenshots/popover.png) | ![SoloTeacher popover in Dark mode showing teacher Meenakshi Sundaram singing at 100% volume with Lookahead set to 200 ms](docs/screenshots/popover-teacher.png) |
| *Student repeating a line, ducked to 15% (Light mode)* | *Teacher singing at full volume (Dark mode)* |

![SoloTeacher floating always-on-top mini bar showing active speaker Kavitha Subramanian ducked to 15%, Solo toggle, and controls button](docs/screenshots/minibar.png)
*Always-on-top floating mini bar (does not steal focus from Zoom; click the sliders icon to open controls even on notched MacBooks)*

## Features

- Independent **Teacher** and **Other Students** volume sliders (0% mute to 100%) using a perceptual volume curve (`slider^2.5`) so low slider values sound genuinely quiet.
- Automatic active-speaker ducking via Zoom Desktop's Accessibility tree, with no host permission and no changes to what anyone else in the meeting hears.
- **Lookahead audio buffer** (`0 ms`, `150 ms`, `200 ms`, `300 ms`) that delays Zoom playback slightly in a lock-free ring buffer so Zoom's Speaker View focus switches to your teacher before their first syllable reaches your headphones.
- Native macOS CoreAudio Process Tap (`AudioHardwareCreateProcessTap`), so no virtual audio driver (BlackHole, Loopback) is needed and Zoom's Original Sound for Musicians stays intact.
- Overlap and silence protection: stays at Teacher volume when the teacher overlaps a student and during silence between lines so the next phrase is not clipped.
- Configurable fade (`0 ms` instant cut, `50 ms`, `90 ms`, or `150 ms`).
- Global keyboard shortcut (`⌘⇧E`) to toggle **Hear Everyone** on and off without requiring Input Monitoring permission.
- Saved teacher name(s) remembered across classes, with a scrollable list of all participants detected during the session and automatic Host badge highlighting.
- Optional floating always-on-top mini bar with a quick controls button, plus Spotlight/Applications reopen support so you can open SoloTeacher even when a MacBook notch hides its menu bar icon.

## How it works and current limits

Zoom Meetings mix participant audio server-side into a single stream for attendees, and Zoom's in-client Apps SDK restricts active-speaker events to hosts. SoloTeacher works around this locally on macOS:

1. It reads the active speaker from Zoom Desktop (`us.zoom.xos`) through macOS Accessibility.
2. It taps Zoom's audio process with CoreAudio Process Tap (`mutedWhenTapped`) and replays it to your current output device through a smooth gain ramper. If SoloTeacher quits, macOS removes the tap and normal Zoom audio returns immediately.

Known limits:

- **Overlap:** If a student sings at the exact same second as the teacher, Zoom delivers both in one mixed stream. SoloTeacher keeps Teacher volume up during overlap so you do not miss the teacher.
- **Speaker View recommended on Zoom 7.x:** In Zoom 7.x Gallery View, Zoom's accessibility labels do not always mark who is talking when multiple people are unmuted. Switch Zoom to **Speaker View** (without pinning a student) for automatic speaker detection.

- **Active macOS Space:** macOS Accessibility hides windows that are in Full Screen on a different Space. Keep Zoom on your active Space (or stay on Zoom's Full Screen Space, where the floating Mini Bar stays visible) so SoloTeacher can read active-speaker changes continuously.

## Status

- Verified: Swift 6 build, 18 unit tests (`DuckingEngine`, `GainRamper`, `DelayLine`, `ZoomAXParser`), signed `.app` bundle (`Developer ID Application`), and live multi-participant Zoom music class testing on macOS 26.7.4 (Apple Silicon) with Zoom 7.1.9 (4.7 ms average AX read latency, ~7.8% CPU, smooth lookahead ducking).
- Not yet tested: Intel Macs and notarized downloads on a second Mac.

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
    DelayLine.swift             # Lock-free lookahead playback ring buffer
    DuckingEngine.swift         # Speaker -> perceptual target gain state machine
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
