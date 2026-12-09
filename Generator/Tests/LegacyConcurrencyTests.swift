import Testing
@testable import CuckooGenerator

/// The mocks for compilers before Swift 6.2, which have neither `nonisolated(nonsending)` nor `nonisolated` types and
/// conformances. The legacy CI legs compile them; these pin which syntax they leave out.
@Suite
struct LegacyConcurrencyTests {
    private static let source = """
        protocol Loader {
            func load() async -> Int
            func save(_ value: Int)
        }

        class Store {
            func fetch() async throws -> String { "" }
        }
        """

    @Test
    func swift62MocksSpellOutTheirIsolation() async throws {
        let output = try await generateMocks(source: Self.source)
        #expect(output.contains("nonisolated(nonsending)"))
        #expect(output.contains("nonisolated Cuckoo.ProtocolMock"))
        #expect(output.contains("nonisolated final class MockLoader"))
    }

    @Test
    func olderCompilersGetNeitherNonsendingNorNonisolatedTypes() async throws {
        let output = try await GeneratorHelper.$legacyConcurrency.withValue(true) {
            try await generateMocks(source: Self.source)
        }
        #expect(output.contains("class MockLoader"))
        #expect(output.contains("class MockStore"))
        #expect(!output.contains("nonisolated(nonsending)"))
        #expect(!output.contains("nonisolated Cuckoo."))
        #expect(!output.contains("nonisolated final class"))
        #expect(!output.contains("nonisolated struct"))
    }

    @Test(arguments: [
        ("6.0", true), ("6.1", true), ("6.1.2", true), ("6.2", false), ("6.3", false), ("7", false), ("5.10", true),
    ])
    func swiftVersionChoosesTheForm(version: String, isLegacy: Bool) throws {
        #expect(try GenerateCommand.isLegacyConcurrency(swiftVersion: version, environment: [:]) == (isLegacy || !Self.parsesSwift62))
    }

    @Test
    func theEnvironmentAsksForOlderCompilers() throws {
        #expect(try GenerateCommand.isLegacyConcurrency(swiftVersion: nil, environment: ["CUCKOO_LEGACY_CONCURRENCY": "1"]))
        #expect(try GenerateCommand.isLegacyConcurrency(swiftVersion: "6.2", environment: ["CUCKOO_LEGACY_CONCURRENCY": "1"]) == !Self.parsesSwift62)
    }

    @Test
    func aMalformedVersionIsRejected() {
        #expect(throws: (any Error).self) {
            try GenerateCommand.isLegacyConcurrency(swiftVersion: "six", environment: [:])
        }
    }

    /// A generator built with swift-syntax before 602 always writes the older form.
    private static var parsesSwift62: Bool {
        #if canImport(SwiftSyntax602)
        true
        #else
        false
        #endif
    }
}
