import AppKit
import Foundation
import Observation
import SoloTeacherCore

@Observable
final class AppModel {
    var settings: AppSettings {
        didSet {
            guard settings != oldValue else { return }
            if !isDemoMode {
                try? settings.save()
            }
            applyDuckingDecision()
            if settings.showMiniBar != oldValue.showMiniBar {
                onMiniBarVisibilityChange?(settings.showMiniBar)
            }
        }
    }

    var accessibilityGranted: Bool = false
    var audioTapStatus: ZoomAudioTap.Status = .idle
    var meetingSnapshot: ZoomMeetingSnapshot = .notInMeeting
    /// Accumulates all participants seen during the current Zoom class session
    /// (since Zoom's thumbnail strip pages through large classes).
    var knownParticipants: [ZoomParticipant] = []
    var isZoomInMeetingOnAnotherSpace: Bool = false
    var decision: DuckingDecision = DuckingDecision(
        mode: .noTeacherSelected,
        targetGain: 1.0,
        displaySpeakerLabel: "Select a teacher"
    )
    var appliedGain: Float = 1.0
    var livePeakLevel: Float = 0.0
    var customTeacherDraft: String = ""

    let isDemoMode: Bool
    var onMiniBarVisibilityChange: ((Bool) -> Void)?

    private let audioTap = ZoomAudioTap()
    private let hotKeyManager = GlobalHotKeyManager()
    private let axQueue = DispatchQueue(label: "com.sreenivasanac.soloteacher.ax-reader", qos: .userInitiated)
    private var pollTimer: Timer?
    private var meterTimer: Timer?
    private var isStarted = false
    private var isPollInFlight = false
    private var pollGeneration: UInt64 = 0

    init(demoMode: Bool = false, demoTeacherSpeaking: Bool = false) {
        self.isDemoMode = demoMode
        if demoMode {
            self.settings = AppSettings(
                teacherNames: ["Meenakshi Sundaram"],
                teacherVolume: 1.0,
                studentVolume: 0.15,
                fadeDurationMs: 50,
                lookaheadMs: 200,
                hearEveryoneBypass: false,
                showMiniBar: true
            )
            self.accessibilityGranted = true
            self.audioTapStatus = .active(outputDeviceName: "MacBook Pro Speakers", tappedProcessCount: 2)
            self.meetingSnapshot = ZoomMeetingSnapshot(
                isInMeeting: true,
                layout: .speakerView,
                participants: [
                    ZoomParticipant(displayName: "Meenakshi Sundaram", isHost: true, isMuted: false),
                    ZoomParticipant(displayName: "Kavitha Subramanian", isMuted: false),
                    ZoomParticipant(displayName: "Nandini Krishnan", isMuted: true),
                    ZoomParticipant(displayName: "Ananya Venkatesh", isMuted: true),
                    ZoomParticipant(displayName: "Prashanth Raman", isMuted: true)
                ],
                activeSpeakerNames: [demoTeacherSpeaking ? "Meenakshi Sundaram" : "Kavitha Subramanian"],
                detectionSource: "speaker-view-stage"
            )
            self.appliedGain = demoTeacherSpeaking ? 1.0 : 0.15
            self.livePeakLevel = demoTeacherSpeaking ? 0.72 : 0.28
            self.knownParticipants = self.meetingSnapshot.participants
            applyDuckingDecision()
            self.appliedGain = demoTeacherSpeaking ? 1.0 : 0.15
        } else {
            self.settings = AppSettings.load()
            self.accessibilityGranted = PermissionsManager.isAccessibilityGranted()
            applyDuckingDecision()
        }
    }

    func start() {
        guard !isStarted else { return }
        isStarted = true

        guard !isDemoMode else { return }

        audioTap.onStatusChange = { [weak self] newStatus in
            self?.audioTapStatus = newStatus
        }
        audioTap.startMonitoring()

        hotKeyManager.register(
            keyCode: settings.hotKeyCode,
            modifiers: settings.hotKeyModifiers
        ) { [weak self] in
            self?.toggleHearEveryone()
        }

        // Poll Zoom's AX tree at ~15 Hz (65 ms): catches speaker switches well inside the 200 ms
        // lookahead window while keeping CPU usage low.
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.065, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.pollZoom()
            }
        }

        // Smooth UI meter update at ~12 Hz, only mutating @Observable properties on meaningful change.
        meterTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let snap = self.audioTap.gainBridge.snapshotForUI()
                if abs(self.appliedGain - snap.appliedGain) > 0.005 {
                    self.appliedGain = snap.appliedGain
                }
                if abs(self.livePeakLevel - snap.peakLevel) > 0.015 {
                    self.livePeakLevel = snap.peakLevel
                }
            }
        }

        pollZoom()
    }

    func stop() {
        pollGeneration &+= 1
        isPollInFlight = false
        pollTimer?.invalidate()
        pollTimer = nil
        meterTimer?.invalidate()
        meterTimer = nil
        hotKeyManager.unregister()
        audioTap.stopMonitoring()
        isStarted = false
    }

    func toggleHearEveryone() {
        settings.hearEveryoneBypass.toggle()
    }

    func toggleTeacher(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let normalized = ZoomParticipant.normalize(trimmed)
        if let idx = settings.teacherNames.firstIndex(where: { ZoomParticipant.normalize($0) == normalized }) {
            settings.teacherNames.remove(at: idx)
        } else {
            settings.teacherNames.append(trimmed)
        }
    }

    func addCustomTeacher() {
        let trimmed = customTeacherDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let normalized = ZoomParticipant.normalize(trimmed)
        if !settings.teacherNames.contains(where: { ZoomParticipant.normalize($0) == normalized }) {
            settings.teacherNames.append(trimmed)
        }
        customTeacherDraft = ""
    }

    func isSavedTeacher(_ name: String) -> Bool {
        let normalized = ZoomParticipant.normalize(name)
        return settings.teacherNames.contains { ZoomParticipant.normalize($0) == normalized }
    }

    func requestAccessibility() {
        PermissionsManager.requestAccessibilityPrompt()
        accessibilityGranted = PermissionsManager.isAccessibilityGranted()
    }

    func retryAudioTap() {
        audioTap.refreshTapIfNeeded(forceRebuild: true)
    }

    var shortcutLabel: String {
        GlobalHotKeyManager.shortcutDisplayString(
            keyCode: settings.hotKeyCode,
            modifiers: settings.hotKeyModifiers
        )
    }

    var needsSpeakerViewHint: Bool {
        meetingSnapshot.isInMeeting
            && meetingSnapshot.layout == .galleryView
            && meetingSnapshot.activeSpeakerNames.isEmpty
            && meetingSnapshot.participants.count >= 2
    }

    private func pollZoom() {
        accessibilityGranted = PermissionsManager.isAccessibilityGranted()
        guard accessibilityGranted else {
            meetingSnapshot = .notInMeeting
            applyDuckingDecision()
            return
        }

        // Only allow one AX read in flight at a time, off the main actor, so an unresponsive
        // Zoom window can never stall SoloTeacher's controls, meter, or global hotkey.
        guard !isPollInFlight else { return }
        isPollInFlight = true
        let generation = pollGeneration

        axQueue.async { [weak self] in
            let snapshot = ZoomAXReader.readMeetingSnapshot()
            let cptRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: "us.zoom.CptHost").isEmpty
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isPollInFlight = false
                guard self.isStarted, self.pollGeneration == generation else { return }
                if self.meetingSnapshot != snapshot {
                    self.meetingSnapshot = snapshot
                }
                let onOtherSpace = !snapshot.isInMeeting && cptRunning
                if self.isZoomInMeetingOnAnotherSpace != onOtherSpace {
                    self.isZoomInMeetingOnAnotherSpace = onOtherSpace
                }
                if snapshot.isInMeeting {
                    self.mergeKnownParticipants(snapshot.participants)
                } else if !cptRunning && !self.knownParticipants.isEmpty {
                    self.knownParticipants = []
                }
                self.applyDuckingDecision()
            }
        }
    }

    private func mergeKnownParticipants(_ live: [ZoomParticipant]) {
        var byKey = Dictionary(uniqueKeysWithValues: knownParticipants.map { ($0.normalizedName, $0) })
        var order = knownParticipants.map(\.normalizedName)
        for p in live {
            if byKey[p.normalizedName] == nil {
                order.append(p.normalizedName)
            }
            byKey[p.normalizedName] = p
        }
        let updated = order.compactMap { byKey[$0] }
        if updated != knownParticipants {
            knownParticipants = updated
        }
    }

    private func applyDuckingDecision() {
        let nextDecision = DuckingEngine.evaluate(
            activeSpeakerNames: meetingSnapshot.activeSpeakerNames,
            settings: settings
        )
        if decision != nextDecision {
            decision = nextDecision
        }
        if !isDemoMode {
            audioTap.setTargetGain(
                nextDecision.targetGain,
                fadeDurationMs: settings.fadeDurationMs,
                lookaheadMs: settings.lookaheadMs
            )
        } else {
            appliedGain = nextDecision.targetGain
        }
    }
}
