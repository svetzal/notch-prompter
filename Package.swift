// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "NotchPrompterKit",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .library(name: "NotchPrompterKit", targets: ["NotchPrompterKit"])
    ],
    targets: [
        .target(name: "NotchPrompterKit"),
        .testTarget(name: "NotchPrompterKitTests", dependencies: ["NotchPrompterKit"]),
        // The app's own gateways that read and write movies, built a second
        // time here so that tests can drive them without a camera or a host
        // app. The app does not link this target.
        .target(name: "TakeWriting", dependencies: ["NotchPrompterKit"], path: "Apps/Shared/Gateways/Movies"),
        .testTarget(name: "TakeWritingTests", dependencies: ["TakeWriting", "NotchPrompterKit"])
    ]
)
