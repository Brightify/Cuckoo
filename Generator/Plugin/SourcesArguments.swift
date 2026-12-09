import Foundation

// Shared by `CuckooPlugin` and `CuckooPluginSingleFile`, which links this file: a plugin can't depend on a library
// target. The generator's tests link it too (Generator/Tests/SourcesArguments.swift).

/// A file for the generator's source listing, and the Swift module it belongs to where that's certain.
struct ListedSource {
    let swiftModule: String?
    let url: URL
}

/// The generator's arguments for a target's files: one `--source` per file, so the command needs no file of its own
/// and a deleted plugin directory regenerates on the next build. A long listing, which could pass the system's limit
/// on command-line length, goes in a `--sources-list` file instead, as does an empty one, which `--source` can't express.
func sourcesArguments(_ sources: [ListedSource], listURL: URL) throws -> (arguments: [String], inputFiles: [URL]) {
    let lines = sources.map { "\($0.swiftModule ?? "")\t\($0.url.path(percentEncoded: false))" }
    if !lines.isEmpty, let arguments = inlineArguments(lines, option: "--source") {
        return (arguments, [])
    }
    try writeSourcesList(lines, to: listURL)
    return (["--sources-list", listURL.path(percentEncoded: false)], [listURL])
}

/// The Swift files of the Xcode target that a Cuckoofile entry's `xcodeproj` table names, which Cuckoo 2 read from
/// the project file. Empty when the target compiles no Swift file.
struct XcodeprojSources {
    let entry: String
    let urls: [URL]
}

/// The generator's arguments for the files of the entries' `xcodeproj` targets: one `--xcodeproj-source` per file,
/// with the entry, a tab and the path, and one with no path for an entry whose target has no files, so the generator
/// knows the target was found. A long listing goes in a `--xcodeproj-sources-list` file of those lines instead. No
/// entries, no arguments.
func xcodeprojSourcesArguments(_ sources: [XcodeprojSources], listURL: URL) throws -> (arguments: [String], inputFiles: [URL]) {
    let lines = sources.flatMap { entry in
        entry.urls.isEmpty ? ["\(entry.entry)\t"] : entry.urls.map { "\(entry.entry)\t\($0.path(percentEncoded: false))" }
    }
    guard !lines.isEmpty else { return ([], []) }
    if let arguments = inlineArguments(lines, option: "--xcodeproj-source") {
        return (arguments, [])
    }
    try writeSourcesList(lines, to: listURL)
    return (["--xcodeproj-sources-list", listURL.path(percentEncoded: false)], [listURL])
}

/// `option` before each line, or nil when they'd be too long for the command line.
private func inlineArguments(_ lines: [String], option: String) -> [String]? {
    guard lines.reduce(0, { $0 + $1.utf8.count + option.utf8.count + 2 }) <= maximumInlineSourcesLength else { return nil }
    return lines.flatMap { [option, $0] }
}

/// Well under macOS's 1 MiB limit on a command's arguments and environment together, even with both listings inline.
private let maximumInlineSourcesLength = 256 * 1024

/// Writes the lines of a `--sources-list` or `--xcodeproj-sources-list` file, one per line. An unchanged list isn't
/// rewritten, so the build only reruns the generator when the target's files change.
private func writeSourcesList(_ lines: [String], to url: URL) throws {
    let contents = Data(lines.map { "\($0)\n" }.joined().utf8)
    guard (try? Data(contentsOf: url)) != contents else { return }
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try contents.write(to: url, options: .atomic)
}
