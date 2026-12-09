import Foundation
import PackagePlugin

@main
struct CuckooPlugin: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) async throws -> [Command] {
        let dependencyModules = target.dependencies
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
        let sourceModules = dependencyModules.map { module in
            SourceModule(
                name: module.moduleName,
                sources: module.sourceFiles.filter { $0.type == .source }.map(\.url),
                swiftModule: (module.moduleName, module.directoryURL)
            )
        }

        // Also a build command keyed by the target's own name, as in an Xcode project, so the Cuckoofile can have a
        // `[modules.TargetName]` entry that mocks files of the package's own dependencies, or lists its own
        // `sources`. Another package's products aren't passed to it: an entry lists their files to mock them. The
        // command still depends on every dependency's files, which a `sources` entry may name.
        let rootTargets = Set(context.package.targets.map(\.id))
        let ownModules = zip(dependencyModules, sourceModules).filter { rootTargets.contains($0.0.id) }.map(\.1)
        let selfModule = SourceModule(
            name: target.name,
            sources: sourceModules.flatMap(\.sources),
            listedSources: ownModules.flatMap(\.listedSources)
        )
        let configuration = try readCuckoofile(in: context.package.directoryURL)
        // An entry for none of them generates nothing, without an error: usually a misspelled or renamed module.
        let entries = cuckoofileModuleNames(in: configuration)
        let generated = Set(sourceModules.map(\.name) + [target.name])
        // A target itself can have an entry, and so can a module that a target compiling mocks, which depends on
        // Cuckoo, depends on directly: the plugin generates only for the direct dependencies of its target.
        let usableNames = usableEntryNames(of: context.package.targets.map { packageTarget in
            ScannedTarget(
                name: packageTarget.name,
                dependsOnCuckoo: dependsOnCuckoo(packageTarget.dependencies),
                dependencies: moduleNames(of: packageTarget.dependencies)
            )
        })
        let targetModuleNames = Dictionary(context.package.targets.compactMap { packageTarget in
            (packageTarget as? SourceModuleTarget).flatMap { $0.moduleName == packageTarget.name ? nil : (packageTarget.name, $0.moduleName) }
        }) { first, _ in first }
        if let warning = unusedCuckoofileEntriesWarning(entries: entries, usableNames: usableNames.union(generated), moduleNames: targetModuleNames) {
            Diagnostics.warning(warning)
        }
        if !entries.isEmpty, entries.isDisjoint(with: generated) {
            Diagnostics.warning(
                "The Cuckoofile has no entry for target '\(target.name)' or its dependencies (\(generated.sorted().joined(separator: ", "))), "
                    + "so it gets no mocks. Its entries: \(entries.sorted().joined(separator: ", ")). Name an entry after one of them."
            )
        }
        // The entry named after the target mocks its own package's targets, or the files it lists: with neither, it
        // would generate an empty file.
        if entries.contains(target.name), ownModules.isEmpty, !cuckoofileEntry(named: target.name, listsSourcesIn: configuration) {
            Diagnostics.warning(
                "The Cuckoofile entry '\(target.name)' has no `sources`, and the target depends on no target of this package, "
                    + "so the entry mocks nothing. List the files to mock in its `sources`, as for another package's products."
            )
        }

        return try commandsPerModule(
            sourceModules: sourceModules + [selfModule],
            executableFactory: context.tool(named:),
            targetName: target.name,
            projectDir: context.package.directoryURL,
            configuration: configuration,
            derivedSourcesDir: context.pluginWorkDirectoryURL,
            projectSources: context.package.targets
                .compactMap { $0 as? SwiftSourceModuleTarget }
                .flatMap { $0.sourceFiles.filter { $0.type == .source }.map(\.url) }
        )
    }
}

/// Whether a target depends on Cuckoo, as one that compiles mocks does.
private func dependsOnCuckoo(_ dependencies: [TargetDependency]) -> Bool {
    dependencies.contains { dependency in
        switch dependency {
        case .product(let product): product.name == "Cuckoo"
        case .target(let target): target.name == "Cuckoo"
        @unknown default: false
        }
    }
}

/// The module names of a package target's dependencies, which the Cuckoofile can name entries after.
private func moduleNames(of dependencies: [TargetDependency]) -> [String] {
    dependencies.flatMap { dependency -> [String] in
        switch dependency {
        case .product(let product): product.targets.compactMap { ($0 as? SourceModuleTarget)?.moduleName }
        case .target(let target): [(target as? SourceModuleTarget)?.moduleName ?? target.name]
        @unknown default: []
        }
    }
}

#if canImport(XcodeProjectPlugin)
import XcodeProjectPlugin

extension CuckooPlugin: XcodeBuildToolPlugin {
    func createBuildCommands(context: XcodePluginContext, target: XcodeTarget) throws -> [Command] {
        let projectDir = context.xcodeProject.directoryURL
        let configuration = try readCuckoofile(in: projectDir)

        // Xcode reports a test target's dependencies on packages' products, but not on targets of its own
        // project. An entry for those is named after the test target and lists its `sources`, as in Cuckoo 2.
        let sourceModules: [SourceModule] = target.dependencies.flatMap { dependency -> [SourceModule] in
            switch dependency {
            case .product(let product):
                return product.targets
                    .compactMap { $0 as? SwiftSourceModuleTarget }
                    .filter { isMockable($0.kind) && $0.moduleName != "Cuckoo" }
                    .map { module in
                        SourceModule(
                            name: module.moduleName,
                            sources: module.sourceFiles.filter { $0.type == .source }.map(\.url),
                            swiftModule: (module.moduleName, module.directoryURL)
                        )
                    }
            case .target(let target):
                guard target.displayName != "Cuckoo" else { return [] }
                return [SourceModule(name: target.displayName, sources: target.inputFiles.filter(isSwiftSource).map(\.url))]
            @unknown default:
                return []
            }
        }
        // Without an entry this target generates, or with one that lists no files, it would compile no mocks and
        // say nothing. The line reader can misread an unusual Cuckoofile, so one that mentions `modules` but where
        // it finds no entry at all isn't an error here; an empty one, or one without `modules`, is.
        let entries = cuckoofileModuleNames(in: configuration)
        let generated = Set(sourceModules.map(\.name) + [target.displayName])
        // As in a package, the direct dependencies of a target that compiles mocks, which depends on Cuckoo, and,
        // since Xcode doesn't say which of the project's targets use Cuckoo, every one of them: each test target's
        // entry is named after it.
        let usableNames = Set(context.xcodeProject.targets.map(\.displayName)).union(usableEntryNames(of: context.xcodeProject.targets.map { projectTarget in
            ScannedTarget(
                name: projectTarget.displayName,
                dependsOnCuckoo: projectTarget.dependencies.contains { dependency in
                    if case .product(let product) = dependency { product.name == "Cuckoo" } else { false }
                },
                dependencies: projectTarget.dependencies.flatMap { dependency -> [String] in
                    switch dependency {
                    case .product(let product): product.targets.compactMap { ($0 as? SourceModuleTarget)?.moduleName }
                    case .target(let target): [target.displayName]
                    @unknown default: []
                    }
                }
            )
        }))
        if let warning = unusedCuckoofileEntriesWarning(entries: entries, usableNames: usableNames.union(generated)) {
            Diagnostics.warning(warning)
        }

        // Also a build command keyed by the test target's own name, whose entry lists the files to mock. It gets the
        // project's own targets it depends on, never a package product's sources; only those have a Swift module.
        var allSourceModules = sourceModules
        let ownModules = sourceModules.filter { $0.swiftModule == nil }
        let selfModule = SourceModule(
            name: target.displayName,
            sources: sourceModules.flatMap(\.sources),
            listedSources: ownModules.flatMap(\.listedSources)
        )
        allSourceModules.append(selfModule)

        // Without an entry this target generates, or with one that lists no files, it compiles no mocks, as with
        // Cuckoo 2's `CuckooPluginModular`: a warning says so. The line reader can misread an unusual Cuckoofile, so
        // one that mentions `modules` but where it finds no entry at all gets none.
        let readerMayHaveMissedEntries = entries.isEmpty && configuration.contains("modules")
        if !readerMayHaveMissedEntries, entries.isDisjoint(with: generated) {
            Diagnostics.warning(xcodeTargetWithoutEntryWarning(testTarget: target.displayName, entries: entries.sorted(), listsNoSources: false))
        }
        // The entry named after the test target mocks the project's targets Xcode reports, or what it lists.
        if entries.contains(target.displayName), selfModule.listedSources.isEmpty,
           !cuckoofileEntry(named: target.displayName, listsSourcesIn: configuration) {
            Diagnostics.warning(xcodeTargetWithoutEntryWarning(testTarget: target.displayName, entries: entries.sorted(), listsNoSources: true))
        }

        return try commandsPerModule(
            sourceModules: allSourceModules,
            executableFactory: context.tool(named:),
            targetName: target.displayName,
            projectDir: projectDir,
            configuration: configuration,
            derivedSourcesDir: context.pluginWorkDirectoryURL,
            projectSources: context.xcodeProject.targets.flatMap { $0.inputFiles.filter(isSwiftSource).map(\.url) },
            xcodeprojSources: xcodeprojSources(in: configuration, project: context.xcodeProject, entries: Set(allSourceModules.map(\.name)))
        )
    }
}

/// The warning for an Xcode target that uses the plugin but has no Cuckoofile entry it generates, or whose own entry
/// lists no files.
func xcodeTargetWithoutEntryWarning(testTarget: String, entries: [String], listsNoSources: Bool) -> String {
    let key = testTarget.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" } ? testTarget : "\"\(testTarget)\""
    let problem = listsNoSources
        ? "The Cuckoofile entry [modules.\(key)] lists no sources, so it mocks nothing."
        : "The Cuckoofile has no entry for the Xcode target '\(testTarget)' (it has: \(entries.isEmpty ? "none" : entries.joined(separator: ", "))), so it gets no mocks."
    return problem + " In an Xcode project, name the entry after the test target and list the files to mock: "
        + "[modules.\(key)] with sources = [\"App/**/*.swift\"], or an `xcodeproj` table naming the app's target. "
        + "Xcode doesn't tell the plugin which of the project's targets a test depends on. "
        + "CuckooPluginSingleFile instead generates every entry into one file."
}
#endif

struct SourceModule {
    let name: String
    let sources: [URL]
    /// The Swift module the sources are compiled into, and its directory, where it's certain: not for a test
    /// target's own entry, which gathers the sources of all its dependencies, nor for an Xcode target, whose
    /// display name may differ. The Cuckoofile entry may list files from elsewhere, which belong to other modules.
    let swiftModule: (name: String, directory: URL)?
    /// The sources passed to the generator, each with its Swift module where it's certain.
    let listedSources: [ListedSource]

    init(name: String, sources: [URL], swiftModule: (name: String, directory: URL)? = nil, listedSources: [ListedSource]? = nil) {
        self.name = name
        self.sources = sources
        self.swiftModule = swiftModule
        self.listedSources = listedSources ?? sources.map { ListedSource(swiftModule: swiftModule?.name, url: $0) }
    }
}

private func commandsPerModule(
    sourceModules: [SourceModule],
    executableFactory: (String) throws -> PluginContext.Tool,
    targetName: String,
    projectDir: URL,
    configuration: String,
    derivedSourcesDir: URL,
    projectSources: [URL],
    xcodeprojSources: [XcodeprojSources] = []
) throws -> [Command] {
    let configurationURL = projectDir.appending(path: "Cuckoofile.toml")
    let executable = try executableFactory("CuckooGenerator").url

    // Two products may share a target: its module is generated once.
    var seen: Set<String> = []
    let sourceModules = sourceModules.filter { seen.insert($0.name).inserted }
    return try sourceModules.map { sourceModule in
        let outputURL = derivedSourcesDir.appending(component: "GeneratedMocks_\(sourceModule.name).swift")
        // The Cuckoofile module mocks these files unless it lists its own `sources`.
        let sourcesListURL = derivedSourcesDir.appending(component: "Sources_\(sourceModule.name).txt")
        let listing = try sourcesArguments(sourceModule.listedSources, listURL: sourcesListURL)
        // The files of the Xcode target that the entry's `xcodeproj` table names.
        let xcodeprojListing = try xcodeprojSourcesArguments(
            xcodeprojSources.filter { $0.entry == sourceModule.name },
            listURL: derivedSourcesDir.appending(component: "XcodeprojSources_\(sourceModule.name).txt")
        )
        var arguments: [String] = ["--configuration", configurationURL.path(percentEncoded: false)]
        arguments += listing.arguments
        arguments += xcodeprojListing.arguments
        arguments += swiftVersionArguments()
        // An entry that lists its own `sources`, or an `xcodeproj` target, may read any of the project's files, so the
        // command depends on all of them; otherwise editing one wouldn't regenerate the mocks.
        let readsAnyFile = cuckoofileEntry(named: sourceModule.name, listsSourcesIn: configuration)
        let inputFiles: [URL] = [configurationURL] + listing.inputFiles + xcodeprojListing.inputFiles + sourceModule.sources + (readsAnyFile ? projectSources : [])

        return .buildCommand(
            // SwiftPM names a command by its display name and arguments, so two test targets that depend on the same
            // module would get one command between them without the target's name here.
            displayName: "Generate Cuckoo mocks for \(sourceModule.name) in \(targetName)",
            executable: executable,
            // The Cuckoofile is named outright, so the generator doesn't depend on finding it through `PROJECT_DIR`.
            arguments: arguments,
            environment: [
                "PROJECT_DIR": projectDir.path(percentEncoded: false),
                "CUCKOO_OVERRIDE_OUTPUT": outputURL.path(percentEncoded: false),
                "CUCKOO_MODULE_NAME": sourceModule.name,
                "LLVM_PROFILE_FILE": profileFile(in: derivedSourcesDir),
                // The generated file imports the sources' types from it by name; see `sources` in Source/Cuckoo.docc/Cuckoofile.md.
                "CUCKOO_SOURCE_MODULE": sourceModule.swiftModule?.name,
                "CUCKOO_SOURCE_MODULE_DIRECTORY": sourceModule.swiftModule?.directory.path(percentEncoded: false),
            ].compactMapValues { $0 },
            inputFiles: inputFiles,
            outputFiles: [outputURL]
        )
    }
}
