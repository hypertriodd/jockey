// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "Jockey", platforms: [.macOS(.v13)],
    dependencies: [.package(url: "https://github.com/migueldeicaza/SwiftTerm.git", exact: "1.2.5")],
    targets: [.executableTarget(name: "Jockey", dependencies: ["SwiftTerm"]),
              .testTarget(name: "JockeyTests", dependencies: ["Jockey"])])
