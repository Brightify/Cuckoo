import Foundation
import PackagePlugin

// Shared by `CuckooPlugin` and `CuckooPluginSingleFile`, which links this file: a plugin can't depend on a library
// target.

struct MissingCuckoofileError: Error, CustomStringConvertible {
    let directory: URL

    private var path: String {
        let path = directory.path(percentEncoded: false)
        return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    var description: String {
        "Cuckoo's build plugin needs a Cuckoofile.toml in \(path), the folder of the "
            + "package or Xcode project whose target uses the plugin. Add one with a [modules.<Name>] entry for each "
            + "module to mock; see Cuckoo's Getting Started article."
    }
}

/// The Cuckoofile next to the package or Xcode project, which the generator reads too. A missing one is an error
/// here, where it can say what to add, instead of a failed generator run.
func readCuckoofile(in directory: URL) throws -> String {
    let url = directory.appending(path: "Cuckoofile.toml")
    guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else {
        throw MissingCuckoofileError(directory: directory)
    }
    return try String(contentsOf: url, encoding: .utf8)
}

/// A generator built from source with code coverage (an Xcode scheme gathering it) writes its profile here: the
/// sandbox lets it write only in the plugin's work directory.
func profileFile(in derivedSourcesDir: URL) -> String {
    derivedSourcesDir.appending(component: "CuckooGenerator-%m.profraw").path(percentEncoded: false)
}

/// Library and executable targets can be mocked: a test target may depend on, and `@testable import`, either.
func isMockable(_ kind: ModuleKind) -> Bool {
    kind == .generic || kind == .executable
}

#if canImport(XcodeProjectPlugin)
import XcodeProjectPlugin

/// An Xcode target's Swift source file: its other sources, C, C++ or Objective-C, aren't the generator's to read.
func isSwiftSource(_ file: File) -> Bool {
    file.type == .source && file.url.pathExtension == "swift"
}

/// The Swift files of the targets that the Cuckoofile's `xcodeproj` tables name, as Cuckoo 2 read them from the
/// project file, for the entries in `entries`, or every entry. A table whose `path` names another project gets none,
/// and the generator says so; one naming a target the project doesn't have is a warning here.
func xcodeprojSources(in configuration: String, project: XcodeProject, entries: Set<String>? = nil) -> [XcodeprojSources] {
    cuckoofileXcodeprojs(in: configuration).sorted { $0.key < $1.key }.compactMap { entry, table in
        guard entries?.contains(entry) ?? true, let targetName = table.target,
              xcodeprojPath(table.path, namesProject: project.displayName, in: project.directoryURL) else { return nil }
        guard let target = project.targets.first(where: { $0.displayName == targetName }) else {
            Diagnostics.warning(
                "The Cuckoofile entry '\(entry)' reads the files of the Xcode target '\(targetName)', which the project "
                    + "'\(project.displayName)' doesn't have (it has: \(project.targets.map(\.displayName).sorted().joined(separator: ", "))). "
                    + "Name one of its targets in `xcodeproj.target`, or list the files in `sources`."
            )
            return nil
        }
        return XcodeprojSources(entry: entry, urls: target.inputFiles.filter(isSwiftSource).map(\.url))
    }
}
#endif

/// Tells the generator which compiler the mocks are for: the one building this plugin, which SwiftPM and Xcode build
/// with the toolchain that then builds the mocks. Before Swift 6.2, the mocks leave out what older compilers don't
/// have. `CUCKOO_LEGACY_CONCURRENCY` in the build's environment asks for those mocks from any compiler.
func swiftVersionArguments(environment: [String: String] = ProcessInfo.processInfo.environment) -> [String] {
    if let value = environment["CUCKOO_LEGACY_CONCURRENCY"], !value.isEmpty, value != "0" {
        return ["--swift-version", "6.0"]
    }
    #if compiler(>=6.2)
    return ["--swift-version", "6.2"]
    #elseif compiler(>=6.1)
    return ["--swift-version", "6.1"]
    #else
    return ["--swift-version", "6.0"]
    #endif
}
