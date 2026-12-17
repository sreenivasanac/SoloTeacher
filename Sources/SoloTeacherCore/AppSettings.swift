import Foundation

/// Persisted user preferences for SoloTeacher.
public struct AppSettings: Codable, Equatable, Sendable {
    /// Teacher display names remembered across classes (matched case-insensitively).
    public var teacherNames: [String]
    /// Target volume (0.0 ... 1.0) when the teacher is singing/speaking or during silence.
    public var teacherVolume: Float
    /// Target volume (0.0 ... 1.0) when another student is speaking/singing (0.0 = mute).
    public var studentVolume: Float
    /// Smooth fade duration in milliseconds (recommended 50 ... 150 ms).
    public var fadeDurationMs: Double
    /// When true, bypasses ducking so everyone is heard at full volume.
    public var hearEveryoneBypass: Bool
    /// Whether the floating always-on-top mini bar is shown.
    public var showMiniBar: Bool
    /// Carbon virtual key code for the global "Hear Everyone" toggle shortcut (default: `E` = 14).
    public var hotKeyCode: UInt32
    /// Carbon modifier flags for the global shortcut (default: Cmd + Shift = cmdKey | shiftKey).
    public var hotKeyModifiers: UInt32

    public static let defaultHotKeyCode: UInt32 = 14 // 'E'
    public static let defaultHotKeyModifiers: UInt32 = 0x0100 | 0x0200 // cmdKey | shiftKey

    public init(
        teacherNames: [String] = [],
        teacherVolume: Float = 1.0,
        studentVolume: Float = 0.0,
        fadeDurationMs: Double = 90.0,
        hearEveryoneBypass: Bool = false,
        showMiniBar: Bool = true,
        hotKeyCode: UInt32 = AppSettings.defaultHotKeyCode,
        hotKeyModifiers: UInt32 = AppSettings.defaultHotKeyModifiers
    ) {
        self.teacherNames = teacherNames
        self.teacherVolume = max(0, min(1, teacherVolume))
        self.studentVolume = max(0, min(1, studentVolume))
        self.fadeDurationMs = max(20, min(300, fadeDurationMs))
        self.hearEveryoneBypass = hearEveryoneBypass
        self.showMiniBar = showMiniBar
        self.hotKeyCode = hotKeyCode
        self.hotKeyModifiers = hotKeyModifiers
    }

    public static var settingsDirectoryURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return appSupport.appendingPathComponent(AppConfig.appName, isDirectory: true)
    }

    public static var settingsFileURL: URL {
        settingsDirectoryURL.appendingPathComponent("settings.json")
    }

    public static func load(from url: URL = settingsFileURL) -> AppSettings {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(AppSettings.self, from: data)
        else {
            return AppSettings()
        }
        return decoded
    }

    public func save(to url: URL = settingsFileURL) throws {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(self)
        try data.write(to: url, options: .atomic)
    }
}
