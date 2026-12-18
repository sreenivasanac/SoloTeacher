import Foundation

public enum DuckingMode: Equatable, Sendable {
    case bypassed
    case noTeacherSelected
    case idle
    case teacherSpeaking(names: [String])
    case studentSpeaking(names: [String])

    public var isDucked: Bool {
        if case .studentSpeaking = self { return true }
        return false
    }
}

public struct DuckingDecision: Equatable, Sendable {
    public let mode: DuckingMode
    public let targetGain: Float
    public let displaySpeakerLabel: String

    public init(mode: DuckingMode, targetGain: Float, displaySpeakerLabel: String) {
        self.mode = mode
        self.targetGain = targetGain
        self.displaySpeakerLabel = displaySpeakerLabel
    }
}

/// Pure, deterministic state machine that maps Zoom's active speakers + user settings
/// into a target gain for Zoom's audio.
///
/// Rules:
/// 1. "Hear Everyone" bypass → full volume (1.0).
/// 2. No teacher configured yet → full volume (1.0) so class audio is never accidentally silenced.
/// 3. Teacher speaking (even if a student overlaps) → `teacherVolume`.
/// 4. Silence / nobody speaking → `teacherVolume` so the teacher's next phrase is never clipped.
/// 5. Only student(s) speaking → `studentVolume` (0.0 = muted).
public enum DuckingEngine {
    public static func evaluate(
        activeSpeakerNames: [String],
        settings: AppSettings
    ) -> DuckingDecision {
        if settings.hearEveryoneBypass {
            let label = activeSpeakerNames.isEmpty ? "Hear Everyone" : activeSpeakerNames.joined(separator: ", ")
            return DuckingDecision(mode: .bypassed, targetGain: 1.0, displaySpeakerLabel: label)
        }

        let normalizedTeachers = settings.teacherNames
            .map(ZoomParticipant.normalize)
            .filter { !$0.isEmpty }

        if normalizedTeachers.isEmpty {
            let label = activeSpeakerNames.isEmpty ? "Select a teacher" : activeSpeakerNames.joined(separator: ", ")
            return DuckingDecision(mode: .noTeacherSelected, targetGain: 1.0, displaySpeakerLabel: label)
        }

        let cleanSpeakers = activeSpeakerNames
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        guard !cleanSpeakers.isEmpty else {
            return DuckingDecision(
                mode: .idle,
                targetGain: perceptualGain(for: settings.teacherVolume),
                displaySpeakerLabel: "Listening for class"
            )
        }

        let teacherSpeakers = cleanSpeakers.filter { speaker in
            isTeacher(speakerName: speaker, normalizedTeachers: normalizedTeachers)
        }

        if !teacherSpeakers.isEmpty {
            return DuckingDecision(
                mode: .teacherSpeaking(names: teacherSpeakers),
                targetGain: perceptualGain(for: settings.teacherVolume),
                displaySpeakerLabel: teacherSpeakers.joined(separator: ", ")
            )
        }

        return DuckingDecision(
            mode: .studentSpeaking(names: cleanSpeakers),
            targetGain: perceptualGain(for: settings.studentVolume),
            displaySpeakerLabel: cleanSpeakers.joined(separator: ", ")
        )
    }

    /// Maps a 0...1 UI volume slider to a perceptual linear amplitude multiplier.
    /// Human hearing is logarithmic: 0.20 linear is only -14 dB (still sounds ~65% loud),
    /// whereas `pow(0.20, 2.5) ≈ 0.018` (-35 dB) sounds genuinely quiet in the background.
    public static func perceptualGain(for sliderValue: Float) -> Float {
        let clamped = max(0, min(1, sliderValue))
        if clamped <= 0 { return 0 }
        if clamped >= 1 { return 1 }
        return pow(clamped, 2.5)
    }

    public static func isTeacher(speakerName: String, normalizedTeachers: [String]) -> Bool {
        let speaker = ZoomParticipant.normalize(speakerName)
        guard !speaker.isEmpty else { return false }
        return normalizedTeachers.contains { teacher in
            speaker == teacher || speaker.contains(teacher) || teacher.contains(speaker)
        }
    }
}
