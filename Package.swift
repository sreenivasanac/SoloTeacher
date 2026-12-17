// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "SoloTeacher",
    platforms: [
        .macOS("14.2")
    ],
    products: [
        .library(name: "SoloTeacherCore", targets: ["SoloTeacherCore"]),
        .executable(name: "SoloTeacher", targets: ["SoloTeacher"])
    ],
    targets: [
        .target(
            name: "SoloTeacherCore",
            path: "Sources/SoloTeacherCore"
        ),
        .executableTarget(
            name: "SoloTeacher",
            dependencies: ["SoloTeacherCore"],
            path: "Sources/SoloTeacher",
            swiftSettings: [
                .defaultIsolation(MainActor.self)
            ],
            linkerSettings: [
                .linkedFramework("CoreAudio"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("Carbon"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("AppKit")
            ]
        ),
        .testTarget(
            name: "SoloTeacherCoreTests",
            dependencies: ["SoloTeacherCore"],
            path: "Tests/SoloTeacherCoreTests"
        )
    ]
)
