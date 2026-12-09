import Testing
@testable import Cuckoo
@testable import CuckooMocks
@testable import CuckooTestSources

/// Collects the failures reported in its scope, so a test can check them without failing.
private final class FailureLog: Sendable {
    private let messages = Locked<[String]>([])

    var all: [String] {
        messages.withLock { $0 }
    }

    var handler: @Sendable (ReportedFailure) -> Void {
        { failure in self.messages.withLock { $0.append(failure.message) } }
    }
}

struct UnstubbedCallTests {
    @Test
    func recordsAnIssueAndReturnsTheDefaultValue() {
        let mock = MockTestedProtocol()

        withKnownIssue {
            #expect(mock.count(characters: "a") == 0)
        } matching: { issue in
            // The call happens inside the mock, so the issue points at the test rather than into Cuckoo.
            issue.comments.map(\.rawValue).first?.hasPrefix("No stub for count(characters:) with (\"a\")") == true
                && issue.sourceLocation?.fileName == "ConfigurationTest.swift"
        }
    }

    @Test
    func returnsEmptyValuesForOptionalsAndCollections() {
        let log = FailureLog()
        let mock = MockTestedProtocol()

        CuckooConfiguration.$current.withValue(CuckooConfiguration(failureHandler: log.handler)) {
            #expect(mock.optionalProperty == nil)
            #expect(mock.genericReturn().isEmpty)
            #expect(mock.readOnlyProperty == "")
        }
        #expect(log.all.count == 3)
    }

    @Test
    func factoriesGiveTuplesAndNonSendableClassesADefault() {
        let log = FailureLog()
        let mock = MockDefaultValueSource()
        var configuration = CuckooConfiguration(failureHandler: log.handler)
        configuration.defaultValues.register(forType: (Int, String).self) { (7, "seven") }
        configuration.defaultValues.register(forType: Canvas.self) { Canvas() }

        CuckooConfiguration.$current.withValue(configuration) {
            #expect(mock.pair() == (7, "seven"))
            let first = mock.canvas()
            first.strokes.append("line")
            // Each call gets a new value, so one test's changes don't leak into the next call.
            #expect(mock.canvas().strokes.isEmpty)
        }
        #expect(log.all.count == 3)
    }

    @Test
    func unstubbedTuplesGetEachElementsDefault() async {
        let log = FailureLog()
        let mock = MockDefaultValueSource()

        await CuckooConfiguration.$current.withValue(CuckooConfiguration(failureHandler: log.handler)) {
            #expect(mock.pair() == (0, ""))
            let labeled = mock.labeledPair
            #expect(labeled.count == 0 && labeled.name == nil)
            let triple = await mock.triple()
            #expect(triple.0 == 0 && triple.1.isEmpty && !triple.2)
            let generic = mock.generic(Canvas.self)
            #expect(generic.0 == nil && generic.1 == 0)
        }
        #expect(log.all.count == 4)

        // The generated `Stub` class defaults them the same way.
        let stub = DefaultValueSourceStub()
        #expect(stub.pair() == (0, ""))
        #expect(stub.labeledPair.count == 0 && stub.labeledPair.name == nil)
    }

    @Test
    func asyncThrowingMembersThrowUnstubbedCall() async {
        let log = FailureLog()
        let mock = MockTestedClass()

        await CuckooConfiguration.$current.withValue(CuckooConfiguration(failureHandler: log.handler)) {
            await #expect(throws: CuckooError.unstubbedCall(method: "withAsyncThrows() async throws -> Int")) {
                try await mock.withAsyncThrows()
            }
        }
        #expect(log.all.count == 1)
    }

    @Test
    func throwingMembersThrowUnstubbedCall() {
        let log = FailureLog()
        let mock = MockTestedProtocol()

        CuckooConfiguration.$current.withValue(CuckooConfiguration(failureHandler: log.handler)) {
            #expect(throws: CuckooError.unstubbedCall(method: "withThrows() throws -> Int")) {
                try mock.withThrows()
            }
        }
        #expect(log.all.count == 1)
    }

    @Test
    func anUnfinishedStubIsReportedNotCrashed() {
        let log = FailureLog()
        let mock = MockTestedProtocol()
        stub(mock) { stub in
            _ = when(stub.count(characters: "a"))
        }

        CuckooConfiguration.$current.withValue(CuckooConfiguration(failureHandler: log.handler)) {
            #expect(mock.count(characters: "a") == 0)
        }
        #expect(log.all.first?.hasPrefix("The stub that matches count(characters:) with (\"a\") has no answer.") == true)
    }

    @Test
    func anOlderStubAnswersPastAnUnfinishedOne() {
        let log = FailureLog()
        let mock = MockTestedProtocol()
        stub(mock) { stub in
            when(stub.count(characters: any())).thenReturn(1)
            _ = when(stub.count(characters: "a"))
        }

        CuckooConfiguration.$current.withValue(CuckooConfiguration(failureHandler: log.handler)) {
            #expect(mock.count(characters: "a") == 1)
        }
        #expect(log.all.isEmpty)
    }

    @Test
    func stubsWinOverDefaults() {
        let log = FailureLog()
        let mock = MockTestedProtocol()
        stub(mock) { stub in
            when(stub.count(characters: "a")).thenReturn(7)
        }

        CuckooConfiguration.$current.withValue(CuckooConfiguration(failureHandler: log.handler)) {
            #expect(mock.count(characters: "a") == 7)
            #expect(log.all.isEmpty)
            #expect(mock.count(characters: "b") == 0)
            #expect(log.all.count == 1)
        }
    }
}

private let fortyTwo: DefaultValues = {
    var values = DefaultValues()
    values.register(value: 42)
    values.register(value: "forty-two")
    return values
}()

// The `.cuckoo()` trait needs Swift 6.1.
#if compiler(>=6.1)
@Suite(.cuckoo(defaultValues: fortyTwo))
struct CuckooTraitTests {
    @Test
    func suiteDefaultValuesApplyToItsTests() {
        let log = FailureLog()
        let mock = MockTestedProtocol()

        withTraitConfiguration(failureHandler: log.handler) {
            #expect(mock.count(characters: "a") == 42)
            #expect(mock.readOnlyProperty == "forty-two")
            // The registry still answers types the trait doesn't cover.
            #expect(mock.optionalProperty == nil)
        }
        #expect(log.all.count == 3)
        #expect(log.all.allSatisfy { $0.hasPrefix("No stub for ") })
    }

    @Test(.cuckoo(defaultValues: DefaultValues()))
    func testTraitOverridesTheSuite() {
        let log = FailureLog()
        let mock = MockTestedProtocol()

        withTraitConfiguration(failureHandler: log.handler) {
            #expect(mock.count(characters: "a") == 0)
        }
        #expect(log.all.count == 1)
    }

    /// A detached task doesn't see the trait. The mock keeps the default values of the scope it was created in.
    @Test
    func aDetachedTaskGetsTheDefaultsTheMockWasCreatedWith() async {
        let log = FailureLog()
        let mock = MockTestedProtocol()

        let count = await Task.detached {
            CuckooConfiguration.$current.withValue(CuckooConfiguration(failureHandler: log.handler)) {
                mock.count(characters: "a")
            }
        }.value
        #expect(count == 42)
        #expect(log.all.count == 1)
    }

    /// The generated `…Stub` returns default values too, so as a default implementation it gets the mock's, sync
    /// and async, as an unstubbed call does.
    @Test
    func aDefaultImplementationGetsTheDefaultsTheMockWasCreatedWith() async {
        let mock = MockTestedProtocol()
        mock.enableDefaultImplementation(TestedProtocolStub())

        let (count, asyncCount) = await Task.detached {
            (mock.count(characters: "a"), await mock.asyncProperty)
        }.value
        #expect(count == 42)
        #expect(asyncCount == 42)
    }

    /// Runs `body` with the configuration the traits set, plus `failureHandler`, so the unstubbed calls these tests
    /// make on purpose don't fail them.
    private func withTraitConfiguration(failureHandler: @escaping @Sendable (ReportedFailure) -> Void, _ body: () -> Void) {
        var configuration = CuckooConfiguration.current
        configuration.failureHandler = failureHandler
        CuckooConfiguration.$current.withValue(configuration, operation: body)
    }

    @Test
    func failureHandlerTakesFailuresInsteadOfTheFramework() {
        let log = FailureLog()
        let mock = MockTestedProtocol()

        CuckooConfiguration.$current.withValue(CuckooConfiguration(failureHandler: log.handler)) {
            _ = mock.count(characters: "a")
            verify(mock, times(2)).count(characters: "a")
        }
        #expect(log.all.count == 2)
        #expect(log.all.last == "Wanted 2 times but invoked 1 time.\nCalls to count(characters:):\n  1. count(\"a\") matches")
    }
}
#endif

struct FailuresOutsideTheTestTaskTests {
    /// A detached task has no current test, so a failure there would go to XCTest, which ignores it under Swift
    /// Testing. The mock remembers the Swift Testing test it was created in, and the failure goes to Swift Testing
    /// at that test's location, which fails the run.
    @Test
    func failureFromADetachedTaskGoesToSwiftTestingAtTheCreatingTest() async throws {
        let mock = MockTestedProtocol()
        let creatingTest = mock.cuckoo_manager.creatingTest

        let location = await Task.detached {
            swiftTestingIssueLocation(for: nil, creatingTest: creatingTest)
        }.value

        let testLocation = try #require(Test.current?.sourceLocation)
        #expect(location == testLocation)
    }

    @Test
    func failureWithALocationKeepsIt() async throws {
        let mock = MockTestedProtocol()
        let creatingTest = mock.cuckoo_manager.creatingTest

        let location = await Task.detached {
            swiftTestingIssueLocation(for: ("Module/File.swift", "/path/File.swift", 12, 3), creatingTest: creatingTest)
        }.value

        #expect(location?.fileID == "Module/File.swift")
        #expect(location?.line == 12)
    }

    /// Each way a mock fails passes on the test that created it, which a failure from a task outside the test
    /// needs to reach Swift Testing.
    @Test
    func everyFailurePathPassesTheCreatingTest() throws {
        let testLocation = try #require(Test.current?.sourceLocation)
        let mock = MockTestedProtocol()
        stub(mock) { stub in
            when(stub.noReturn()).thenDoNothing()
        }
        let unfinished = MockTestedProtocol()
        stub(unfinished) { stub in
            _ = when(stub.count(characters: "a"))
        }
        mock.noReturn()
        mock.noReturn()

        let failures = Locked<[ReportedFailure]>([])
        var configuration = CuckooConfiguration.current
        configuration.failureHandler = { failure in failures.withLock { $0.append(failure) } }
        CuckooConfiguration.$current.withValue(configuration) {
            _ = mock.count(characters: "unstubbed")
            _ = unfinished.count(characters: "a")
            verify(mock, times(3)).noReturn()
            verifyNoMoreInteractions(mock)
            inOrder {
                verify(mock).count(characters: "unstubbed")
                verify(mock, times(2)).noReturn()
            }
            inOrder(strict: true) {
                verify(mock, times(2)).noReturn()
                verify(unfinished).count(characters: "a")
            }
        }

        let reported = failures.withLock { $0 }
        #expect(reported.count == 6, "\(reported.map(\.message))")
        for failure in reported {
            #expect(failure.creatingTest?.sourceLocation == testLocation, "\(failure.message)")
        }
    }

    @Test
    func failureOfAMockCreatedOutsideATestGoesToXCTest() async {
        let location = await Task.detached {
            let creatingTest = MockTestedProtocol().cuckoo_manager.creatingTest
            return swiftTestingIssueLocation(for: nil, creatingTest: creatingTest)
        }.value

        #expect(location == nil)
    }
}
