// swift-tools-version: 6.0

import PackageDescription

// bmux Conversation mode: a native, read-mostly view of a remote Claude
// session, fed by the bmux-mobile server's HTTP API (conversation turns,
// pending prompt, send). The app mounts `RemoteConversationView` over a
// terminal pane; this package owns the client, parsing and rendering.
let package = Package(
    name: "CmuxRemoteConversation",
    defaultLocalization: "en",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .library(name: "CmuxRemoteConversation", targets: ["CmuxRemoteConversation"]),
    ],
    targets: [
        .target(
            name: "CmuxRemoteConversation",
            resources: [
                .process("Resources/Localizable.xcstrings"),
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6),
                .enableUpcomingFeature("ExistentialAny"),
            ]
        ),
        .testTarget(
            name: "CmuxRemoteConversationTests",
            dependencies: ["CmuxRemoteConversation"],
            // Fixtures/next_steps.json is a copy of bmux-mobile's spec/next_steps.json (refresh it from there).
            resources: [.copy("Fixtures")],
            swiftSettings: [
                .swiftLanguageMode(.v6),
                .enableUpcomingFeature("ExistentialAny"),
            ]
        ),
    ]
)
