// swift-tools-version: 6.1
//
// The package version is the git tag, not a field in this manifest. Keep the
// tag and the direct dependency pins aligned with Version.json and the
// ecosystem tag snapshot in Release/EcosystemVersions.json. See
// Docs/Versioning.md.
import PackageDescription
let package = Package(
    name: "ModEdit",
    platforms: [
        .macOS(.v13), .iOS(.v16)
    ],
    products: [
        .library(
            name: "ModEditCore",
            targets: ["ModEditCore"]),
        .library(name: "ModEditAppKit", targets: ["ModEditAppKit"]),
        .executable(
            name: "ModEdit",
            targets: ["ModEditApp"]),
        .executable(name: "modedit-experiment", targets: ["ModEditExperimentCLI"]),
        .library(
            name: "RenderedText",
            targets: ["RenderedText"]),
    ],
    dependencies: [
        .package(url: "https://github.com/hakkabon/Parser.git", .upToNextMinor(from: "0.12.5")),
        .package(url: "https://github.com/hakkabon/Pascal-LanguageKit.git", .upToNextMinor(from: "0.10.22")),
        .package(url: "https://github.com/hakkabon/Org-LanguageKit.git", .upToNextMinor(from: "0.1.1")),
        .package(url: "https://github.com/hakkabon/AsciiDoc-LanguageKit.git", .upToNextMinor(from: "0.1.1")),
        .package(url: "https://github.com/hakkabon/LaTeX-LanguageKit.git", .upToNextMinor(from: "0.4.8")),
        .package(url: "https://github.com/hakkabon/BibTeX-LanguageKit.git", .upToNextMinor(from: "0.1.1")),
        .package(url: "https://github.com/hakkabon/PL0-LanguageKit.git", .upToNextMinor(from: "0.19.12")),
        .package(url: "https://github.com/hakkabon/Incremental-Parsing.git", .upToNextMinor(from: "0.33.0")),
        .package(url: "https://github.com/hakkabon/Language-Tooling.git", .upToNextMinor(from: "0.10.10")),
        .package(url: "https://github.com/hakkabon/ModEdit-Bundled-Languages.git", .upToNextMinor(from: "0.1.0")),
        .package(url: "https://github.com/hakkabon/JSON-LanguageKit.git", .upToNextMinor(from: "0.2.2")),
        .package(url: "https://github.com/hakkabon/Grammar-LanguageKit.git", .upToNextMinor(from: "0.3.1")),
        .package(url: "https://github.com/hakkabon/Grammar.git", .upToNextMinor(from: "0.9.3")),
        .package(url: "https://github.com/hakkabon/Railroad.git", .upToNextMinor(from: "0.1.0")),
        .package(url: "https://github.com/hakkabon/DOT-LanguageKit.git", .upToNextMinor(from: "0.3.0")),
        .package(url: "https://github.com/hakkabon/CSS-LanguageKit.git", .upToNextMinor(from: "0.2.3")),
        .package(url: "https://github.com/hakkabon/Swift-Layout.git", .upToNextMinor(from: "0.0.8")),
        .package(url: "https://github.com/hakkabon/Markdown-LanguageKit.git", .upToNextMinor(from: "0.2.4")),
    ],
    targets: [
        .target(
            name: "RenderedText",
            dependencies: [
                .product(name: "MarkdownLanguage", package: "Markdown-LanguageKit"),
                .product(name: "RenderedTextCore", package: "Markdown-LanguageKit"),
            ]),
        .target(
            name: "ModEditCore",
            dependencies: [
                "RenderedText",
                .product(name: "LaTeXLanguage", package: "LaTeX-LanguageKit"),
                .product(name: "IncrementalParsing", package: "Incremental-Parsing"),
                .product(name: "LanguageTooling", package: "Language-Tooling"),
                .product(name: "MarkdownLanguageTooling", package: "Markdown-LanguageKit"),
                .product(name: "MarkdownRendering", package: "Markdown-LanguageKit"),
            ]),
        .target(
            name: "ModEditAppKit",
            dependencies: [
                .product(name: "Parser", package: "Parser"),
                .product(name: "PascalLanguage", package: "Pascal-LanguageKit"),
                "ModEditCore",
                "RenderedText",
                .product(name: "OrgLanguage", package: "Org-LanguageKit"),
                .product(name: "AsciiDocLanguage", package: "AsciiDoc-LanguageKit"),
                .product(name: "BibTeXLanguage", package: "BibTeX-LanguageKit"),
                .product(name: "LaTeXLanguage", package: "LaTeX-LanguageKit"),
                .product(name: "LaTeXRendering", package: "LaTeX-LanguageKit"),
                .product(name: "PL0Language", package: "PL0-LanguageKit"),
                .product(name: "PL0Execution", package: "PL0-LanguageKit"),
                .product(name: "PL0Experiments", package: "PL0-LanguageKit"),
                .product(name: "PL0FrontendConformance", package: "PL0-LanguageKit"),
                .product(name: "IncrementalParsing", package: "Incremental-Parsing"),
                .product(name: "LanguageTooling", package: "Language-Tooling"),
                .product(name: "MarkdownLanguageTooling", package: "Markdown-LanguageKit"),
                .product(name: "MarkdownRendering", package: "Markdown-LanguageKit"),
                .product(
                    name: "ModEditBundledLanguages",
                    package: "ModEdit-Bundled-Languages"),
                .product(name: "JSONLanguage", package: "JSON-LanguageKit"),
                .product(name: "Grammar", package: "Grammar"),
                .product(name: "Railroad", package: "Railroad"),
                .product(
                    name: "GrammarLanguage",
                    package: "Grammar-LanguageKit"),
                .product(name: "DOTLanguage", package: "DOT-LanguageKit"),
                .product(name: "SwiftLayoutRendering", package: "Swift-Layout"),
                .product(name: "DOTRendering", package: "DOT-LanguageKit"),
                .product(name: "CSSLanguage", package: "CSS-LanguageKit"),
            ]),
        .executableTarget(
            name: "ModEditApp",
            dependencies: ["ModEditAppKit"],
            // Info.plist is consumed by scripts/make-app.sh when assembling the
            // .app bundle; SwiftPM must not treat it as a target resource.
            exclude: ["Resources/Info.plist"]),
        .executableTarget(
            name: "ModEditExperimentCLI",
            dependencies: [
                "ModEditAppKit",
                .product(name: "PL0FrontendConformance", package: "PL0-LanguageKit"),
                .product(name: "IncrementalParsing", package: "Incremental-Parsing"),
            ]),
        .testTarget(name: "ModEditCoreTests", dependencies: ["ModEditCore"]),
        .testTarget(
            name: "ModEditTests",
            dependencies: [
                "ModEditCore", "ModEditAppKit",
                .product(name: "PL0Execution", package: "PL0-LanguageKit"),
                .product(name: "PL0Experiments", package: "PL0-LanguageKit"),
                .product(name: "MarkdownRendering", package: "Markdown-LanguageKit"),
                .product(name: "LaTeXLanguage", package: "LaTeX-LanguageKit"),
                .product(name: "LaTeXRendering", package: "LaTeX-LanguageKit"),
                .product(name: "IncrementalParsing", package: "Incremental-Parsing"),
                .product(name: "LanguageTooling", package: "Language-Tooling"),
            ]),
    ]
)
