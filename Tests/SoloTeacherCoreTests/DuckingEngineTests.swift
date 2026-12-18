import Testing
@testable import SoloTeacherCore

@Suite("DuckingEngine")
struct DuckingEngineTests {
    private let defaultSettings = AppSettings(
        teacherNames: ["Vidushi Lakshmi"],
        teacherVolume: 1.0,
        studentVolume: 0.15,
        fadeDurationMs: 90,
        hearEveryoneBypass: false
    )

    @Test("Teacher speaking keeps full teacher volume")
    func teacherSpeaking() {
        let decision = DuckingEngine.evaluate(
            activeSpeakerNames: ["Vidushi Lakshmi"],
            settings: defaultSettings
        )
        #expect(decision.mode == .teacherSpeaking(names: ["Vidushi Lakshmi"]))
        #expect(decision.targetGain == 1.0)
    }

    @Test("Student speaking ducks to perceptual student volume")
    func studentSpeaking() {
        let decision = DuckingEngine.evaluate(
            activeSpeakerNames: ["Arjun Rao"],
            settings: defaultSettings
        )
        #expect(decision.mode == .studentSpeaking(names: ["Arjun Rao"]))
        #expect(decision.targetGain == DuckingEngine.perceptualGain(for: 0.15))
        #expect(decision.targetGain < 0.02)
        #expect(decision.mode.isDucked)
    }

    @Test("Teacher + student overlap keeps teacher volume so teacher is never clipped")
    func overlapKeepsTeacherVolume() {
        let decision = DuckingEngine.evaluate(
            activeSpeakerNames: ["Arjun Rao", "Vidushi Lakshmi"],
            settings: defaultSettings
        )
        #expect(decision.mode == .teacherSpeaking(names: ["Vidushi Lakshmi"]))
        #expect(decision.targetGain == 1.0)
    }

    @Test("Silence restores teacher volume so next phrase is not clipped")
    func silenceRestoresTeacherVolume() {
        var settings = defaultSettings
        settings.teacherVolume = 0.85
        let decision = DuckingEngine.evaluate(activeSpeakerNames: [], settings: settings)
        #expect(decision.mode == .idle)
        #expect(decision.targetGain == DuckingEngine.perceptualGain(for: 0.85))
    }

    @Test("Hear Everyone bypass forces full volume even when student speaks")
    func bypassForcesFullVolume() {
        var settings = defaultSettings
        settings.hearEveryoneBypass = true
        let decision = DuckingEngine.evaluate(activeSpeakerNames: ["Arjun Rao"], settings: settings)
        #expect(decision.mode == .bypassed)
        #expect(decision.targetGain == 1.0)
    }

    @Test("No teacher selected never accidentally ducks audio")
    func noTeacherSelected() {
        var settings = defaultSettings
        settings.teacherNames = []
        let decision = DuckingEngine.evaluate(activeSpeakerNames: ["Arjun Rao"], settings: settings)
        #expect(decision.mode == .noTeacherSelected)
        #expect(decision.targetGain == 1.0)
    }

    @Test("Teacher name matching is case-insensitive and supports partial names")
    func partialCaseInsensitiveMatch() {
        var settings = defaultSettings
        settings.teacherNames = ["lakshmi"]
        let decision = DuckingEngine.evaluate(activeSpeakerNames: ["Vidushi Lakshmi (Host)"], settings: settings)
        #expect(decision.mode == .teacherSpeaking(names: ["Vidushi Lakshmi (Host)"]))
        #expect(decision.targetGain == 1.0)
    }
}
