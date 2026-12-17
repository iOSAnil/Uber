// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RideTrackingKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "RideTrackingCore", targets: ["RideTrackingCore"]),
    ],
    targets: [
        // Domain, geometry, GraphQL networking (HTTP + graphql-transport-ws) and
        // view models. No SwiftUI / MapKit here, so it is fully unit-testable.
        .target(name: "RideTrackingCore"),
        .testTarget(name: "RideTrackingCoreTests", dependencies: ["RideTrackingCore"]),
    ],
    swiftLanguageModes: [.v5]
)
