import Foundation
import Testing
@testable import CuckooGenerator

@Suite
struct ModuleTests {
    private func dto(sources: Module.DTO.Sources? = nil, xcodeprojTarget: String??) -> Module.DTO {
        Module.DTO(
            imports: nil,
            publicImports: nil,
            testableImports: nil,
            sources: sources,
            exclude: nil,
            regex: nil,
            globalActors: nil,
            output: "Mocks.swift",
            filenameFormat: nil,
            options: nil,
            xcodeproj: xcodeprojTarget.map { Module.DTO.Xcodeproj(target: $0) }
        )
    }

    /// Cuckoo 2's `xcodeproj` table: the files of its target, which the build plugins pass in Xcode, are mocked
    /// after `sources`, as Cuckoo 2 merged them.
    @Test
    func xcodeprojFilesComeAfterSources() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "CuckooXcodeproj-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory.appending(path: "App"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        for name in ["Listed.swift", "App/Target.swift"] {
            try "protocol P {}".write(to: directory.appending(path: name), atomically: true, encoding: .utf8)
        }
        let target = Path(directory.appending(path: "App/Target.swift").path(percentEncoded: false))
        let module = try Module(
            name: "MyApp",
            output: nil,
            // The plugin's files aren't the module's: its `xcodeproj` target's are.
            pluginSources: [Module.PluginSource(path: Path("/elsewhere/Other.swift"), swiftModule: "MyApp")],
            xcodeprojSources: [target],
            configurationPath: Path(directory.appending(path: "Cuckoofile.toml").path(percentEncoded: false)),
            dto: dto(sources: .paths(["Listed.swift"]), xcodeprojTarget: "App")
        )
        #expect(module.xcodeproj?.target == "App")
        #expect(!module.sourcesAreFromPlugin)
        let (sources, warnings) = Generator.expandSources(of: module)
        #expect(sources.flatMap(\.files).map(\.fileName) == ["Listed.swift", "Target.swift"])
        #expect(warnings.isEmpty)
    }

    /// An entry with only an `xcodeproj` table mocks its target's files, not the plugin's listing.
    @Test
    func xcodeprojWithoutSources() throws {
        let module = try Module(
            name: "MyApp",
            output: nil,
            pluginSources: [Module.PluginSource(path: Path("/project/Other.swift"), swiftModule: nil)],
            xcodeprojSources: [],
            configurationPath: Path("/project/Cuckoofile.toml"),
            dto: dto(xcodeprojTarget: "App")
        )
        #expect(module.sources == nil)
        #expect(module.xcodeprojSources == [])
        #expect(Generator.expandSources(of: module).warnings.isEmpty)
    }

    /// Without a build plugin in Xcode to read the project, the `xcodeproj` table gives no files: a warning says
    /// so, and `sources` are mocked alone.
    @Test
    func xcodeprojWithoutPassedFilesWarns() throws {
        let listed = try Module(
            name: "MyApp",
            output: nil,
            configurationPath: Path("/project/Cuckoofile.toml"),
            dto: dto(sources: .paths(["/project/App/*.swift"]), xcodeprojTarget: "App")
        )
        let warnings = Generator.expandSources(of: listed).warnings.filter { $0.contains("xcodeproj") }
        #expect(warnings == [
            "Module MyApp reads the files of the Xcode target 'App' from its `xcodeproj` table, which only Cuckoo's build "
                + "plugins can do, for a target of the Xcode project they build. Only its `sources` are mocked: list the "
                + "target's files in `sources` to mock them here.",
        ])

        let unlisted = try Module(name: "MyApp", output: nil, configurationPath: Path("/project/Cuckoofile.toml"), dto: dto(xcodeprojTarget: "App"))
        let unlistedWarnings = Generator.expandSources(of: unlisted).warnings
        #expect(unlistedWarnings.count == 1)
        #expect(unlistedWarnings.first?.contains("It lists no `sources`, so it generates no mocks") == true)
    }

    /// Cuckoo 2 required the table's `target` too.
    @Test
    func xcodeprojWithoutTargetIsRejected() throws {
        let error = try #require(throws: Module.ModuleInitError.self) {
            try Module(name: "MyApp", output: nil, configurationPath: Path("/project/Cuckoofile.toml"), dto: dto(xcodeprojTarget: .some(nil)))
        }
        #expect(String(describing: error) == "Module MyApp's `xcodeproj` table needs a `target`, the Xcode target whose files to mock.")
    }

    @Test
    func noXcodeproj() throws {
        let module = try Module(name: "MyApp", output: nil, configurationPath: Path("/project/Cuckoofile.toml"), dto: dto(xcodeprojTarget: nil))
        #expect(module.name == "MyApp")
        #expect(module.xcodeproj == nil)
    }
}
