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

    init(demoMode: Bool = false) {
        self.isDemoMode = demoMode
        if demoMode {
            self.settings = AppSettings(
                teacherNames: ["Vidushi Lakshmi"],
                teacherVolume: 1.0,
                studentVolume: 0.12,
                fadeDurationMs: 90,
                hearEveryoneBypass: false,
                showMiniBar: true
            )
            self.accessibilityGranted = true
            self.audioTapStatus = .active(outputDeviceName: "MacBook Pro Speakers", tappedProcessCount: 1)
            self.meetingSnapshot = ZoomMeetingSnapshot(
                isInMeeting: true,
                layout: .speakerView,
                participants: [
                    ZoomParticipant(displayName: "Vidushi Lakshmi", isHost: true, isMuted: false),
                    ZoomParticipant(displayName: "Arjun Rao", isMuted: false),
                    ZoomParticipant(displayName: "Meera Nair", isMuted: true),
                    ZoomParticipant(displayName: "Rohan Iyer", isMuted: true)
                ],
                activeSpeakerNames: ["Arjun Rao"],
                detectionSource: "speaker-view-stage"
            )
            self.appliedGain = 0.12
            self.livePeakLevel = 0.34
            applyDuckingDecision()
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

        // Poll Zoom's AX tree at ~8 Hz (125 ms) — responsive for music turn-taking with negligible CPU.
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.125, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.pollZoom()
            }
        }

        // Smooth UI meter update at ~20 Hz.
        meterTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let snap = self.audioTap.gainBridge.snapshotForUI()
                self.appliedGain = snap.appliedGain
                self.livePeakLevel = snap.peakLevel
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
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isPollInFlight = false
                guard self.isStarted, self.pollGeneration == generation else { return }
                self.meetingSnapshot = snapshot
                self.applyDuckingDecision()
            }
        }
    }

    private func applyDuckingDecision() {
        decision = DuckingEngine.evaluate(
            activeSpeakerNames: meetingSnapshot.activeSpeakerNames,
            settings: settings
        )
        if !isDemoMode {
            audioTap.setTargetGain(decision.targetGain, fadeDurationMs: settings.fadeDurationMs)
        } else {
            appliedGain = decision.targetGain
        }
    }
}
