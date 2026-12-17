import Foundation

/// Single source of truth for SoloTeacher branding and constants.
/// Keep in sync with `scripts/build-app.sh`.
public enum AppConfig {
    public static let appName = "SoloTeacher"
    public static let bundleIdentifier = "com.sreenivasanac.soloteacher"
    public static let version = "0.1.0"
    public static let buildNumber = "1"
    public static let repoURL = URL(string: "https://github.com/sreenivasanac/SoloTeacher")!
    public static let issuesURL = URL(string: "https://github.com/sreenivasanac/SoloTeacher/issues")!

    /// Bundle ID prefixes for Zoom Desktop and its audio helper processes (e.g. CptHost).
    public static let zoomBundleIDPrefixes = ["us.zoom."]
    public static let zoomMainBundleID = "us.zoom.xos"
}
