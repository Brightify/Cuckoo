// swift-tools-version:6.0

// The manifest for Swift 6.0 and 6.1. Package@swift-6.2.swift is the one for Swift 6.2 and later, with the settings
// and the test target that need it: keep the two in step.

import PackageDescription

// Swift 6.2's manifest also treats warnings as errors and adopts the upcoming features 6.0 doesn't have.
let swiftSettings: [SwiftSetting] = [
    .enableUpcomingFeature("ExistentialAny"),
    .enableUpcomingFeature("InternalImportsByDefault"),
] + (Context.environment["CUCKOO_UPCOMING_FEATURES"] ?? "")
    .split(separator: ",")
    .map { .enableUpcomingFeature(String($0)) }

/// Where the plugins' generator comes from. Master builds it from source. The release workflow's tagged commit sets
/// `prebuiltGenerator` to the release's `artifactbundle`, so plugin users don't compile
/// swift-syntax; `scripts/smoke-test-artifactbundle.sh` sets a local bundle to test one before it's released.
enum GeneratorBinary {
    case remote(url: String, checksum: String)
    case local(path: String)
}

let prebuiltGenerator: GeneratorBinary? = nil

/// The plugins find the generator by its executable's name, `CuckooGenerator`, which the bundle's executable has too.
let generator: Target.Dependency = prebuiltGenerator == nil ? "CuckooGenerator" : "CuckooGeneratorBinary"
/// With a prebuilt generator, the package declares neither the generator's source target nor its dependencies, so
/// swift-syntax doesn't constrain what a user's other packages, such as macro packages, resolve it to. Nor does it
/// declare the test targets, which a user's build would otherwise compile.
let buildsGenerator = prebuiltGenerator == nil
let generatorBinaryTargets: [Target] = switch prebuiltGenerator {
case .remote(let url, let checksum): [.binaryTarget(name: "CuckooGeneratorBinary", url: url, checksum: checksum)]
case .local(let path): [.binaryTarget(name: "CuckooGeneratorBinary", path: path)]
case nil: []
}

let package = Package(
    name: "Cuckoo",
    platforms: [
        .iOS("16.0"),
        .tvOS("16.0"),
        .macOS("13.0"),
        .watchOS("9.0"),
    ],
    products: [
        .library(
            name: "Cuckoo",
            targets: ["Cuckoo"]
        ),
        .plugin(
            name: "CuckooPlugin",
            targets: ["CuckooPlugin"]
        ),
        // Cuckoo 2's name for `CuckooPlugin`, which is the same plugin.
        .plugin(
            name: "CuckooPluginModular",
            targets: ["CuckooPlugin"]
        ),
        // Cuckoo 2's other plugin: every Cuckoofile module into one file.
        .plugin(
            name: "CuckooPluginSingleFile",
            targets: ["CuckooPluginSingleFile"]
        ),
    ] + (!buildsGenerator ? [] : [
        // The generator, for running by hand or from a script, as in Cuckoo 2. A release's manifest uses the prebuilt
        // generator instead, which a product can't name: run the one in its `CuckooGenerator.artifactbundle.zip`.
        .executable(
            name: "CuckooGenerator",
            targets: ["CuckooGenerator"]
        ),
    ]),
    dependencies: !buildsGenerator ? [] : [
        // Up to the next major release, so Cuckoo resolves alongside users' other packages. Packages still
        // at 0.x may break in a minor release, so they stop at the next minor one. The lockfiles pin exact revisions.
        // 600 is Swift 6.0's. A generator built with 600 or 601 writes mocks for compilers before Swift 6.2 only.
        .package(url: "https://github.com/swiftlang/swift-syntax", "600.0.0"..<"605.0.0"),
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.8.2"),
        .package(url: "https://github.com/dduan/TOMLDecoder", .upToNextMinor(from: "0.4.5")),
    ],
    targets: [
        .target(
            name: "Cuckoo",
            path: "Source",
            swiftSettings: swiftSettings
        ),
    ] + (!buildsGenerator ? [] : [
        .executableTarget(
            name: "CuckooGenerator",
            dependencies: [
                .product(name: "SwiftSyntax", package: "swift-syntax"),
                .product(name: "SwiftParser", package: "swift-syntax"),
                .product(name: "SwiftBasicFormat", package: "swift-syntax"),
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
                .product(name: "TOMLDecoder", package: "TOMLDecoder"),
            ],
            path: "Generator/Sources",
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "CuckooGeneratorTests",
            dependencies: [
                "CuckooGenerator",
                .product(name: "SwiftSyntax", package: "swift-syntax"),
                .product(name: "SwiftParser", package: "swift-syntax"),
            ],
            path: "Generator/Tests",
            swiftSettings: swiftSettings
        ),
        // The runtime test suite, laid out the way users consume Cuckoo: the code under test is a plain
        // module, and `CuckooPlugin` generates one mocks file per module it depends on, configured in
        // Cuckoofile.toml.
        .target(
            name: "CuckooTestSources",
            path: "Tests/Swift/Source",
            swiftSettings: swiftSettings
        ),
        // Its Cuckoofile entry lists no `sources`, so the plugin's `--sources-list` picks its files.
        .target(
            name: "CuckooPluginTestSources",
            path: "Tests/Plugin/Source",
            swiftSettings: swiftSettings
        ),
        .target(
            name: "CuckooMocks",
            dependencies: ["Cuckoo", "CuckooTestSources", "CuckooPluginTestSources"],
            path: "Tests/Swift/Mocks",
            swiftSettings: swiftSettings,
            plugins: ["CuckooPlugin"]
        ),
        .testTarget(
            name: "CuckooTests",
            dependencies: ["Cuckoo", "CuckooTestSources", "CuckooPluginTestSources", "CuckooMocks"],
            path: "Tests",
            exclude: ["Swift/Source", "Swift/Mocks", "Plugin/Source", "MainActor", "SingleFile"],
            swiftSettings: swiftSettings
        ),
        // `CuckooPluginSingleFile` generates every Cuckoofile module into one file, as the generator does for modules
        // that share an `output`, which merges the imports of all the sources.
        .target(
            name: "CuckooSingleFileMocks",
            dependencies: ["Cuckoo", "CuckooTestSources", "CuckooPluginTestSources"],
            path: "Tests/SingleFile/Mocks",
            swiftSettings: swiftSettings,
            plugins: ["CuckooPluginSingleFile"]
        ),
        .testTarget(
            name: "CuckooSingleFileTests",
            dependencies: ["Cuckoo", "CuckooTestSources", "CuckooPluginTestSources", "CuckooSingleFileMocks"],
            path: "Tests/SingleFile",
            exclude: ["Mocks"],
            swiftSettings: swiftSettings
        ),
    ]) + [
        .plugin(
            name: "CuckooPlugin",
            capability: .buildTool(),
            dependencies: [generator],
            path: "Generator/Plugin",
            // Its own target, which links the files the two plugins share.
            exclude: ["SingleFile"]
        ),
        .plugin(
            name: "CuckooPluginSingleFile",
            capability: .buildTool(),
            dependencies: [generator],
            path: "Generator/Plugin/SingleFile"
        ),
    ] + generatorBinaryTargets
)
