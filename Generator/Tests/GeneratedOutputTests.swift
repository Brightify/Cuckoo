import Foundation
import Testing
@testable import CuckooGenerator

/// The generated output of the runtime test sources and of small inputs. The runtime tests compile and run the
/// runtime sources' mocks, and the fixture matrix compiles every fixture's.
@Suite
struct GeneratedOutputTests {
    private static let repositoryRoot = URL(filePath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    /// `keepDocumentation` keeps the sources' documentation comments in the mocks, and leaves them out when it's off.
    @Test
    func documentation() async throws {
        let sources = ["Tests/Swift/Source/TestedProtocol.swift", "Tests/Swift/Source/UnicodeTestProtocol.swift"]
        let kept = try await generate(sources: sources, keepDocumentation: true)
        #expect(kept.lines.contains { $0.contains("///") && !$0.contains("/// MARK:") })

        let stripped = try await generate(sources: sources, keepDocumentation: false)
        // The builders emit `/// MARK:` comments of their own.
        let docLines = stripped.lines.filter { $0.contains("///") && !$0.contains("/// MARK:") }
        #expect(docLines.isEmpty)
    }

    /// Under `InternalImportsByDefault`, a public mock needs public imports of the modules its declaration names,
    /// and a public import that nothing public uses is a warning. A file joined into one output shares one access
    /// level per module, or the compiler warns about the conflicting ones.
    @Test
    func publicImportsFollowPublicMocks() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "CuckooPublicImports-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try "public import Foundation\n\npublic protocol PublicService {\n    func url() -> URL\n}\n"
            .write(to: directory.appending(path: "A.swift"), atomically: true, encoding: .utf8)
        try "import Dispatch\n\nprotocol InternalService {\n    func run()\n}\n"
            .write(to: directory.appending(path: "B.swift"), atomically: true, encoding: .utf8)
        let sources = [directory.appending(path: "*.swift").path(percentEncoded: false)]

        let separate = try await generateFiles(sources: sources, testableImports: ["Sources"], singleFileOutput: false)
        #expect(separate.count == 2)
        let publicFile = separate.first { $0.contains("PublicService") } ?? ""
        let internalFile = separate.first { $0.contains("InternalService") } ?? ""
        for line in ["public import Cuckoo", "public import Foundation", "@testable public import Sources"] {
            #expect(publicFile.contains("\n\(line)\n") || publicFile.hasPrefix("\(line)\n"), "\(line)")
        }
        #expect(!internalFile.contains("public import"))

        let joined = try await generateFiles(sources: sources, testableImports: ["Sources"], singleFileOutput: true)
        let importLines = Set(joined.joined().lines.filter { $0.hasPrefix("import ") || $0.contains(" import ") })
        #expect(importLines == [
            "public import Cuckoo", "public import Foundation", "import Dispatch", "@testable public import Sources",
        ])
    }

    private func generate(
        sources: [String],
        testableImports: [String]? = nil,
        exclude: [String]? = nil,
        keepDocumentation: Bool? = nil
    ) async throws -> String {
        try await generateFiles(
            sources: sources,
            testableImports: testableImports,
            exclude: exclude,
            keepDocumentation: keepDocumentation,
            singleFileOutput: true
        )
        .joinedByBlankLines()
    }

    private func generateFiles(
        sources: [String] = [],
        testableImports: [String]? = nil,
        exclude: [String]? = nil,
        keepDocumentation: Bool? = nil,
        singleFileOutput: Bool
    ) async throws -> [String] {
        let module = try Module(
            name: "Generated",
            output: nil,
            configurationPath: Path(Self.repositoryRoot.appending(path: "Cuckoofile.toml").path(percentEncoded: false)),
            dto: Module.DTO(
                imports: ["Foundation"],
                publicImports: nil,
                testableImports: testableImports,
                sources: .paths(sources),
                exclude: exclude,
                regex: nil,
                globalActors: nil,
                output: "unused.swift",
                filenameFormat: nil,
                options: Module.DTO.Options(
                    keepDocumentation: keepDocumentation,
                    protocolsOnly: nil,
                    mockPrefix: nil,
                    mockSuffix: nil,
                    defaultIsolation: nil
                ),
                xcodeproj: nil
            )
        )
        let files = try await Generator.generate(for: module, singleFileOutput: singleFileOutput, verbose: false)
        return files.map(\.contents)
    }
}
