// swift-tools-version:5.9
import PackageDescription

// Alternativa locale a XcodeGen: `scripts/build_app.sh` compila con SwiftPM e impacchetta Checkpoint.app.
// La build ufficiale (GitHub Actions) usa invece project.yml + xcodebuild.
let package = Package(
    name: "Checkpoint",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Checkpoint",
            path: "Sources/Checkpoint",
            exclude: ["Resources"]   // Info.plist ed entitlements non sono sorgenti SwiftPM
        )
    ]
)
