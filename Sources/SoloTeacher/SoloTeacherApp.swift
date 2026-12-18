import AppKit
import Foundation
import SoloTeacherCore
import SwiftUI

@main
struct SoloTeacherMain {
    static func main() {
        let args = CommandLine.arguments

        // CLI diagnostic & automation modes (per macos-app checklist).
        if args.contains("--dump") {
            runDump()
            return
        }
        if args.contains("--inspect-zoom") {
            runInspectZoom()
            return
        }
        if let shotIndex = args.firstIndex(of: "--shot"), args.indices.contains(shotIndex + 1) {
            let outputPath = args[shotIndex + 1]
            let isMiniBar = args.contains("--minibar")
            let teacherActive = args.contains("--teacher-active")
            let darkAppearance = args.contains("--dark")
            runRenderShot(to: outputPath, miniBar: isMiniBar, teacherActive: teacherActive, dark: darkAppearance)
            return
        }

        let demoMode = args.contains("--demo")
        let openControlsOnLaunch = args.contains("--open")
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory) // Menu bar app with no Dock icon
        let delegate = AppDelegate(demoMode: demoMode, openControlsOnLaunch: openControlsOnLaunch)
        app.delegate = delegate
        app.run()
    }

    private static func runDump() {
        let settings = AppSettings.load()
        let axGranted = PermissionsManager.isAccessibilityGranted()
        let zoomProcesses = CoreAudioHelpers.zoomProcessObjectIDs(bundlePrefixes: AppConfig.zoomBundleIDPrefixes)
        let snapshot = axGranted ? ZoomAXReader.readMeetingSnapshot() : .notInMeeting
        let decision = DuckingEngine.evaluate(activeSpeakerNames: snapshot.activeSpeakerNames, settings: settings)

        let payload: [String: Any] = [
            "app": AppConfig.appName,
            "version": AppConfig.version,
            "accessibilityGranted": axGranted,
            "zoomAudioProcessCount": zoomProcesses.count,
            "inMeeting": snapshot.isInMeeting,
            "layout": snapshot.layout.rawValue,
            "detectionSource": snapshot.detectionSource,
            "participants": snapshot.participants.map(\.displayName),
            "activeSpeakers": snapshot.activeSpeakerNames,
            "targetGain": decision.targetGain,
            "teacherNames": settings.teacherNames
        ]
        if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
           let json = String(data: data, encoding: .utf8) {
            print(json)
        }
    }

    private static func runInspectZoom() {
        guard PermissionsManager.isAccessibilityGranted() else {
            fputs("Accessibility permission is not granted for this binary.\n", stderr)
            exit(1)
        }
        guard let dump = ZoomAXReader.dumpRawElements() else {
            print("No Zoom window found (is zoom.us running?).")
            return
        }
        print("Window: \"\(dump.windowTitle)\" frame=\(dump.windowFrame)")
        for (idx, el) in dump.elements.enumerated() {
            print("[\(idx)] \(el.role) id=\"\(el.identifier)\" title=\"\(el.title)\" desc=\"\(el.description)\" val=\"\(el.value)\" frame=\(el.frame)")
        }
    }

    private static func runRenderShot(to path: String, miniBar: Bool, teacherActive: Bool, dark: Bool) {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let model = AppModel(demoMode: true, demoTeacherSpeaking: teacherActive)
        let rootView: AnyView = miniBar
            ? AnyView(MiniBarContentView(model: model).padding(16))
            : AnyView(MenuBarPopoverView(model: model, onQuit: {}).background(Color(nsColor: .windowBackgroundColor)))

        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.appearance = appearance
        let fittingSize = hostingView.fittingSize
        let size = NSSize(width: max(1, fittingSize.width), height: max(1, fittingSize.height))
        hostingView.frame = NSRect(origin: .zero, size: size)

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isOpaque = false
        window.backgroundColor = .clear
        window.appearance = appearance
        window.contentView = hostingView
        window.layoutIfNeeded()
        hostingView.layoutSubtreeIfNeeded()

        // Capture at 2x Retina scale using AppKit's real view renderer so native controls render cleanly.
        let pixelW = Int(ceil(size.width * 2))
        let pixelH = Int(ceil(size.height * 2))
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelW,
            pixelsHigh: pixelH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            fputs("Failed to allocate bitmap.\n", stderr)
            exit(1)
        }
        rep.size = size
        hostingView.cacheDisplay(in: hostingView.bounds, to: rep)

        guard let png = rep.representation(using: .png, properties: [:]) else {
            fputs("Failed to encode PNG.\n", stderr)
            exit(1)
        }
        do {
            try png.write(to: URL(fileURLWithPath: path))
            print("Saved screenshot to \(path)")
        } catch {
            fputs("Failed to write PNG: \(error)\n", stderr)
            exit(1)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model: AppModel
    private let openControlsOnLaunch: Bool
    private var statusItem: NSStatusItem?
    private let popover = NSPopover()
    private let miniBar = MiniBarPanelController()
    private var controlsWindow: NSWindow?

    init(demoMode: Bool, openControlsOnLaunch: Bool = false) {
        self.model = AppModel(demoMode: demoMode)
        self.openControlsOnLaunch = openControlsOnLaunch
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "music.mic", accessibilityDescription: AppConfig.appName)
            button.action = #selector(togglePopover)
            button.target = self
        }
        self.statusItem = item

        popover.behavior = .transient
        popover.contentViewController = NSHostingController(
            rootView: MenuBarPopoverView(model: model) {
                NSApplication.shared.terminate(nil)
            }
        )

        let openControls: () -> Void = { [weak self] in
            self?.toggleControlsWindow()
        }

        model.onMiniBarVisibilityChange = { [weak self] visible in
            guard let self else { return }
            self.miniBar.updateVisibility(visible: visible, model: self.model, onOpenControls: openControls)
        }

        model.start()
        miniBar.updateVisibility(visible: model.settings.showMiniBar, model: model, onOpenControls: openControls)

        // Open the controls window automatically when explicitly requested (`--open`) or on first run
        // before any teacher is configured, so the app is reachable even if the MacBook notch hides the menu bar icon.
        if openControlsOnLaunch || model.settings.teacherNames.isEmpty {
            showControlsWindow()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showControlsWindow()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.stop()
    }

    @objc private func togglePopover() {
        guard let button = statusItem?.button else {
            toggleControlsWindow()
            return
        }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    private func toggleControlsWindow() {
        if let window = controlsWindow, window.isVisible, window.isOnActiveSpace {
            window.orderOut(nil)
        } else {
            showControlsWindow()
        }
    }

    private func showControlsWindow() {
        if let existing = controlsWindow {
            existing.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            existing.makeKeyAndOrderFront(nil)
            NSApplication.shared.activate(ignoringOtherApps: true)
            return
        }

        let hostingController = NSHostingController(
            rootView: MenuBarPopoverView(model: model) {
                NSApplication.shared.terminate(nil)
            }
        )
        let window = NSWindow(contentViewController: hostingController)
        window.title = AppConfig.appName
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.level = .floating
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.isReleasedWhenClosed = false
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
        self.controlsWindow = window
    }
}
