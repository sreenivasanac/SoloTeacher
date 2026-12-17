import AppKit
import ApplicationServices
import Foundation

enum PermissionsManager {
    static func isAccessibilityGranted() -> Bool {
        AXIsProcessTrusted()
    }

    static func requestAccessibilityPrompt() {
        _ = ZoomAXReader.isAccessibilityTrusted(prompt: true)
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    static func openSystemAudioRecordingSettings() {
        // macOS 14.2+ places System Audio Recording Only under Screen & System Audio Recording.
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }
}
