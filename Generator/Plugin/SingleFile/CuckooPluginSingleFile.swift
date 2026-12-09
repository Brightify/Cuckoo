import Foundation
import PackagePlugin

/// Generates every Cuckoofile module into one file, `GeneratedMocks.swift`, as Cuckoo 2's plugin of this name did:
/// one build command, which runs every entry whatever the target depends on. Entries mock the files they list in
/// `sources`, or the Xcode target their `xcodeproj` table names; one with neither mocks the files of the target's
/// dependency with its name. `CuckooPlugin` instead generates a file per dependency.
///
/// It shares `SourcesArguments.swift`, `CuckoofileScan.swift` and `PluginSupport.swift` with `CuckooPlugin`, through
/// links in its folder.
@main
struct CuckooPluginSingleFile: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) async throws -> [Command] {
        let sources: [ListedSource] = target.dependencies
            .flatMap { dependency in
                switch dependency {
                case .product(let product):
                    return product.targets
                case .target(let target):
                    return [target]
                @unknown default:
                    return []
                }
            }
            // Only Swift targets: a C, C++ or Objective-C target's files aren't Swift for the generator to read.
            .compactMap { $0 as? SwiftSourceModuleTarget }
            .filter { isMockable($0.kind) && $0.moduleName != "Cuckoo" }
            .flatMap { module in
                module.sourceFiles.filter { $0.type == .source }.map { ListedSource(swiftModule: module.moduleName, url: $0.url) }
            }

        return try singleFileCommands(
            sources: sources,
            executableFactory: context.tool(named:),
            projectDir: context.package.directoryURL,
            derivedSourcesDir: context.pluginWorkDirectoryURL,
            projectSources: context.package.targets
                .compactMap { $0 as? SwiftSourceModuleTarget }
                .flatMap { $0.sourceFiles.filter { $0.type == .source }.map(\.url) },
            xcodeprojSources: { _ in [] }
        )
    }
}

#if canImport(XcodeProjectPlugin)
import XcodeProjectPlugin

extension CuckooPluginSingleFile: XcodeBuildToolPlugin {
    func createBuildCommands(context: XcodePluginContext, target: XcodeTarget) throws -> [Command] {
        let sources: [ListedSource] = target.dependencies.flatMap { dependency -> [ListedSource] in
            switch dependency {
            case .product(let product):
                return product.targets
                    .compactMap { $0 as? SwiftSourceModuleTarget }
                    .filter { isMockable($0.kind) && $0.moduleName != "Cuckoo" }
                    .flatMap { module in
                        module.sourceFiles.filter { $0.type == .source }.map { ListedSource(swiftModule: module.moduleName, url: $0.url) }
                    }
            case .target(let target):
                // An Xcode target's display name may differ from its module's, so its files have none.
                guard target.displayName != "Cuckoo" else { return [] }
                return target.inputFiles.filter(isSwiftSource).map { ListedSource(swiftModule: nil, url: $0.url) }
            @unknown default:
                return []
            }
        }

        return try singleFileCommands(
            sources: sources,
            executableFactory: context.tool(named:),
            projectDir: context.xcodeProject.directoryURL,
            derivedSourcesDir: context.pluginWorkDirectoryURL,
            projectSources: context.xcodeProject.targets.flatMap { $0.inputFiles.filter(isSwiftSource).map(\.url) },
            xcodeprojSources: { configuration in xcodeprojSources(in: configuration, project: context.xcodeProject) }
        )
    }
}
#endif

/// - Parameters:
///   - sources: The files of the target's dependencies, which an entry without `sources` takes those of its name from.
///   - projectSources: Every Swift file of the package or Xcode project, which an entry's `sources` may name.
///   - xcodeprojSources: The files of the Xcode targets that the Cuckoofile's `xcodeproj` tables name.
private func singleFileCommands(
    sources: [ListedSource],
    executableFactory: (String) throws -> PluginContext.Tool,
    projectDir: URL,
    derivedSourcesDir: URL,
    projectSources: [URL],
    xcodeprojSources: (String) -> [XcodeprojSources]
) throws -> [Command] {
    let configurationURL = projectDir.appending(path: "Cuckoofile.toml")
    let configuration = try readCuckoofile(in: projectDir)
    let outputURL = derivedSourcesDir.appending(component: "GeneratedMocks.swift")
    let listing = try sourcesArguments(sources, listURL: derivedSourcesDir.appending(component: "Sources.txt"))
    let xcodeprojListing = try xcodeprojSourcesArguments(
        xcodeprojSources(configuration),
        listURL: derivedSourcesDir.appending(component: "XcodeprojSources.txt")
    )
    var arguments: [String] = ["--configuration", configurationURL.path(percentEncoded: false)]
    arguments += listing.arguments
    arguments += xcodeprojListing.arguments
    arguments += swiftVersionArguments()
    // The entries' `sources` may read any of the project's files, so the command depends on all of them.
    let inputFiles: [URL] = [configurationURL] + listing.inputFiles + xcodeprojListing.inputFiles + sources.map(\.url) + projectSources

    return [
        .buildCommand(
            displayName: "Generate Cuckoo mocks (single file)",
            executable: try executableFactory("CuckooGenerator").url,
            arguments: arguments,
            // No `CUCKOO_MODULE_NAME`: the generator runs every module of the Cuckoofile, into the one output.
            environment: [
                "PROJECT_DIR": projectDir.path(percentEncoded: false),
                "CUCKOO_OVERRIDE_OUTPUT": outputURL.path(percentEncoded: false),
                "LLVM_PROFILE_FILE": profileFile(in: derivedSourcesDir),
            ],
            inputFiles: inputFiles,
            outputFiles: [outputURL]
        )
    ]
}
