import AppKit
import ApplicationServices
import Foundation
import SoloTeacherCore

/// Reads Zoom Desktop (`us.zoom.xos`) windows via macOS Accessibility API
/// and hands flat `RawAXElement` snapshots to `ZoomAXParser`.
nonisolated enum ZoomAXReader {
    private static let maxDepth = 4
    private static let maxVisitedNodes = 200
    private static let maxRetainedElements = 120

    static func isAccessibilityTrusted(prompt: Bool = false) -> Bool {
        if prompt {
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            return AXIsProcessTrustedWithOptions(options)
        }
        return AXIsProcessTrusted()
    }

    static func readMeetingSnapshot() -> ZoomMeetingSnapshot {
        guard AXIsProcessTrusted() else {
            return .notInMeeting
        }

        let zoomApps = NSRunningApplication.runningApplications(withBundleIdentifier: AppConfig.zoomMainBundleID)
        guard let zoomApp = zoomApps.first else {
            return .notInMeeting
        }

        let appElement = AXUIElementCreateApplication(zoomApp.processIdentifier)
        guard let windows = copyAXArray(appElement, attribute: kAXWindowsAttribute as CFString) else {
            return .notInMeeting
        }

        guard let meetingWindow = findMeetingWindow(in: windows) else {
            return .notInMeeting
        }

        let windowFrame = readFrame(meetingWindow)
        var collected: [RawAXElement] = []
        collected.reserveCapacity(64)
        var visited = 0
        traverse(meetingWindow, depth: 0, visited: &visited, into: &collected)

        return ZoomAXParser.analyze(elements: collected, meetingWindowFrame: windowFrame)
    }

    /// Diagnostic helper used by `--inspect-zoom` to print the raw Zoom AX elements.
    static func dumpRawElements() -> (windowTitle: String, windowFrame: CGRect, elements: [RawAXElement])? {
        guard AXIsProcessTrusted() else { return nil }
        guard let zoomApp = NSRunningApplication.runningApplications(withBundleIdentifier: AppConfig.zoomMainBundleID).first else {
            return nil
        }
        let appElement = AXUIElementCreateApplication(zoomApp.processIdentifier)
        guard let windows = copyAXArray(appElement, attribute: kAXWindowsAttribute as CFString),
              let meetingWindow = findMeetingWindow(in: windows) ?? windows.first
        else {
            return nil
        }
        let title = readString(meetingWindow, attribute: kAXTitleAttribute as CFString)
        let frame = readFrame(meetingWindow)
        var collected: [RawAXElement] = []
        var visited = 0
        traverse(meetingWindow, depth: 0, visited: &visited, into: &collected)
        return (title, frame, collected)
    }

    private static func findMeetingWindow(in windows: [AXUIElement]) -> AXUIElement? {
        for window in windows {
            let identifier = readString(window, attribute: kAXIdentifierAttribute as CFString)
            let title = readString(window, attribute: kAXTitleAttribute as CFString)
            if identifier == "zm.meeting.window.main"
                || title.localizedCaseInsensitiveContains("Zoom Meeting")
                || title.localizedCaseInsensitiveContains("Zoom Webinar")
            {
                return window
            }
        }

        // Fallback: check for a compact Zoom mini-window that contains a "Talking:" label or participant tile.
        for window in windows {
            let title = readString(window, attribute: kAXTitleAttribute as CFString)
            if title.localizedCaseInsensitiveContains("Zoom") && !title.localizedCaseInsensitiveContains("Workplace") {
                return window
            }
        }

        return nil
    }

    private static func traverse(
        _ element: AXUIElement,
        depth: Int,
        visited: inout Int,
        into results: inout [RawAXElement]
    ) {
        guard depth <= maxDepth, visited < maxVisitedNodes, results.count < maxRetainedElements else { return }
        visited += 1

        // Read role first so we skip irrelevant leaf controls (buttons, images, checkboxes)
        // without issuing 4 wasted AX IPC attribute reads per node.
        let role = readString(element, attribute: kAXRoleAttribute as CFString)

        if role == "AXTabGroup" {
            let description = readString(element, attribute: kAXDescriptionAttribute as CFString)
            let title = description.isEmpty ? readString(element, attribute: kAXTitleAttribute as CFString) : ""
            let frame = readFrame(element)
            results.append(RawAXElement(
                role: role,
                identifier: "",
                title: title,
                description: description,
                value: "",
                frame: frame
            ))
            // Video tiles only contain profile/mute sub-buttons; no need to descend.
            return
        }

        if role == "AXStaticText" {
            let value = readString(element, attribute: kAXValueAttribute as CFString)
            let title = value.isEmpty ? readString(element, attribute: kAXTitleAttribute as CFString) : ""
            if !value.isEmpty || !title.isEmpty {
                results.append(RawAXElement(
                    role: role,
                    identifier: "",
                    title: title,
                    description: "",
                    value: value,
                    frame: .zero
                ))
            }
            return
        }

        // Only descend into container roles that can hold participant tiles or Talking banners.
        guard role == "AXWindow" || role == "AXGroup" || role == "AXScrollArea" || role == "AXSplitGroup" || role == "AXList" else {
            return
        }

        guard depth < maxDepth, visited < maxVisitedNodes, results.count < maxRetainedElements else { return }
        guard let children = copyAXArray(element, attribute: kAXChildrenAttribute as CFString) else { return }
        for child in children {
            guard visited < maxVisitedNodes, results.count < maxRetainedElements else { break }
            traverse(child, depth: depth + 1, visited: &visited, into: &results)
        }
    }

    private static func copyAXArray(_ element: AXUIElement, attribute: CFString) -> [AXUIElement]? {
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(element, attribute, &value)
        guard result == .success, let array = value as? [AXUIElement] else {
            return nil
        }
        return array
    }

    private static func readString(_ element: AXUIElement, attribute: CFString) -> String {
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(element, attribute, &value)
        guard result == .success, let str = value as? String else {
            return ""
        }
        return str
    }

    private static func readFrame(_ element: AXUIElement) -> CGRect {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posVal = posRef,
              let sizeVal = sizeRef,
              CFGetTypeID(posVal) == AXValueGetTypeID(),
              CFGetTypeID(sizeVal) == AXValueGetTypeID()
        else {
            return .zero
        }

        var point = CGPoint.zero
        var size = CGSize.zero
        AXValueGetValue(posVal as! AXValue, .cgPoint, &point)
        AXValueGetValue(sizeVal as! AXValue, .cgSize, &size)
        return CGRect(origin: point, size: size)
    }
}
