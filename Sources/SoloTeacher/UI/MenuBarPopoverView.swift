import SoloTeacherCore
import SwiftUI

struct MenuBarPopoverView: View {
    @Bindable var model: AppModel
    var onQuit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerSection

            if !model.accessibilityGranted || isAudioTapFailed {
                permissionsBanner
            }

            if model.isZoomInMeetingOnAnotherSpace {
                otherSpaceHintBanner
            } else if model.needsSpeakerViewHint {
                speakerViewHintBanner
            }

            volumeMixCard
            teacherPickerCard
            footerBar
        }
        .padding(14)
        .frame(width: Theme.popoverWidth)
    }

    // MARK: - Header & Live Status

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 9, height: 9)

                VStack(alignment: .leading, spacing: 1) {
                    Text(model.decision.displaySpeakerLabel)
                        .font(.system(size: 13.5, weight: .semibold))
                        .lineLimit(1)
                    Text(statusSubtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button {
                    model.toggleHearEveryone()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: model.settings.hearEveryoneBypass ? "ear.fill" : "person.wave.2.fill")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(model.settings.hearEveryoneBypass ? "Hear All" : "Solo")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(model.shortcutLabel)
                            .font(.system(size: 10, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: Theme.pillRadius)
                            .fill(model.settings.hearEveryoneBypass ? Theme.hearAllSoftFill : Theme.teacherSoftFill)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.pillRadius)
                            .strokeBorder(
                                (model.settings.hearEveryoneBypass ? Theme.hearAllAccent : Theme.teacherAccent).opacity(0.35),
                                lineWidth: 1
                            )
                    )
                }
                .buttonStyle(.plain)
                .help("Toggle Hear Everyone (\(model.shortcutLabel))")
            }

            // Live Zoom output gain + peak level meter
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.08))
                    Capsule()
                        .fill(statusColor.opacity(0.35))
                        .frame(width: max(4, geo.size.width * CGFloat(model.appliedGain)))
                    Capsule()
                        .fill(statusColor)
                        .frame(width: max(0, geo.size.width * CGFloat(min(1, model.livePeakLevel))))
                }
            }
            .frame(height: 5)
            .animation(.easeOut(duration: 0.08), value: model.appliedGain)
            .animation(.easeOut(duration: 0.06), value: model.livePeakLevel)
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: Theme.cardRadius)
                .fill(statusSoftFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cardRadius)
                .strokeBorder(statusColor.opacity(0.22), lineWidth: 1)
        )
    }

    // MARK: - Permissions & Hints

    private var isAudioTapFailed: Bool {
        if case .failed = model.audioTapStatus { return true }
        return false
    }

    private var permissionsBanner: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !model.accessibilityGranted {
                HStack(spacing: 8) {
                    Image(systemName: "hand.raised.fill")
                        .foregroundStyle(Theme.warningAccent)
                        .font(.system(size: 12))
                    Text("Accessibility needed to read Zoom’s active speaker.")
                        .font(.system(size: 11.5))
                    Spacer()
                    Button("Grant") {
                        model.requestAccessibility()
                        PermissionsManager.openAccessibilitySettings()
                    }
                    .controlSize(.small)
                }
            }

            if case .failed(let msg) = model.audioTapStatus {
                let isPermissionLike = msg.contains("ProcessTap") || msg.contains("OSStatus")
                HStack(spacing: 8) {
                    Image(systemName: "waveform.badge.exclamationmark")
                        .foregroundStyle(Theme.warningAccent)
                        .font(.system(size: 12))
                    Text(isPermissionLike ? "System Audio permission needed to duck Zoom." : msg)
                        .font(.system(size: 11.5))
                        .help(msg)
                    Spacer()
                    if isPermissionLike {
                        Button("Settings") {
                            PermissionsManager.openSystemAudioRecordingSettings()
                        }
                        .controlSize(.small)
                    }
                    Button("Retry") {
                        model.retryAudioTap()
                    }
                    .controlSize(.small)
                }
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: Theme.cardRadius)
                .fill(Theme.warningSoftFill)
        )
    }

    private var otherSpaceHintBanner: some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: "macwindow.on.rectangle")
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.warningAccent)
                .padding(.top, 1)
            Text("Zoom is in Full Screen or another Space. Keep Zoom on this Space to track who is singing.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Theme.pillRadius)
                .fill(Theme.warningSoftFill)
        )
    }

    private var speakerViewHintBanner: some View {
        HStack(spacing: 7) {
            Image(systemName: "rectangle.inset.filled.and.person.filled")
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.teacherAccent)
            Text("Switch Zoom to Speaker View for automatic speaker detection.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Theme.pillRadius)
                .fill(Theme.cardBackground)
        )
    }

    // MARK: - Volume Mix

    private var volumeMixCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Teacher volume
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Label("Teacher", systemImage: "music.mic")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.teacherAccent)
                    Spacer()
                    Text("\(Int(round(model.settings.teacherVolume * 100)))%")
                        .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Slider(
                    value: Binding(
                        get: { Double(model.settings.teacherVolume) },
                        set: { model.settings.teacherVolume = Float($0) }
                    ),
                    in: 0...1
                )
                .tint(Theme.teacherAccent)
                .accessibilityLabel("Teacher volume")
            }

            // Students volume
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Label("Other Students", systemImage: model.settings.studentVolume == 0 ? "speaker.slash.fill" : "person.2.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.studentDuckedAccent)
                    Spacer()
                    Button(model.settings.studentVolume == 0 ? "Muted" : "Mute") {
                        model.settings.studentVolume = model.settings.studentVolume == 0 ? 0.15 : 0.0
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    Text("\(Int(round(model.settings.studentVolume * 100)))%")
                        .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 34, alignment: .trailing)
                }
                Slider(
                    value: Binding(
                        get: { Double(model.settings.studentVolume) },
                        set: { model.settings.studentVolume = Float($0) }
                    ),
                    in: 0...1
                )
                .tint(Theme.studentDuckedAccent)
                .accessibilityLabel("Other Students volume")
            }

            Divider()

            // Fade speed
            HStack {
                Text("Fade")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Picker("Fade", selection: $model.settings.fadeDurationMs) {
                    Text("0 ms").tag(0.0)
                    Text("50 ms").tag(50.0)
                    Text("90 ms").tag(90.0)
                    Text("150 ms").tag(150.0)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 224)
                .controlSize(.small)
            }

            // Lookahead playback delay (compensates for Zoom's 100-200 ms Speaker View switch lag)
            HStack {
                Text("Lookahead")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
                    .help("Delays Zoom audio slightly so Zoom switches focus to your teacher before their first note reaches your ears.")
                Spacer()
                Picker("Lookahead", selection: $model.settings.lookaheadMs) {
                    Text("0 ms").tag(0.0)
                    Text("150 ms").tag(150.0)
                    Text("200 ms").tag(200.0)
                    Text("300 ms").tag(300.0)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 224)
                .controlSize(.small)
            }
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: Theme.cardRadius)
                .fill(Theme.cardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cardRadius)
                .strokeBorder(Theme.cardBorder, lineWidth: 1)
        )
    }

    // MARK: - Teacher Picker

    private var teacherPickerCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Teacher(s)")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                if !model.knownParticipants.isEmpty {
                    Text("\(model.knownParticipants.count) in Zoom")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            // Saved teacher chips
            if !model.settings.teacherNames.isEmpty {
                FlowChipsView(names: model.settings.teacherNames) { name in
                    model.toggleTeacher(name)
                }
            }

            // Detected Zoom participants (excluding self)
            let remoteParticipants = model.knownParticipants.filter { !$0.isMe }
            if !remoteParticipants.isEmpty {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(remoteParticipants) { participant in
                            let selected = model.isSavedTeacher(participant.displayName)
                            Button {
                                model.toggleTeacher(participant.displayName)
                            } label: {
                                HStack(spacing: 7) {
                                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 12))
                                        .foregroundStyle(selected ? Theme.teacherAccent : .secondary)
                                    Text(participant.displayName)
                                        .font(.system(size: 12))
                                        .lineLimit(1)
                                    if participant.isHost || participant.isCoHost {
                                        Text(participant.isHost ? "Host" : "Co-Host")
                                            .font(.system(size: 9.5, weight: .semibold))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1.5)
                                            .background(Capsule().fill(Theme.teacherSoftFill))
                                            .foregroundStyle(Theme.teacherAccent)
                                    }
                                    Spacer()
                                    if let isMuted = participant.isMuted {
                                        Image(systemName: isMuted ? "mic.slash" : "mic.fill")
                                            .font(.system(size: 10))
                                            .foregroundStyle(isMuted ? .tertiary : .secondary)
                                    }
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(
                                    RoundedRectangle(cornerRadius: 6)
                                        .fill(selected ? Theme.teacherSoftFill : Color.clear)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxHeight: 165)
            }

            // Add teacher by name (works even before class starts)
            HStack(spacing: 6) {
                TextField("Add teacher name…", text: $model.customTeacherDraft)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
                    .onSubmit {
                        model.addCustomTeacher()
                    }
                Button("Add") {
                    model.addCustomTeacher()
                }
                .controlSize(.small)
                .disabled(model.customTeacherDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: Theme.cardRadius)
                .fill(Theme.cardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cardRadius)
                .strokeBorder(Theme.cardBorder, lineWidth: 1)
        )
    }

    // MARK: - Footer

    private var footerBar: some View {
        HStack(spacing: 10) {
            Toggle("Mini Bar", isOn: $model.settings.showMiniBar)
                .toggleStyle(.checkbox)
                .font(.system(size: 11.5))

            Spacer()

            Text(audioTapLabel)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Button("Quit") {
                onQuit()
            }
            .buttonStyle(.plain)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 2)
    }

    // MARK: - Computed Helpers

    private var statusColor: Color {
        switch model.decision.mode {
        case .bypassed: return Theme.hearAllAccent
        case .teacherSpeaking: return Theme.teacherAccent
        case .studentSpeaking: return Theme.studentDuckedAccent
        case .idle, .noTeacherSelected: return Theme.teacherAccent.opacity(0.65)
        }
    }

    private var statusSoftFill: Color {
        switch model.decision.mode {
        case .bypassed: return Theme.hearAllSoftFill
        case .teacherSpeaking: return Theme.teacherSoftFill
        case .studentSpeaking: return Theme.studentSoftFill
        case .idle, .noTeacherSelected: return Theme.cardBackground
        }
    }

    private var statusSubtitle: String {
        let pct = Int(round(displayedVolumePercent))
        switch model.decision.mode {
        case .bypassed:
            return "Hear Everyone · \(pct)%"
        case .noTeacherSelected:
            return "Add your teacher below · \(pct)%"
        case .idle:
            if model.isZoomInMeetingOnAnotherSpace {
                return "Other Space · \(pct)%"
            }
            return model.meetingSnapshot.isInMeeting
                ? "Ready for teacher · \(pct)%"
                : "Waiting for Zoom meeting"
        case .teacherSpeaking:
            return "Teacher · \(pct)%"
        case .studentSpeaking:
            return pct == 0 ? "Student · Muted" : "Student · Ducked to \(pct)%"
        }
    }

    private var displayedVolumePercent: Double {
        switch model.decision.mode {
        case .bypassed, .noTeacherSelected: return 100
        case .teacherSpeaking, .idle: return Double(model.settings.teacherVolume) * 100
        case .studentSpeaking: return Double(model.settings.studentVolume) * 100
        }
    }

    private var audioTapLabel: String {
        switch model.audioTapStatus {
        case .idle: return "Audio idle"
        case .waitingForZoomAudio: return "Waiting for Zoom"
        case .active(let device, _): return device
        case .failed: return "Audio blocked"
        }
    }
}

private struct FlowChipsView: View {
    let names: [String]
    let onRemove: (String) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(names, id: \.self) { name in
                HStack(spacing: 4) {
                    Text(name)
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(1)
                    Button {
                        onRemove(name)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 8.5, weight: .bold))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(Capsule().fill(Theme.teacherSoftFill))
                .foregroundStyle(Theme.teacherAccent)
            }
            Spacer(minLength: 0)
        }
    }
}
