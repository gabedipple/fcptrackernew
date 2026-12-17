// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "FCPTimeTracker",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "CProc", path: "Sources/CProc"),
        .executableTarget(
            name: "FCPTimeTracker",
            dependencies: ["CProc"],
            path: "Sources/FCPTimeTracker",
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
    ]
)
