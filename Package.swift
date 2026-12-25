// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "CalendarNotifier",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(name: "CalendarNotifier", path: "Sources/CalendarNotifier")
    ]
)
