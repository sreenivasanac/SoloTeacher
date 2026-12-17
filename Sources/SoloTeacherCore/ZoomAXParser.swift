import CoreGraphics
import Foundation

/// A participant discovered from Zoom Desktop's Accessibility tree.
public struct ZoomParticipant: Equatable, Hashable, Sendable, Identifiable {
    public var id: String { normalizedName }
    public let displayName: String
    public let normalizedName: String
    public let isHost: Bool
    public let isCoHost: Bool
    public let isMe: Bool
    public let isMuted: Bool?
    public let isExplicitlyTalking: Bool
    public let frame: CGRect

    public init(
        displayName: String,
        isHost: Bool = false,
        isCoHost: Bool = false,
        isMe: Bool = false,
        isMuted: Bool? = nil,
        isExplicitlyTalking: Bool = false,
        frame: CGRect = .zero
    ) {
        self.displayName = displayName
        self.normalizedName = Self.normalize(displayName)
        self.isHost = isHost
        self.isCoHost = isCoHost
        self.isMe = isMe
        self.isMuted = isMuted
        self.isExplicitlyTalking = isExplicitlyTalking
        self.frame = frame
    }

    public static func normalize(_ name: String) -> String {
        name
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }
}

public enum ZoomLayoutMode: String, Equatable, Sendable {
    case noMeeting
    case speakerView
    case galleryView
    case miniWindow
    case unknown
}

/// Snapshot of a single poll of Zoom's Accessibility tree.
public struct ZoomMeetingSnapshot: Equatable, Sendable {
    public let isInMeeting: Bool
    public let layout: ZoomLayoutMode
    public let participants: [ZoomParticipant]
    public let activeSpeakerNames: [String]
    public let detectionSource: String

    public init(
        isInMeeting: Bool,
        layout: ZoomLayoutMode,
        participants: [ZoomParticipant],
        activeSpeakerNames: [String],
        detectionSource: String
    ) {
        self.isInMeeting = isInMeeting
        self.layout = layout
        self.participants = participants
        self.activeSpeakerNames = activeSpeakerNames
        self.detectionSource = detectionSource
    }

    public static let notInMeeting = ZoomMeetingSnapshot(
        isInMeeting: false,
        layout: .noMeeting,
        participants: [],
        activeSpeakerNames: [],
        detectionSource: "none"
    )
}

/// Raw Accessibility node extracted from Zoom's meeting window (keeps AX parsing pure & unit-testable).
public struct RawAXElement: Equatable, Sendable {
    public let role: String
    public let identifier: String
    public let title: String
    public let description: String
    public let value: String
    public let frame: CGRect

    public init(
        role: String,
        identifier: String = "",
        title: String = "",
        description: String = "",
        value: String = "",
        frame: CGRect = .zero
    ) {
        self.role = role
        self.identifier = identifier
        self.title = title
        self.description = description
        self.value = value
        self.frame = frame
    }
}

/// Parses Zoom Desktop's AX elements (Zoom 6.x & 7.x) into participants and active speakers.
public enum ZoomAXParser {
    /// Parses a single `AXTabGroup` video tile label from Zoom, e.g.:
    /// - `"Lakshmi Devi (Host), Computer audio unmuted, Video on"`
    /// - `"Arjun, Computer audio muted, Video off"`
    /// - `"Priya, talking, Computer audio unmuted"`
    /// - `"Sreenivasan (Me), Computer audio muted"`
    public static func parseTileLabel(_ rawLabel: String, frame: CGRect = .zero) -> ZoomParticipant? {
        let trimmed = rawLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let parts = splitTopLevelCommas(trimmed)

        guard let firstPart = parts.first, !firstPart.isEmpty else { return nil }

        // Ignore non-participant AXTabGroups (e.g., toolbar or settings tabs).
        let lowerWhole = trimmed.lowercased()
        let hasZoomTileSignal = parts.count >= 2 && (
            lowerWhole.contains("audio")
                || lowerWhole.contains("video")
                || lowerWhole.contains("muted")
                || lowerWhole.contains("talking")
                || lowerWhole.contains("speaking")
                || lowerWhole.contains("hand raised")
                || lowerWhole.contains("host")
                || lowerWhole.contains("(me)")
                || lowerWhole.contains(", me)")
        )
        // If there's only 1 comma-segment, only accept if it has a non-empty frame like a video tile.
        if !hasZoomTileSignal && (frame.width < 40 || frame.height < 40) {
            return nil
        }

        var cleanName = firstPart
        var isHost = false
        var isCoHost = false
        var isMe = false

        let badgeFlags = parseRoleBadgeFlags(in: firstPart)
        isHost = badgeFlags.isHost
        isCoHost = badgeFlags.isCoHost
        isMe = badgeFlags.isMe

        // Strip trailing parenthetical role badges like "(Host)", "(Co-host)", "(Host, me)", "(Me)".
        cleanName = stripRoleBadges(from: cleanName)
        guard !cleanName.isEmpty else { return nil }

        // Also check subsequent comma-separated metadata tokens.
        var isMuted: Bool? = nil
        var isTalking = false
        for token in parts.dropFirst() {
            let lower = token.lowercased()
            if lower.contains("unmuted") {
                isMuted = false
            } else if lower.contains("muted") {
                isMuted = true
            }
            if lower == "talking" || lower == "speaking" || lower.contains("is talking") || lower.contains("is speaking") {
                isTalking = true
            }
            if lower == "host" { isHost = true }
            if lower == "co-host" || lower == "cohost" { isCoHost = true }
        }

        return ZoomParticipant(
            displayName: cleanName,
            isHost: isHost,
            isCoHost: isCoHost,
            isMe: isMe,
            isMuted: isMuted,
            isExplicitlyTalking: isTalking,
            frame: frame
        )
    }

    /// Parses `"Talking: <Name>"` or `"Speaking: <Name>"` static text elements from Zoom.
    public static func parseTalkingBanner(_ text: String) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        let prefixes = ["talking:", "speaking:", "active speaker:"]
        for prefix in prefixes {
            if lower.hasPrefix(prefix) {
                let remainder = trimmed.dropFirst(prefix.count)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !remainder.isEmpty else { return [] }
                return splitTopLevelCommas(remainder)
                    .map { stripRoleBadges(from: $0) }
                    .filter { !$0.isEmpty }
            }
        }
        return []
    }

    /// Resolves participants, layout mode, and active speaker(s) from a flat list of Zoom AX elements.
    public static func analyze(
        elements: [RawAXElement],
        meetingWindowFrame: CGRect
    ) -> ZoomMeetingSnapshot {
        var participantsByKey: [String: ZoomParticipant] = [:]
        var orderedKeys: [String] = []
        var bannerSpeakers: [String] = []

        for el in elements {
            // Check for explicit "Talking: <Name>" banners in static text / descriptions.
            if el.role == "AXStaticText" || el.role == "AXGroup" || el.role == "AXButton" {
                for candidate in [el.value, el.title, el.description] where !candidate.isEmpty {
                    let parsed = parseTalkingBanner(candidate)
                    if !parsed.isEmpty {
                        bannerSpeakers.append(contentsOf: parsed)
                    }
                }
            }

            // Check participant video tiles (`AXTabGroup` in Zoom 6.x / 7.x).
            if el.role == "AXTabGroup" {
                let label = !el.title.isEmpty ? el.title : (!el.description.isEmpty ? el.description : el.value)
                if let participant = parseTileLabel(label, frame: el.frame) {
                    if let existing = participantsByKey[participant.normalizedName] {
                        // Prefer the larger frame (e.g., Speaker View main stage tile over thumbnail).
                        let existingArea = existing.frame.width * existing.frame.height
                        let newArea = participant.frame.width * participant.frame.height
                        let merged = ZoomParticipant(
                            displayName: existing.displayName,
                            isHost: existing.isHost || participant.isHost,
                            isCoHost: existing.isCoHost || participant.isCoHost,
                            isMe: existing.isMe || participant.isMe,
                            isMuted: participant.isMuted ?? existing.isMuted,
                            isExplicitlyTalking: existing.isExplicitlyTalking || participant.isExplicitlyTalking,
                            frame: newArea > existingArea ? participant.frame : existing.frame
                        )
                        participantsByKey[participant.normalizedName] = merged
                    } else {
                        participantsByKey[participant.normalizedName] = participant
                        orderedKeys.append(participant.normalizedName)
                    }
                }
            }
        }

        let participants = orderedKeys.compactMap { participantsByKey[$0] }
        let layout = inferLayout(participants: participants, windowFrame: meetingWindowFrame, hasBanner: !bannerSpeakers.isEmpty)

        // Tier 1: Explicit "Talking: <Name>" banner or explicit AX "talking" flag on tiles.
        let explicitTileSpeakers = participants.filter(\.isExplicitlyTalking).map(\.displayName)
        let tier1 = deduplicateNames(bannerSpeakers + explicitTileSpeakers)
        if !tier1.isEmpty {
            return ZoomMeetingSnapshot(
                isInMeeting: true,
                layout: layout,
                participants: participants,
                activeSpeakerNames: tier1,
                detectionSource: bannerSpeakers.isEmpty ? "ax-tile-talking" : "ax-talking-banner"
            )
        }

        // Tier 2: Speaker View main stage tile (Zoom 7.x switches the largest tile to the active speaker).
        if layout == .speakerView, let stageParticipant = findSpeakerViewStage(participants: participants, windowFrame: meetingWindowFrame) {
            // If the stage shows someone who is muted, treat as idle/not currently singing.
            if stageParticipant.isMuted == true {
                return ZoomMeetingSnapshot(
                    isInMeeting: true,
                    layout: .speakerView,
                    participants: participants,
                    activeSpeakerNames: [],
                    detectionSource: "speaker-view-stage-muted"
                )
            }
            return ZoomMeetingSnapshot(
                isInMeeting: true,
                layout: .speakerView,
                participants: participants,
                activeSpeakerNames: [stageParticipant.displayName],
                detectionSource: "speaker-view-stage"
            )
        }

        // Tier 3: Unmuted-only fallback (works in Gallery View when only 1 remote participant is unmuted).
        let unmutedRemotes = participants.filter { !$0.isMe && $0.isMuted == false }
        if unmutedRemotes.count == 1 {
            return ZoomMeetingSnapshot(
                isInMeeting: true,
                layout: layout,
                participants: participants,
                activeSpeakerNames: [unmutedRemotes[0].displayName],
                detectionSource: "single-unmuted-remote"
            )
        }

        return ZoomMeetingSnapshot(
            isInMeeting: true,
            layout: layout,
            participants: participants,
            activeSpeakerNames: [],
            detectionSource: "idle"
        )
    }

    private static func inferLayout(
        participants: [ZoomParticipant],
        windowFrame: CGRect,
        hasBanner: Bool
    ) -> ZoomLayoutMode {
        if windowFrame.width > 0 && windowFrame.width < 360 && windowFrame.height < 260 {
            return .miniWindow
        }
        if participants.count >= 2, findSpeakerViewStage(participants: participants, windowFrame: windowFrame) != nil {
            return .speakerView
        }
        if participants.count >= 2 {
            return .galleryView
        }
        if hasBanner {
            return .miniWindow
        }
        return participants.isEmpty ? .unknown : .speakerView
    }

    private static func findSpeakerViewStage(
        participants: [ZoomParticipant],
        windowFrame: CGRect
    ) -> ZoomParticipant? {
        let sized = participants
            .filter { $0.frame.width > 40 && $0.frame.height > 40 }
            .sorted { ($0.frame.width * $0.frame.height) > ($1.frame.width * $1.frame.height) }

        guard let largest = sized.first else { return nil }
        let largestArea = largest.frame.width * largest.frame.height

        if sized.count >= 2 {
            let secondArea = sized[1].frame.width * sized[1].frame.height
            if secondArea > 0 && (largestArea / secondArea) >= 2.0 {
                return largest
            }
        } else if windowFrame.width > 0 && largest.frame.width >= windowFrame.width * 0.6 {
            return largest
        }

        return nil
    }

    private static func splitTopLevelCommas(_ input: String) -> [String] {
        var segments: [String] = []
        var current = ""
        var parenDepth = 0

        for ch in input {
            if ch == "(" {
                parenDepth += 1
                current.append(ch)
            } else if ch == ")" {
                parenDepth = max(0, parenDepth - 1)
                current.append(ch)
            } else if ch == "," && parenDepth == 0 {
                let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { segments.append(trimmed) }
                current = ""
            } else {
                current.append(ch)
            }
        }
        let trailing = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trailing.isEmpty { segments.append(trailing) }
        return segments
    }

    private static func parseRoleBadgeFlags(in text: String) -> (isHost: Bool, isCoHost: Bool, isMe: Bool) {
        guard let open = text.lastIndex(of: "("),
              let close = text.lastIndex(of: ")"),
              open < close
        else {
            return (false, false, false)
        }
        let inside = text[text.index(after: open)..<close].lowercased()
        let tokens = inside
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }

        let isCoHost = tokens.contains("co-host") || tokens.contains("cohost")
        let isHost = !isCoHost && tokens.contains("host")
        let isMe = tokens.contains("me")
        return (isHost, isCoHost, isMe)
    }

    private static func stripRoleBadges(from raw: String) -> String {
        var result = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let patterns = [
            "\\s*\\([^)]*\\b(host|co-host|cohost|me)\\b[^)]*\\)\\s*$"
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                let range = NSRange(result.startIndex..<result.endIndex, in: result)
                result = regex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: "")
            }
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func deduplicateNames(_ names: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for name in names {
            let key = ZoomParticipant.normalize(name)
            guard !key.isEmpty, seen.insert(key).inserted else { continue }
            result.append(name)
        }
        return result
    }
}
