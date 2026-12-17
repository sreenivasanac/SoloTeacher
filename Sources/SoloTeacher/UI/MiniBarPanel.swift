import AppKit
import SoloTeacherCore
import SwiftUI

/// Non-activating always-on-top floating mini bar so clicking it never steals focus from Zoom.
final class MiniBarPanelController {
    private var panel: NSPanel?

    func show(model: AppModel) {
        if let existing = panel {
            existing.orderFrontRegardless()
            return
        }

        let contentView = MiniBarContentView(model: model)
        let hostingView = NSHostingView(rootView: contentView)
        hostingView.frame = NSRect(x: 0, y: 0, width: 276, height: 44)

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 276, height: 44),
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.contentView = hostingView

        // Position near top-center of main screen by default.
        if let screen = NSScreen.main {
            let visible = screen.visibleFrame
            let x = visible.midX - 138
            let y = visible.maxY - 62
            panel.setFrameOrigin(NSPoint(x: x, y: y))
        }

        panel.orderFrontRegardless()
        self.panel = panel
    }

    func hide() {
        panel?.orderOut(nil)
    }

    func updateVisibility(visible: Bool, model: AppModel) {
        if visible {
            show(model: model)
        } else {
            hide()
        }
    }
}

struct MiniBarContentView: View {
    @Bindable var model: AppModel

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(indicatorColor)
                .frame(width: 8, height: 8)

            VStack(alignment: .leading, spacing: 1) {
                Text(model.decision.displaySpeakerLabel)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Text(volumeLabel)
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 4)

            // Compact level bar
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.1))
                    Capsule()
                        .fill(indicatorColor)
                        .frame(width: max(2, geo.size.width * CGFloat(model.appliedGain)))
                }
            }
            .frame(width: 34, height: 4)

            Button {
                model.toggleHearEveryone()
            } label: {
                Text(model.settings.hearEveryoneBypass ? "Hear All" : "Solo")
                    .font(.system(size: 10.5, weight: .semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        Capsule().fill(
                            model.settings.hearEveryoneBypass ? Theme.hearAllSoftFill : Theme.teacherSoftFill
                        )
                    )
                    .foregroundStyle(
                        model.settings.hearEveryoneBypass ? Theme.hearAllAccent : Theme.teacherAccent
                    )
            }
            .buttonStyle(.plain)
            .help("Toggle Hear Everyone (\(model.shortcutLabel))")
        }
        .padding(.horizontal, 12)
        .frame(width: 276, height: 44)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(indicatorColor.opacity(0.28), lineWidth: 1)
        )
    }

    private var indicatorColor: Color {
        switch model.decision.mode {
        case .bypassed: return Theme.hearAllAccent
        case .teacherSpeaking: return Theme.teacherAccent
        case .studentSpeaking: return Theme.studentDuckedAccent
        case .idle, .noTeacherSelected: return Theme.teacherAccent.opacity(0.6)
        }
    }

    private var volumeLabel: String {
        let pct = Int(round(model.appliedGain * 100))
        switch model.decision.mode {
        case .bypassed: return "Hear Everyone · \(pct)%"
        case .teacherSpeaking: return "Teacher · \(pct)%"
        case .studentSpeaking: return pct == 0 ? "Student · Muted" : "Ducked · \(pct)%"
        case .idle: return "Ready · \(pct)%"
        case .noTeacherSelected: return "Pick teacher · \(pct)%"
        }
    }
}
