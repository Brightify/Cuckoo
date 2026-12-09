import Foundation
import Testing
@testable import CuckooGenerator

/// Pins how `Cuckoofile.toml` is read: every key, how outputs fall back and override each other, module
/// filtering, and which configurations are rejected.
@Suite
struct CuckoofileTests {
    private static let repositoryRoot = URL(filePath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    private static let configurationPath = Path("/project/Cuckoofile.toml")

    private func parse(
        _ contents: String,
        configurationPath: Path = configurationPath,
        overriddenOutput: String? = nil,
        requestedModuleName: String? = nil
    ) throws -> [String: Module] {
        let modules = try Cuckoofile.modules(
            from: contents,
            configurationPath: configurationPath,
            overriddenOutput: overriddenOutput,
            requestedModuleName: requestedModuleName
        )
        return Dictionary(uniqueKeysWithValues: modules.map { ($0.name, $0) })
    }

    // MARK: Keys

    @Test
    func everyModuleKey() throws {
        let module = try #require(try parse("""
            [modules.App]
            imports = ["Foundation", " UIKit "]
            publicImports = ["Shared"]
            testableImports = ["App"]
            sources = ["Sources/App/**/*.swift", "/absolute/File.swift"]
            exclude = ["Excluded", "AlsoExcluded"]
            regex = "^Service"
            output = "Tests/Mocks"
            filenameFormat = "{}Mock"

            [modules.App.options]
            keepDocumentation = false
            protocolsOnly = true
            mockPrefix = "Fake"
            mockSuffix = "Double"
            """)["App"])

        #expect(module.imports == ["Foundation", "UIKit"])
        #expect(module.publicImports == ["Shared"])
        #expect(module.testableImports == ["App"])
        // Relative sources resolve against the Cuckoofile's folder; absolute ones are kept.
        #expect(module.sources?.map(\.rawValue) == ["/project/Sources/App/**/*.swift", "/absolute/File.swift"])
        #expect(module.exclude == ["Excluded", "AlsoExcluded"])
        #expect(module.regexes == ["^Service"])
        #expect(module.output == "Tests/Mocks")
        #expect(module.filenameFormat == "{}Mock")
        #expect(module.options.keepDocumentation == false)
        #expect(module.options.protocolsOnly == true)
        #expect(module.options.mockNaming == MockNaming(prefix: "Fake", suffix: "Double"))
    }

    @Test
    func defaults() throws {
        let module = try #require(try parse("""
            [modules.App]
            output = "Mocks.swift"
            """)["App"])

        #expect(module.imports.isEmpty)
        #expect(module.publicImports.isEmpty)
        #expect(module.testableImports.isEmpty)
        #expect(module.sources == nil)
        #expect(module.exclude.isEmpty)
        #expect(module.regexes.isEmpty)
        #expect(module.filenameFormat == nil)
        #expect(module.options.keepDocumentation == true)
        #expect(module.options.protocolsOnly == false)
        #expect(module.options.mockNaming == MockNaming(prefix: "Mock", suffix: ""))
    }

    /// `regex` takes one pattern or an array of them (Brightify/Cuckoo#535).
    @Test
    func regexArray() throws {
        let module = try #require(try parse("""
            [modules.App]
            output = "Mocks.swift"
            regex = ["^Service", "Repository$"]
            """)["App"])
        #expect(module.regexes == ["^Service", "Repository$"])
    }

    /// Mocks can be named `<prefix><Type><suffix>` (Brightify/Cuckoo#564).
    @Test
    func mockNamingWithSuffixOnly() throws {
        let module = try #require(try parse("""
            [modules.App]
            output = "Mocks.swift"
            [modules.App.options]
            mockPrefix = ""
            mockSuffix = "Mock"
            """)["App"])
        #expect(module.options.mockNaming.mockName(of: "Service") == "ServiceMock")
    }

    @Test(arguments: [
        ("\"\"", "\"\"", "can't both be empty"),
        ("\"\"", "\"Stub\"", "`<Type>Stub` classes"),
        ("\"Mock-\"", "\"\"", "letters, digits and underscores"),
        ("\"1Mock\"", "\"\"", "can't start with a digit"),
        ("\"Mock\"", "\" Fake\"", nil),
    ])
    func mockNamingIsValidated(prefix: String, suffix: String, error: String?) throws {
        let contents = """
            [modules.App]
            output = "Mocks.swift"
            [modules.App.options]
            mockPrefix = \(prefix)
            mockSuffix = \(suffix)
            """
        guard let error else {
            #expect(try parse(contents)["App"]?.options.mockNaming == MockNaming(prefix: "Mock", suffix: "Fake"))
            return
        }
        let thrown = try #require(throws: Cuckoofile.ParseError.self) { try parse(contents) }
        #expect(String(describing: thrown).contains(error))
    }

    @Test
    func unknownKeysAreIgnoredWithAWarning() throws {
        let contents = """
            unknown = 1

            [modules.App]
            output = "Mocks.swift"
            testableImport = ["App"]

            [modules.App.options]
            protocolOnly = true
            """
        #expect(try parse(contents).keys.sorted() == ["App"])
        let warnings = Cuckoofile.warnings(for: contents)
        #expect(warnings.count == 3)
        #expect(warnings.contains { $0.hasPrefix("The Cuckoofile key 'unknown' isn't one Cuckoo reads") })
        #expect(warnings.contains { $0.hasPrefix("The Cuckoofile key 'modules.App.testableImport' isn't one Cuckoo reads") })
        #expect(warnings.contains { $0.hasPrefix("The Cuckoofile key 'modules.App.options.protocolOnly' isn't one Cuckoo reads") })
    }

    /// A plugin's run for one module reports that module's keys, and the file's own, but not other modules'.
    @Test
    func aModuleRunWarnsOnlyAboutItsModule() {
        let contents = """
            unknown = 1

            [modules.App]
            testableImport = ["App"]

            [modules.Kit]
            importz = ["Foundation"]
            """
        let warnings = Cuckoofile.warnings(for: contents, module: "Kit")
        #expect(warnings.count == 2)
        #expect(warnings.contains { $0.hasPrefix("The Cuckoofile key 'unknown' isn't one Cuckoo reads") })
        #expect(warnings.contains { $0.hasPrefix("The Cuckoofile key 'modules.Kit.importz' isn't one Cuckoo reads") })
    }

    /// `[module.App]`, singular, defines no module: both the key and the missing modules are reported.
    @Test
    func misspelledModulesTableWarns() {
        let warnings = Cuckoofile.warnings(for: """
            [module.App]
            sources = ["App.swift"]
            """)
        #expect(warnings.contains { $0.hasPrefix("The Cuckoofile key 'module' isn't one Cuckoo reads") })
        #expect(warnings.contains { $0.hasPrefix("The Cuckoofile defines no modules") })
    }

    /// An option written at the module's level says where it belongs.
    @Test
    func misplacedOptionSaysWhereItGoes() {
        let warnings = Cuckoofile.warnings(for: """
            [modules.App]
            output = "Mocks.swift"
            keepDocumentation = false
            """)
        #expect(warnings == [
            "The Cuckoofile key 'modules.App.keepDocumentation' is an option, so it's ignored here: put it in the module's `[modules.App.options]` table.",
        ])
    }

    /// Every key the documentation's examples use is known.
    @Test
    func documentedKeysDontWarn() throws {
        #expect(Cuckoofile.warnings(for: """
            output = "Mocks.swift"

            [modules.App]
            imports = ["Foundation"]
            publicImports = []
            testableImports = ["App"]
            sources = { App = ["App/**/*.swift"] }
            exclude = ["Legacy"]
            regex = "Service$"
            globalActors = ["DatabaseActor"]
            filenameFormat = "{}Mocks"

            [modules.App.options]
            keepDocumentation = false
            protocolsOnly = false
            mockPrefix = "Mock"
            mockSuffix = ""
            defaultIsolation = "MainActor"
            glob = true
            omitHeaders = false
            enableInheritance = true

            [modules.App.xcodeproj]
            path = "."
            target = "App"
            """).isEmpty)
    }

    /// Cuckoo 2.4.0's README example, its comments' options set, reads without a warning or an error.
    @Test
    func cuckoo2ReadmeExampleStillReads() throws {
        let contents = """
            output = "Tests/Swift/Generated/GeneratedMocks.swift"

            [modules.MyProject]
            output = "Tests/Swift/Generated/GeneratedMocks+MyProject.swift"
            imports = ["Foundation"]
            publicImports = ["ExampleModule"]
            testableImports = ["RxSwift"]
            sources = [
                "Tests/Swift/Source/*.swift",
            ]
            exclude = ["ExcludedTestClass"]
            regex = ""

            [modules.MyProject.options]
            glob = false
            keepDocumentation = false
            enableInheritance = false
            protocolsOnly = true
            omitHeaders = true

            [modules.MyProject.xcodeproj]
            path = "Generator"
            target = "Cuckoonator"

            [modules.AnotherProject]
            """
        #expect(Cuckoofile.warnings(for: contents).isEmpty)
        let modules = try parse(contents)
        let project = try #require(modules["MyProject"])
        #expect(project.output == "Tests/Swift/Generated/GeneratedMocks+MyProject.swift")
        #expect(project.sources?.map(\.rawValue) == ["/project/Tests/Swift/Source/*.swift"])
        #expect(project.options.glob == false)
        #expect(project.options.omitHeaders)
        #expect(project.options.protocolsOnly)
        #expect(project.xcodeproj?.target == "Cuckoonator")
        #expect(modules["AnotherProject"]?.output == "Tests/Swift/Generated/GeneratedMocks.swift")
    }

    /// Cuckoo 2's `xcodeproj` table is read, and the files of its target that the build plugins pass in Xcode go to
    /// the module of that name.
    @Test
    func xcodeprojTableGetsThePassedFiles() throws {
        let contents = """
            [modules.App]
            output = "Mocks.swift"
            [modules.App.xcodeproj]
            path = "Projects"
            target = "App"

            [modules.Other]
            output = "Mocks.swift"
            sources = ["Other/*.swift"]
            """
        #expect(Cuckoofile.warnings(for: contents).isEmpty)
        let passed = try GenerateCommand.xcodeprojSources(fromLines: ["App\t/project/App/A.swift", "App\t/project/App/B.swift", "Empty\t"])
        #expect(passed == ["App": [Path("/project/App/A.swift"), Path("/project/App/B.swift")], "Empty": []])

        let modules = try Cuckoofile.modules(
            from: contents,
            configurationPath: Self.configurationPath,
            overriddenOutput: nil,
            requestedModuleName: nil,
            xcodeprojSources: passed
        )
        let app = try #require(modules.first { $0.name == "App" })
        #expect(app.xcodeproj?.target == "App")
        #expect(app.xcodeproj?.path == "Projects")
        #expect(app.xcodeprojSources == [Path("/project/App/A.swift"), Path("/project/App/B.swift")])
        let other = try #require(modules.first { $0.name == "Other" })
        #expect(other.xcodeproj == nil)
        #expect(other.xcodeprojSources == nil)

        // Run by hand, no files are passed.
        #expect(try parse(contents)["App"]?.xcodeprojSources == nil)

        #expect(throws: (any Error).self) {
            try GenerateCommand.xcodeprojSources(fromLines: ["/project/App/A.swift"])
        }
    }

    /// The single-file plugin runs every module with one listing: a module without `sources` takes only the files of
    /// the target with its name, not every file, which each such module would mock again.
    @Test
    func everyModuleTakesOnlyItsOwnPluginFiles() throws {
        let contents = """
            [modules.App]
            [modules.Placeholder]
            """
        let listing = [
            Module.PluginSource(path: Path("/project/Sources/App/A.swift"), swiftModule: "App"),
            Module.PluginSource(path: Path("/project/Sources/Core/B.swift"), swiftModule: "Core"),
        ]
        let modules = try Cuckoofile.modules(
            from: contents,
            configurationPath: Self.configurationPath,
            overriddenOutput: "/derived/GeneratedMocks.swift",
            requestedModuleName: nil,
            pluginSources: listing
        )
        #expect(modules.map(\.name) == ["App", "Placeholder"])
        #expect(modules[0].sources == [Path("/project/Sources/App/A.swift")])
        #expect(modules[1].sources == [])

        // One module's command, as `CuckooPlugin` runs it, takes every file when none has its name.
        let placeholder = try #require(try Cuckoofile.modules(
            from: contents,
            configurationPath: Self.configurationPath,
            overriddenOutput: "/derived/GeneratedMocks.swift",
            requestedModuleName: "Placeholder",
            pluginSources: listing
        ).first)
        #expect(placeholder.sources == listing.map(\.path))
    }

    // MARK: Output

    @Test
    func globalOutputIsTheFallback() throws {
        let modules = try parse("""
            output = "Global.swift"

            [modules.Inherits]
            sources = []

            [modules.Own]
            output = "Own.swift"
            """)
        #expect(modules["Inherits"]?.output == "Global.swift")
        #expect(modules["Own"]?.output == "Own.swift")
    }

    @Test
    func overriddenOutputWinsOverModuleOutput() throws {
        let modules = try parse("""
            [modules.Own]
            output = "Own.swift"

            [modules.None]
            sources = []
            """, overriddenOutput: "/derived/Mocks.swift")
        #expect(modules["Own"]?.output == "/derived/Mocks.swift")
        #expect(modules["None"]?.output == "/derived/Mocks.swift")
    }

    @Test
    func overriddenOutputWinsOverGlobalOutput() throws {
        let modules = try parse("""
            output = "Global.swift"

            [modules.App]
            sources = []
            """, overriddenOutput: "/derived/Mocks.swift")
        #expect(modules["App"]?.output == "/derived/Mocks.swift")
    }

    @Test
    func missingOutputIsRejected() {
        #expect(throws: (any Error).self) {
            try parse("""
                [modules.App]
                sources = []
                """)
        }
    }

    // MARK: Modules

    @Test
    func multipleModules() throws {
        let modules = try parse("""
            output = "Mocks.swift"
            [modules.A]
            [modules.B]
            [modules.C]
            """)
        #expect(modules.keys.sorted() == ["A", "B", "C"])
    }

    @Test
    func requestedModuleNameFilters() throws {
        let contents = """
            output = "Mocks.swift"
            [modules.A]
            [modules.B]
            """
        #expect(try parse(contents, requestedModuleName: "B").keys.sorted() == ["B"])
        #expect(try parse(contents, requestedModuleName: "Missing").isEmpty)
    }

    @Test
    func noModules() throws {
        #expect(try parse("output = \"Mocks.swift\"").isEmpty)
        #expect(try parse("").isEmpty)
    }

    // MARK: Rejected configurations

    @Test(arguments: [
        // `modules` isn't a table.
        "modules = \"App\"",
        // A module isn't a table.
        "[modules]\nApp = \"Mocks.swift\"",
        // A value of the wrong type.
        "[modules.App]\noutput = \"Mocks.swift\"\n[modules.App.options]\nkeepDocumentation = \"yes\"",
        "[modules.App]\noutput = \"Mocks.swift\"\nsources = \"Sources/*.swift\"",
        // A filename format without the `{}` placeholder.
        "[modules.App]\noutput = \"Mocks\"\nfilenameFormat = \"Mock\"",
        // An `xcodeproj` table without a target, which Cuckoo 2 rejected too.
        "[modules.App]\noutput = \"Mocks.swift\"\n[modules.App.xcodeproj]\npath = \".\"",
        // Not valid TOML.
        "[modules.App\noutput = \"Mocks.swift\"",
        "[modules.App]\noutput = ",
    ])
    func rejected(_ contents: String) {
        #expect(throws: (any Error).self) {
            try parse(contents)
        }
    }

    // MARK: Real configurations

    @Test
    func repositoryCuckoofile() throws {
        let url = Self.repositoryRoot.appending(path: "Cuckoofile.toml")
        // The plugins set every module's output.
        let modules = try parse(
            String(contentsOf: url, encoding: .utf8),
            configurationPath: Path(url.path(percentEncoded: false)),
            overriddenOutput: "/derived/GeneratedMocks.swift"
        )
        #expect(modules.keys.sorted() == ["CuckooMainActorTestSources", "CuckooPluginTestSources", "CuckooTestSources"])
        #expect(modules["CuckooPluginTestSources"]?.sources == nil)
        #expect(modules["CuckooMainActorTestSources"]?.sources == nil)
        #expect(modules["CuckooMainActorTestSources"]?.options.defaultIsolation == .globalActor("MainActor"))
        #expect(modules["CuckooTestSources"]?.testableImports == ["Cuckoo", "CuckooTestSources"])
        #expect(modules["CuckooTestSources"]?.exclude == ["ExcludedTestClass", "ExcludedProtocol"])
        #expect(modules["CuckooTestSources"]?.options.keepDocumentation == false)
        #expect(modules["CuckooTestSources"]?.swiftModules.values.sorted() == ["CuckooTestSources"])
    }

    /// Every TOML example in the documentation articles parses, except the Cuckoo 2 half of the migration
    /// example, which is rejected with the way to migrate. Examples without an output get the plugin's.
    @Test
    func documentationExamples() throws {
        func examples(in article: String) throws -> [String] {
            let text = try String(
                contentsOf: Self.repositoryRoot.appending(path: "Source/Cuckoo.docc/\(article).md"),
                encoding: .utf8
            )
            return text.split(separator: "```toml\n", omittingEmptySubsequences: false).dropFirst().map {
                String($0.split(separator: "```", omittingEmptySubsequences: false).first ?? "")
            }
        }

        let gettingStarted = try examples(in: "GettingStarted")
        try #require(gettingStarted.count == 2)
        let pluginListed = try #require(try Cuckoofile.modules(
            from: gettingStarted[0],
            configurationPath: Self.configurationPath,
            overriddenOutput: "/derived/Mocks.swift",
            requestedModuleName: nil,
            pluginSources: [
                Module.PluginSource(path: Path("/project/Sources/App/A.swift"), swiftModule: "App"),
                Module.PluginSource(path: Path("/project/Sources/Core/B.swift"), swiftModule: "Core"),
            ]
        ).first)
        #expect(pluginListed.name == "App")
        #expect(pluginListed.testableImports == ["App"])
        // The plugin lists every dependency's files; the module takes those of the target with its name.
        #expect(pluginListed.sources == [Path("/project/Sources/App/A.swift")])
        #expect(pluginListed.sourcesAreFromPlugin)

        // The Xcode example lists its own `sources`.
        let xcode = try #require(try Cuckoofile.modules(
            from: gettingStarted[1],
            configurationPath: Self.configurationPath,
            overriddenOutput: "/derived/Mocks.swift",
            requestedModuleName: nil
        ).first)
        #expect(xcode.name == "AppTests")
        #expect(xcode.testableImports == ["App"])
        #expect(!xcode.sourcesAreFromPlugin)

        let cuckoofile = try examples(in: "Cuckoofile")
        try #require(cuckoofile.count == 6)
        // No example uses a key Cuckoo doesn't read.
        for example in gettingStarted + cuckoofile {
            #expect(Cuckoofile.warnings(for: example).isEmpty, "\(example)")
        }

        let full = try #require(try parse(cuckoofile[0])["App"])
        #expect(full.output == "Tests/Generated/GeneratedMocks.swift")
        #expect(full.imports == ["Foundation"])
        #expect(full.exclude == ["AppDelegate"])
        #expect(full.options.keepDocumentation == false)
        #expect(full.options.defaultIsolation == .globalActor("MainActor"))

        let globs = try #require(try parse(cuckoofile[1], overriddenOutput: "/derived/Mocks.swift")["App"])
        #expect(globs.sources?.map(\.rawValue) == ["/project/Sources/App/**/*.swift", "/project/Sources/Shared/{Clock,Store}.swift"])

        let byModule = try #require(try parse(cuckoofile[2], overriddenOutput: "/derived/Mocks.swift")["AppAndCore"])
        #expect(byModule.swiftModules.values.sorted() == ["App", "Core"])

        let xcodeproj = try #require(try parse(cuckoofile[3], overriddenOutput: "/derived/Mocks.swift")["MyAppTests"])
        #expect(xcodeproj.xcodeproj?.target == "MyApp")
        #expect(xcodeproj.xcodeproj?.path == nil)
        #expect(xcodeproj.sources == nil)

        let byHand = try #require(try parse(cuckoofile[4])["MyApp"])
        #expect(byHand.sources?.map(\.rawValue) == ["/project/MyApp/**/*.swift", "/project/Shared/**/*.swift"])

        let xcodePlugin = try #require(try parse(cuckoofile[5], overriddenOutput: "/derived/Mocks.swift")["MyAppTests"])
        #expect(xcodePlugin.sources?.map(\.rawValue) == ["/project/MyApp/**/*.swift", "/project/Shared/**/*.swift"])
        #expect(xcodePlugin.testableImports == ["MyApp"])
    }

    /// A value of the wrong type names its key and the type it takes, not the file's syntax.
    @Test(arguments: [
        (#"sources = "Sources/App/*.swift""#, "`modules.App.sources` has a value of the wrong type. Write a list of paths"),
        (#"exclude = "A""#, "`modules.App.exclude` has a value of the wrong type. Write a list of strings"),
        (#"sources = { App = "x" }"#, "`modules.App.sources` has a value of the wrong type."),
    ])
    func mistypedValuesNameTheirKey(line: String, message: String) throws {
        let contents = """
            [modules.App]
            output = "Mocks.swift"
            \(line)
            """
        let thrown = try #require(throws: Cuckoofile.ParseError.self) { try parse(contents) }
        #expect(String(describing: thrown).contains(message))
        #expect(!String(describing: thrown).contains("Define modules as"))
    }

}
