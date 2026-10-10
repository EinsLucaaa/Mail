// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "MailCore", platforms: [.macOS("26.0")], products: [.library(name: "MailCore", targets: ["MailCore"])], dependencies: [
    .package(url: "https://github.com/Cocoanetics/SwiftMail.git", exact: "1.12.0"),
    .package(url: "https://github.com/groue/GRDB.swift.git", exact: "7.11.1")
], targets: [
    .target(name: "MailCore", dependencies: [.product(name: "SwiftMail", package: "SwiftMail"), .product(name: "GRDB", package: "GRDB.swift")], path: ".", exclude: ["App", "Features", "Integrations", "Resources", "scripts", "VendorInspection", "DerivedData", "dist", "Mail.xcodeproj", "Tests", "README.md", "Docs"], sources: ["Core", "Mail", "AI"], resources: [.copy("DomainResources/public_suffix_list.dat")], swiftSettings: [.enableUpcomingFeature("ExistentialAny")]),
    .testTarget(name: "MailCoreTests", dependencies: ["MailCore"], path: "Tests")
], swiftLanguageModes: [.v6])
