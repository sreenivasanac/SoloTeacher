import SwiftUI

/// Centralized visual design tokens for SoloTeacher.
enum Theme {
    // Semantic accents
    static let teacherAccent = Color(red: 0.85, green: 0.47, blue: 0.04)      // Warm saffron-amber
    static let teacherSoftFill = Color(red: 0.96, green: 0.62, blue: 0.04).opacity(0.14)

    static let studentDuckedAccent = Color(red: 0.39, green: 0.45, blue: 0.55) // Calm slate
    static let studentSoftFill = Color(red: 0.39, green: 0.45, blue: 0.55).opacity(0.14)

    static let hearAllAccent = Color(red: 0.05, green: 0.58, blue: 0.53)       // Open-room teal
    static let hearAllSoftFill = Color(red: 0.05, green: 0.58, blue: 0.53).opacity(0.14)

    static let warningAccent = Color(red: 0.86, green: 0.35, blue: 0.22)
    static let warningSoftFill = Color(red: 0.86, green: 0.35, blue: 0.22).opacity(0.12)

    // Surfaces & borders
    static let cardBackground = Color.primary.opacity(0.045)
    static let cardBorder = Color.primary.opacity(0.08)

    // Radii & spacing
    static let cardRadius: CGFloat = 10
    static let pillRadius: CGFloat = 8
    static let popoverWidth: CGFloat = 336
}
