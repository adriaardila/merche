// swift-tools-version:5.9
// Builds Merche's shared logic with SwiftPM so it can also run on Linux.
// The macOS app is still built from Merche.xcodeproj, which is generated from project.yml.
import PackageDescription

// Files from Merche/ that hold the models, networking and app state.
// SwiftUI views stay out of this list.
let sharedSources = [
    "AccountProfile", "AppIdentifiers", "CommandCatalog", "CommandGraphics", "CommandOptions", "CommandSchedule",
    "ConsumptionDetails", "EnumValues", "GarageStore", "ImageCache", "JSONValue", "Language",
    "LevelColor", "MeasurementUnit", "MercedesID", "MercedesKeychain", "MercedesService", "MercedesSignIn", "Models",
    "Openings", "RequestLog", "Response418", "ServiceSnapshot", "SignalExplorer", "SignalPresentation",
    "TelemetryCards", "TelemetryDuration", "TelemetryHistory", "Telemetry", "TelemetryTime",
    "VehicleCards", "VehicleCommand", "VehicleControls", "VehicleDetails", "VehicleFamily", "VehicleImage",
    "ZoneTemperatures",
].map { "Merche/\($0).swift" }

let package = Package(
    name: "Merche",
    platforms: [.macOS(.v14)],
    products: [.library(name: "Merche", targets: ["Merche"])],
    targets: [
        // Linux system libraries that replace SQLite3, CryptoKit, the Keychain and ImageIO.
        .systemLibrary(name: "CSQLite", path: "Linux/CSQLite"),
        .systemLibrary(name: "COpenSSL", path: "Linux/COpenSSL"),
        .systemLibrary(name: "CSecret", path: "Linux/CSecret", pkgConfig: "libsecret-1",
                       providers: [.yum(["libsecret-devel"]), .apt(["libsecret-1-dev"])]),
        .systemLibrary(name: "CArchive", path: "Linux/CArchive", pkgConfig: "libarchive",
                       providers: [.yum(["libarchive-devel"]), .apt(["libarchive-dev"])]),
        .systemLibrary(name: "CGdkPixbuf", path: "Linux/CGdkPixbuf", pkgConfig: "gdk-pixbuf-2.0",
                       providers: [.yum(["gdk-pixbuf2-devel"]), .apt(["libgdk-pixbuf-2.0-dev"])]),
        .target(
            name: "Merche",
            dependencies: [
                .target(name: "CSQLite", condition: .when(platforms: [.linux])),
                .target(name: "COpenSSL", condition: .when(platforms: [.linux])),
                .target(name: "CSecret", condition: .when(platforms: [.linux])),
                .target(name: "CGdkPixbuf", condition: .when(platforms: [.linux])),
                .target(name: "CArchive", condition: .when(platforms: [.linux])),
            ],
            path: ".",
            sources: sharedSources + ["Linux/Shims"],
            resources: [
                .copy("Merche/Schema.json"), .copy("Merche/TelemetryNames.json"), .copy("Merche/TelemetryValues.json"),
                .copy("Merche/ca.lproj"), .copy("Merche/de.lproj"), .copy("Merche/en.lproj"),
                .copy("Merche/es.lproj"), .copy("Merche/fr.lproj"), .copy("Merche/pt.lproj"),
            ]
        ),
        // Tests that only use the shared code, so they also run on Linux.
        // Tests for SwiftUI views run in Xcode.
        .testTarget(
            name: "MercheTests",
            dependencies: ["Merche"],
            path: "Tests",
            sources: ["AccountTests.swift", "GarageTests.swift", "LinuxTests.swift", "HistoryTests.swift", "IdentityTests.swift", "ProfileTests.swift",
                      "SnapshotTests.swift", "StorageCompatibilityTests.swift"],
            resources: [.copy("Sample Garage.json"), .copy("telemetry.pb")]
        ),
    ]
)
