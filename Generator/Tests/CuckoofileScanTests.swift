import Foundation
import Testing
@testable import CuckooGenerator

/// The plugin's line-by-line reading of a Cuckoofile, which finds the entries without a TOML parser.
struct CuckoofileScanTests {
    @Test
    func modulesComeFromTablesDottedKeysAndInlineTables() {
        let names = cuckoofileModuleNames(in: """
            modules.Kit.imports = ["Foundation"]

            [modules.App]
            sources = ["App/*.swift"]

            [modules.App.options]
            keepDocumentation = true

            [modules]
            Tools = { sources = ["Tools/*.swift"] }

            [modules."Quoted.Name"]
            """)
        #expect(names == ["App", "Tools", "Kit", "Quoted.Name"])
    }

    @Test
    func commentsAndStringsDontHideOrAddEntries() {
        let names = cuckoofileModuleNames(in: #"""
            # [modules.Commented]
            [modules.A] # a comment
            header = """
            [modules.InsideString]
            """
            [modules.B]
            """#)
        #expect(names == ["A", "B"])
    }

    private static let delimiter = String(repeating: "\"", count: 3)
    static let closingLines: [(line: String, closes: Bool)] = [
        ("x \\\\" + delimiter, true),          // x \\"""
        ("x \\" + delimiter, false),             // x \"""
        ("x \\\"" + delimiter, true),           // x \""""
        ("x " + delimiter, true),                // x """
        ("x \"\"" + delimiter, true),            // x """""
        ("x \"\" y", false),
    ]

    /// A basic multi-line string closes at three quotes that aren't escaped: `\"""` is an escaped quote and two
    /// more, `\\"""` an escaped backslash and the delimiter, and `""""` a quote and the delimiter.
    @Test(arguments: closingLines)
    func multilineBasicStringCloses(line: String, closes: Bool) {
        #expect(closesMultilineString(Substring(line), delimiter: "\"") == closes)
    }

    @Test
    func multilineLiteralStringHasNoEscapes() {
        #expect(closesMultilineString(#"x \'''"#, delimiter: "'"))
    }

    @Test
    func entriesAfterAnEscapedClosingAreRead() {
        let names = cuckoofileModuleNames(in: #"""
            [modules.A]
            header = """
            x \\"""
            [modules.B]
            """#)
        #expect(names == ["A", "B"])
    }

    @Test
    func sourcesAreFoundInEachSpelling() {
        #expect(cuckoofileEntry(named: "App", listsSourcesIn: "[modules.App]\nsources = [\"a.swift\"]"))
        #expect(cuckoofileEntry(named: "App", listsSourcesIn: "[modules]\nApp = { sources = [\"a.swift\"] }"))
        #expect(cuckoofileEntry(named: "App", listsSourcesIn: "modules.App.sources = [\"a.swift\"]"))
        #expect(!cuckoofileEntry(named: "App", listsSourcesIn: "[modules.App]\nimports = [\"Foundation\"]"))
        #expect(!cuckoofileEntry(named: "App", listsSourcesIn: "[modules.Other]\nsources = [\"a.swift\"]"))
    }

    /// An `xcodeproj` table lists the files of its target, as `sources` do.
    @Test
    func xcodeprojCountsAsSources() {
        #expect(cuckoofileEntry(named: "App", listsSourcesIn: "[modules.App.xcodeproj]\ntarget = \"App\""))
        #expect(cuckoofileEntry(named: "App", listsSourcesIn: "[modules.App]\nxcodeproj = { target = \"App\" }"))
        #expect(cuckoofileEntry(named: "App", listsSourcesIn: "modules.App.xcodeproj.target = \"App\""))
        #expect(!cuckoofileEntry(named: "App", listsSourcesIn: "[modules.Other.xcodeproj]\ntarget = \"App\""))
    }

    @Test
    func xcodeprojTablesAreReadInEachSpelling() {
        let tables = cuckoofileXcodeprojs(in: #"""
            [modules.Table]
            sources = ["a.swift"]

            [modules.Table.xcodeproj]
            # Path to the folder with the .xcodeproj.
            path = "Generator" # a comment
            target = "Cuckoonator"

            [modules.Inline]
            xcodeproj = { "target" = 'My "App"', path = "Apps/My.xcodeproj" }

            [modules.Other]
            modules.Dotted.xcodeproj.target = "Escaped \"Name\""
            """#)
        #expect(tables == [
            "Table": CuckoofileXcodeproj(target: "Cuckoonator", path: "Generator"),
            "Inline": CuckoofileXcodeproj(target: #"My "App""#, path: "Apps/My.xcodeproj"),
        ])
        // A dotted key inside a table names a key of that table.
        #expect(cuckoofileXcodeprojs(in: #"modules.Dotted.xcodeproj.target = "Escaped \"Name\"""#) == [
            "Dotted": CuckoofileXcodeproj(target: #"Escaped "Name""#, path: nil),
        ])
    }

    /// The plugin reads the targets of the project it builds: an `xcodeproj` table without a `path`, or with one to
    /// that project or its folder, names it, but not one to another project.
    @Test(arguments: [
        (nil, true),
        (".", true),
        ("./", true),
        ("App.xcodeproj", true),
        ("../Project/App.xcodeproj", true),
        ("/work/Project", true),
        ("Other.xcodeproj", false),
        ("Generator", false),
        ("..", false),
    ] as [(String?, Bool)])
    func xcodeprojPathNamesTheProject(path: String?, names: Bool) {
        #expect(xcodeprojPath(path, namesProject: "App", in: URL(filePath: "/work/Project", directoryHint: .isDirectory)) == names)
    }

    /// An entry that no target can generate, such as a misspelled module, is a warning naming it.
    @Test
    func entriesNoTargetUsesAreNamed() {
        #expect(unusedCuckoofileEntriesWarning(entries: ["App", "AppTests"], usableNames: ["App", "AppTests", "Kit"]) == nil)
        let warning = unusedCuckoofileEntriesWarning(entries: ["App", "Netwrk"], usableNames: ["App", "AppTests", "Network"])
        #expect(warning?.hasPrefix("The Cuckoofile's entry 'Netwrk' names no target") == true)
    }

    /// A module that the target using Cuckoo reaches only through another module gets no mocks, so its entry warns,
    /// even when it's a target of the same package; so does a target that doesn't depend on Cuckoo.
    @Test
    func onlyDirectDependenciesOfTargetsUsingCuckooAreUsable() {
        let names = usableEntryNames(of: [
            ScannedTarget(name: "Core", dependsOnCuckoo: false, dependencies: []),
            ScannedTarget(name: "Feature", dependsOnCuckoo: false, dependencies: ["Core"]),
            ScannedTarget(name: "FeatureTests", dependsOnCuckoo: true, dependencies: ["Feature", "Cuckoo"]),
            ScannedTarget(name: "Mocks", dependsOnCuckoo: true, dependencies: ["Cuckoo"]),
        ])
        #expect(names == ["Feature", "FeatureTests", "Mocks", "Cuckoo"])
        let warning = unusedCuckoofileEntriesWarning(entries: ["Feature", "Core", "FeatureTests"], usableNames: names)
        #expect(warning?.contains("'Core'") == true)
        #expect(warning?.contains("'Feature'") == false)
        #expect(warning?.contains("direct dependency of the test target") == true)
    }

    /// The whole `modules` table on one line, quoted keys with escaped quotes, and three quotes inside a one-line
    /// string, which open no multi-line string.
    @Test
    func inlineModulesTablesEscapedKeysAndQuotesInStrings() {
        let configuration = #"""
            modules = { App = { sources = ["App/*.swift"] }, "My App" = { imports = ["Foundation"] } }
            [modules."Shop \"Tests\""]
            note = '"""'
            [modules.After]
            """#
        #expect(cuckoofileModuleNames(in: configuration) == ["App", "My App", #"Shop "Tests""#, "After"])
        #expect(cuckoofileEntry(named: "App", listsSourcesIn: configuration))
        // A comment after the table, and a `#` inside a multi-line string's first line, are neither entries nor
        // comments that hide the string's end.
        #expect(cuckoofileModuleNames(in: "modules = {} # { X = 1 }") == [])
        #expect(cuckoofileModuleNames(in: #"""
            x = """a" # """
            [modules.H]
            """#) == ["H"])
    }

    /// An entry named after a target whose module has another name, as `My-Core`'s is `My_Core`, is told the name.
    @Test
    func entryNamedAfterARenamedTargetIsToldTheModuleName() throws {
        let warning = try #require(unusedCuckoofileEntriesWarning(entries: ["My-Core"], usableNames: ["My_Core", "AppTests"], moduleNames: ["My-Core": "My_Core"]))
        #expect(warning.contains("[modules.My_Core]"))
        #expect(!warning.contains("names no target"))
    }

}
