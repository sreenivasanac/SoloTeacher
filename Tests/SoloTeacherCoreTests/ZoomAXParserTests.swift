import CoreGraphics
import Testing
@testable import SoloTeacherCore

@Suite("ZoomAXParser")
struct ZoomAXParserTests {
    @Test("Parses Zoom 7.x AXTabGroup labels with host, me, and mute state")
    func parseTileLabels() {
        let teacher = ZoomAXParser.parseTileLabel("Vidushi Lakshmi (Host), Computer audio unmuted, Video on")
        #expect(teacher?.displayName == "Vidushi Lakshmi")
        #expect(teacher?.isHost == true)
        #expect(teacher?.isMuted == false)
        #expect(teacher?.isMe == false)

        let student = ZoomAXParser.parseTileLabel("Arjun Rao, Computer audio muted, Video off")
        #expect(student?.displayName == "Arjun Rao")
        #expect(student?.isHost == false)
        #expect(student?.isMuted == true)

        let me = ZoomAXParser.parseTileLabel("Sreenivasan (Me), Computer audio muted, Video on")
        #expect(me?.displayName == "Sreenivasan")
        #expect(me?.isMe == true)
        #expect(me?.isMuted == true)

        let hostMe = ZoomAXParser.parseTileLabel("Lakshmi Devi (Host, me), Computer audio unmuted, Video on")
        #expect(hostMe?.displayName == "Lakshmi Devi")
        #expect(hostMe?.isHost == true)
        #expect(hostMe?.isMe == true)
        #expect(hostMe?.isMuted == false)
    }

    @Test("Preserves compound role badges in Talking banners")
    func talkingBannerCompoundBadge() {
        let speakers = ZoomAXParser.parseTalkingBanner("Talking: Lakshmi Devi (Host, me), Arjun Rao")
        #expect(speakers == ["Lakshmi Devi", "Arjun Rao"])
    }

    @Test("Detects active speaker from Speaker View main stage tile in Zoom 7.x")
    func speakerViewStageDetection() {
        let elements = [
            RawAXElement(
                role: "AXTabGroup",
                title: "Arjun Rao, Computer audio unmuted, Video on",
                frame: CGRect(x: 0, y: 120, width: 960, height: 540) // Main stage
            ),
            RawAXElement(
                role: "AXTabGroup",
                title: "Vidushi Lakshmi (Host), Computer audio unmuted, Video on",
                frame: CGRect(x: 20, y: 10, width: 160, height: 90) // Thumbnail
            ),
            RawAXElement(
                role: "AXTabGroup",
                title: "Sreenivasan (Me), Computer audio muted, Video on",
                frame: CGRect(x: 190, y: 10, width: 160, height: 90) // Thumbnail
            )
        ]

        let snapshot = ZoomAXParser.analyze(
            elements: elements,
            meetingWindowFrame: CGRect(x: 0, y: 0, width: 1000, height: 700)
        )

        #expect(snapshot.isInMeeting == true)
        #expect(snapshot.layout == .speakerView)
        #expect(snapshot.activeSpeakerNames == ["Arjun Rao"])
        #expect(snapshot.detectionSource == "speaker-view-stage")
    }

    @Test("Prefers explicit Talking banner over stage heuristic")
    func explicitTalkingBanner() {
        let elements = [
            RawAXElement(role: "AXStaticText", value: "Talking: Vidushi Lakshmi (Host)"),
            RawAXElement(
                role: "AXTabGroup",
                title: "Arjun Rao, Computer audio unmuted, Video on",
                frame: CGRect(x: 0, y: 120, width: 960, height: 540)
            )
        ]

        let snapshot = ZoomAXParser.analyze(
            elements: elements,
            meetingWindowFrame: CGRect(x: 0, y: 0, width: 1000, height: 700)
        )

        #expect(snapshot.activeSpeakerNames == ["Vidushi Lakshmi"])
        #expect(snapshot.detectionSource == "ax-talking-banner")
    }

    @Test("Gallery View with multiple unmuted participants returns idle so Gallery View hint can show")
    func galleryViewMultipleUnmuted() {
        let elements = [
            RawAXElement(
                role: "AXTabGroup",
                title: "Vidushi Lakshmi (Host), Computer audio unmuted, Video on",
                frame: CGRect(x: 0, y: 0, width: 320, height: 240)
            ),
            RawAXElement(
                role: "AXTabGroup",
                title: "Arjun Rao, Computer audio unmuted, Video on",
                frame: CGRect(x: 330, y: 0, width: 320, height: 240)
            ),
            RawAXElement(
                role: "AXTabGroup",
                title: "Sreenivasan (Me), Computer audio muted, Video on",
                frame: CGRect(x: 0, y: 250, width: 320, height: 240)
            )
        ]

        let snapshot = ZoomAXParser.analyze(
            elements: elements,
            meetingWindowFrame: CGRect(x: 0, y: 0, width: 1000, height: 700)
        )

        #expect(snapshot.layout == .galleryView)
        #expect(snapshot.activeSpeakerNames.isEmpty)
    }

    @Test("Gallery View with only one unmuted remote identifies them")
    func galleryViewSingleUnmuted() {
        let elements = [
            RawAXElement(
                role: "AXTabGroup",
                title: "Vidushi Lakshmi (Host), Computer audio unmuted, Video on",
                frame: CGRect(x: 0, y: 0, width: 320, height: 240)
            ),
            RawAXElement(
                role: "AXTabGroup",
                title: "Arjun Rao, Computer audio muted, Video on",
                frame: CGRect(x: 330, y: 0, width: 320, height: 240)
            )
        ]

        let snapshot = ZoomAXParser.analyze(
            elements: elements,
            meetingWindowFrame: CGRect(x: 0, y: 0, width: 1000, height: 700)
        )

        #expect(snapshot.layout == .galleryView)
        #expect(snapshot.activeSpeakerNames == ["Vidushi Lakshmi"])
        #expect(snapshot.detectionSource == "single-unmuted-remote")
    }
}
