// swift-tools-version: 5.9
// Builds the shared MusicKit bridge for Flutter's Apple runners.
import PackageDescription

let package = Package(
    name: "lyricsflow_musickit",
    platforms: [.iOS("15.0"), .macOS("12.0")],
    products: [.library(name: "lyricsflow-musickit", targets: ["lyricsflow_musickit"])],
    targets: [.target(name: "lyricsflow_musickit")]
)
