// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "SmartLookup",
    platforms: [.macOS(.v26)],
    targets: [
        // Owns lookup behaviour. No UI, app or provider dependencies.
        .target(name: "LookupCore"),
        // Asks the chosen AI provider for an Explanation and keeps its key. No UI or app dependencies.
        .target(name: "AIClient", dependencies: ["LookupCore"]),
        // Keeps Lookup History and Vocabulary Entries in a local SQLite database. No UI or app dependencies.
        .target(name: "Store", dependencies: ["LookupCore"]),
        // Reads the selection and its passage from the frontmost app through Accessibility, or by copying.
        .target(name: "SelectionCapture", dependencies: ["LookupCore"]),
        // App shell: menu bar, hotkey, popup and Settings.
        .executableTarget(name: "SmartLookup", dependencies: ["LookupCore", "SelectionCapture", "AIClient", "Store"]),
        // Developer tool: explains the same sentences with several models, to choose the default.
        .executableTarget(name: "CompareModels", dependencies: ["LookupCore", "AIClient"]),
        .testTarget(name: "LookupCoreTests", dependencies: ["LookupCore", "AIClient", "Store", "SelectionCapture"]),
    ]
)
