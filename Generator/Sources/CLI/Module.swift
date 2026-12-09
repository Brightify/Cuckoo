final class Module: Sendable {
    let name: String
    let imports: [String]
    let publicImports: [String]
    let testableImports: [String]
    let sources: [Path]?
    /// Whether `sources` are the files a build plugin listed, which are used as they are instead of as globs.
    let sourcesAreFromPlugin: Bool
    /// The `xcodeproj` table, Cuckoo 2's way of mocking the files of an Xcode target, which the build plugins read
    /// from the project in Xcode.
    let xcodeproj: Xcodeproj?
    /// The files of the `xcodeproj` table's target, which a build plugin passed with `--xcodeproj-source`, mocked
    /// along with `sources`; nil when none passed them.
    let xcodeprojSources: [Path]?
    /// The Swift module each of `sources` belongs to, from the table form of `sources`.
    let swiftModules: [Path: String]
    /// The Swift module the build plugin generates for, which the files in its directory belong to.
    let sourceModule: SourceModule?
    let exclude: [String]
    /// Patterns a type's name must match one of to be mocked. Empty mocks every type.
    let regexes: [String]
    /// Global actors declared outside the mocked sources, so attributes naming them isolate the mocks.
    let globalActors: [String]
    let output: String
    let filenameFormat: String?
    let options: Options
    /// The Cuckoofile's folder, which relative paths, and the paths in the mocks' file headers, start from.
    let projectDirectory: Path

    /// - Parameters:
    ///   - sourceModule: The Swift module the build plugin generates for. The table form of `sources` names the
    ///     modules explicitly instead.
    ///   - pluginSources: The source files of the targets the build plugin generates for. A module without
    ///     `sources` or `xcodeproj` mocks the files of the target with its name, or every file if no target has its
    ///     name and `pluginSourcesWithoutOwnName` allows it; one with `sources` keeps its own.
    ///   - pluginSourcesWithoutOwnName: Whether a module without `sources` takes all of `pluginSources` when none has
    ///     its name, as the build plugin's command for one module wants. With every module in one run, as for
    ///     `CuckooPluginSingleFile`, each would mock the same files.
    ///   - xcodeprojSources: The files of the target that the `xcodeproj` table names, which the build plugins pass
    ///     in Xcode; nil when no plugin passed them.
    init(
        name: String,
        output: String?,
        overriddenOutput: String? = nil,
        sourceModule: SourceModule? = nil,
        pluginSources: [PluginSource]? = nil,
        pluginSourcesWithoutOwnName: Bool = true,
        xcodeprojSources: [Path]? = nil,
        configurationPath: Path,
        dto: DTO
    ) throws {
        if let xcodeproj = dto.xcodeproj {
            guard let target = xcodeproj.target?.trimmed, !target.isEmpty else {
                throw ModuleInitError.missingXcodeprojTarget(name: name)
            }
            self.xcodeproj = Xcodeproj(target: target, path: xcodeproj.path)
            self.xcodeprojSources = xcodeprojSources
        } else {
            self.xcodeproj = nil
            self.xcodeprojSources = nil
        }

        guard overriddenOutput != nil || output != nil || dto.output != nil else {
            throw ModuleInitError.missingOutput(name: name)
        }

        self.name = name
        self.projectDirectory = configurationPath.parent
        self.imports = dto.imports?.map(\.trimmed) ?? []
        self.publicImports = dto.publicImports?.map(\.trimmed) ?? []
        self.testableImports = dto.testableImports?.map(\.trimmed) ?? []
        // A relative source is a pattern under the Cuckoofile's directory, whose own name may have characters a
        // pattern reads as wildcards, as `glob [v2]` does: it's escaped, so only the source's own are. With
        // `glob = false`, a source is a path.
        let glob = dto.options?.glob ?? true
        func path(_ source: String) -> Path {
            Path(source.trimmed, expandingTilde: true)
                .relative(to: glob ? Glob.escaped(configurationPath.parent.rawValue) : configurationPath.parent.rawValue)
        }
        // A module with an `xcodeproj` table mocks its target's files, as in Cuckoo 2, not the plugin's.
        let listedByPlugin = dto.xcodeproj == nil ? pluginSources : nil
        self.sourcesAreFromPlugin = dto.sources == nil && listedByPlugin != nil
        switch dto.sources {
        case nil:
            let ownSources = listedByPlugin?.filter { $0.swiftModule == name }
            let listed = ownSources?.isEmpty == false || !pluginSourcesWithoutOwnName ? ownSources : listedByPlugin
            self.sources = listed?.map(\.path)
            self.swiftModules = Dictionary((listed ?? []).compactMap { source in source.swiftModule.map { (source.path, $0) } }) { first, _ in first }
            self.sourceModule = sourceModule
        case .paths(let paths)?:
            self.sources = paths.map(path)
            self.swiftModules = [:]
            self.sourceModule = sourceModule
        case .byModule(let pathsByModule)?:
            let sources = pathsByModule.sorted { $0.key < $1.key }.flatMap { module, paths in paths.map { (path($0), module.trimmed) } }
            self.sources = sources.map(\.0)
            self.swiftModules = Dictionary(sources) { first, _ in first }
            self.sourceModule = nil
        }
        self.exclude = dto.exclude?.map(\.trimmed) ?? []
        self.regexes = dto.regex?.values ?? []
        self.globalActors = dto.globalActors?.map(\.trimmed) ?? []
        self.output = (overriddenOutput ?? dto.output ?? output)!
        self.filenameFormat = dto.filenameFormat
        self.options = Options(
            glob: glob,
            omitHeaders: dto.options?.omitHeaders ?? false,
            keepDocumentation: dto.options?.keepDocumentation ?? true,
            protocolsOnly: dto.options?.protocolsOnly ?? false,
            mockNaming: MockNaming(
                prefix: dto.options?.mockPrefix?.trimmed ?? MockNaming.default.prefix,
                suffix: dto.options?.mockSuffix?.trimmed ?? MockNaming.default.suffix
            ),
            defaultIsolation: try Self.defaultIsolation(dto.options?.defaultIsolation, moduleName: name)
        )

        if let filenameFormat, !filenameFormat.contains("{}") {
            throw ModuleInitError.wrongFilenameFormat
        }
        try Self.validate(options.mockNaming, moduleName: name)
    }

    /// `defaultIsolation` takes the values SwiftPM's and Xcode's default-isolation settings do.
    private static func defaultIsolation(_ value: String?, moduleName: String) throws -> Isolation? {
        switch value?.trimmed {
        case nil, "nonisolated":
            nil
        case "MainActor":
            .globalActor("MainActor")
        case let value?:
            throw ModuleInitError.invalidDefaultIsolation(name: moduleName, value: value)
        }
    }

    /// The mock's name must be a different identifier from the mocked type's, and from the `<Type>Stub` class
    /// generated next to it.
    private static func validate(_ naming: MockNaming, moduleName: String) throws {
        let identifierCharacters = { (text: String) in
            text.allSatisfy { $0 == "_" || $0.isLetter || $0.isNumber }
        }
        guard identifierCharacters(naming.prefix), identifierCharacters(naming.suffix),
              naming.prefix.first?.isNumber != true else {
            throw ModuleInitError.invalidMockNaming(name: moduleName, reason: "`mockPrefix` and `mockSuffix` may only contain letters, digits and underscores, and `mockPrefix` can't start with a digit.")
        }
        guard !naming.prefix.isEmpty || !naming.suffix.isEmpty else {
            throw ModuleInitError.invalidMockNaming(name: moduleName, reason: "`mockPrefix` and `mockSuffix` can't both be empty, or each mock would have its mocked type's name.")
        }
        guard !(naming.prefix.isEmpty && naming.suffix == "Stub") else {
            throw ModuleInitError.invalidMockNaming(name: moduleName, reason: "`mockSuffix = \"Stub\"` without a prefix gives mocks the name of the `<Type>Stub` classes Cuckoo generates next to them.")
        }
    }

    struct Options {
        /// Whether `sources` are globs, as they are by default, or paths.
        let glob: Bool
        /// Whether to leave out the comment naming the source file before its mocks.
        let omitHeaders: Bool
        let keepDocumentation: Bool
        let protocolsOnly: Bool
        let mockNaming: MockNaming
        /// The isolation of the sources' types that don't state one, as the module's `defaultIsolation` setting
        /// gives them. `nil` is `nonisolated`, Swift's default.
        let defaultIsolation: Isolation?
    }

    enum ModuleInitError: Error, CustomStringConvertible {
        case missingOutput(name: String)
        case wrongFilenameFormat
        case missingXcodeprojTarget(name: String)
        case invalidMockNaming(name: String, reason: String)
        case invalidDefaultIsolation(name: String, value: String)

        var description: String {
            switch self {
            case .missingOutput(let moduleName):
                return "Missing `output` parameter in module \(moduleName). Either define a global `output` or add `output` to the module."
            case .wrongFilenameFormat:
                return "Filename format must contain \"{}\" to denote where to put the base filename."
            case .missingXcodeprojTarget(let name):
                return "Module \(name)'s `xcodeproj` table needs a `target`, the Xcode target whose files to mock."
            case .invalidMockNaming(let name, let reason):
                return "Invalid mock naming in module \(name): \(reason)"
            case .invalidDefaultIsolation(let name, let value):
                return "Invalid `defaultIsolation = \"\(value)\"` in module \(name): use \"MainActor\" or \"nonisolated\", as the module's own default isolation."
            }
        }
    }
}

extension Module {
    /// An `xcodeproj` table: the Xcode target whose files the module mocks, and the path of its project, which the
    /// build plugins read.
    struct Xcodeproj: Sendable {
        let target: String
        let path: String?
    }
}

extension Module {
    /// A file the build plugin lists with `--sources-list`, and the Swift module it belongs to where the plugin knows it.
    struct PluginSource: Hashable, Sendable {
        let path: Path
        let swiftModule: String?
    }
}

extension Module {
    /// A Swift module and the directory of its sources. A file elsewhere, which a Cuckoofile module may also
    /// list, belongs to another module.
    struct SourceModule: Sendable {
        let name: String
        let directory: Path

        func contains(_ file: Path) -> Bool {
            file.standardRawValue.hasPrefix(directory.standardRawValue + "/")
        }
    }
}

extension Module {
    struct DTO: Decodable {
        let imports: [String]?
        let publicImports: [String]?
        let testableImports: [String]?
        let sources: Sources?
        let exclude: [String]?
        let regex: Patterns?
        let globalActors: [String]?
        let output: String?
        let filenameFormat: String?
        let options: Options?
        let xcodeproj: Xcodeproj?

        struct Options: Decodable {
            let keepDocumentation: Bool?
            let protocolsOnly: Bool?
            let mockPrefix: String?
            let mockSuffix: String?
            let defaultIsolation: String?
            var glob: Bool? = nil
            var omitHeaders: Bool? = nil
            /// Cuckoo 2's option, which is read but has no effect: mocks always override inherited members.
            var enableInheritance: Bool? = nil
        }

        /// `sources`: an array of paths, or a table of them by the Swift module they belong to, e.g.
        /// `{ App = ["App/**/*.swift"], Core = ["Core/**/*.swift"] }`.
        enum Sources: Decodable {
            case paths([String])
            case byModule([String: [String]])

            init(from decoder: any Decoder) throws {
                if var list = try? decoder.unkeyedContainer() {
                    var paths: [String] = []
                    while !list.isAtEnd {
                        paths.append(try list.decode(String.self))
                    }
                    self = .paths(paths)
                    return
                }
                let table = try decoder.container(keyedBy: ModuleKey.self)
                self = .byModule(try Dictionary(uniqueKeysWithValues: table.allKeys.map { key in
                    (key.stringValue, try table.decode([String].self, forKey: key))
                }))
            }

            private struct ModuleKey: CodingKey {
                let stringValue: String
                var intValue: Int? { nil }

                init(stringValue: String) {
                    self.stringValue = stringValue
                }

                init?(intValue: Int) {
                    nil
                }
            }
        }

        /// `regex`: one pattern, or an array of them.
        struct Patterns: Decodable {
            let values: [String]

            init(from decoder: any Decoder) throws {
                if let pattern = try? decoder.singleValueContainer().decode(String.self) {
                    values = [pattern]
                    return
                }
                var patterns = try decoder.unkeyedContainer()
                var values: [String] = []
                while !patterns.isAtEnd {
                    values.append(try patterns.decode(String.self))
                }
                self.values = values
            }
        }

        /// The `xcodeproj` table: the Xcode target whose files to mock, and the path, relative to the Cuckoofile, of
        /// its project or the folder that holds it. The build plugins read it from the Cuckoofile themselves.
        struct Xcodeproj: Decodable {
            let target: String?
            var path: String? = nil
        }
    }
}

extension Module: CustomDebugStringConvertible {
    var debugDescription: String {
        [
            "imports:\(imports.map { "\n\t-\($0)" }.joined(separator: ", "))",
            "public imports:\(publicImports.map { "\n\t-\($0)" }.joined(separator: ", "))",
            "testable imports:\(testableImports.map { "\n\t-\($0)" }.joined(separator: ", "))",
            sources.map { "sources\(sourcesAreFromPlugin ? " (from the build plugin)" : ""):\($0.map { "\n\t-\($0.rawValue)" }.joined())" },
            xcodeproj.map { "xcodeproj target: \($0.target)\($0.path.map { " in \($0)" } ?? "")" },
            xcodeprojSources.map { "xcodeproj sources (from the build plugin):\($0.map { "\n\t-\($0.rawValue)" }.joined())" },
            "excluded types:\(exclude.map { "\n\t-\($0)" }.joined())",
            regexes.isEmpty ? nil : "regex:\(regexes.map { "\n\t-\($0)" }.joined())",
            "output: \(output)",
            filenameFormat.map { "filename format: \($0)" },
            "options:\(options.debugDescription.split(separator: "\n", omittingEmptySubsequences: false).map { "\n\t- \($0)" }.joined())",
        ]
        .compactMap { $0 }
        .joined(separator: "\n")
    }
}

extension Module.Options: CustomDebugStringConvertible {
    var debugDescription: String {
        [
            "glob: \(glob)",
            "omit headers: \(omitHeaders)",
            "keep documentation: \(keepDocumentation)",
            "protocols only: \(protocolsOnly)",
            "mock prefix: \(mockNaming.prefix)",
            "mock suffix: \(mockNaming.suffix)",
            "default isolation: \(defaultIsolation?.sourceDescription ?? "none")",
        ]
        .compactMap { $0 }
        .joined(separator: "\n")
    }
}
