import Testing
@testable import Cuckoo
@testable import CuckooMocks
@testable import CuckooTestSources

/// Cuckoo 2's API, which tests written for it still use.
struct Cuckoo2CompatibilityTest {
    @Test
    func generatedNames() {
        let mock = MockTestedProtocol()
        let manager: MockManager = mock.cuckoo_manager
        let stubbing: MockTestedProtocol.Stubbing = mock.getStubbingProxy()
        let _: MockTestedProtocol.Verification = mock.getVerificationProxy(times(1), sourceLocation: (#fileID, #filePath, #line, #column))
        let _: MockTestedProtocol.MocksType.Type = (any TestedProtocol).self

        when(stubbing.count(characters: anyString())).thenReturn(5)

        #expect(mock.count(characters: "a") == 5)
        #expect(MockTestedProtocol.cuckoo_hasSuperclass == false)
        #expect(MockTestedClass.cuckoo_hasSuperclass == true)
        let _: any HasMockManager = mock
        let _: any HasSuperclass.Type = MockTestedProtocol.self
        reset(mock)
        _ = manager
    }

    @Test
    func matchers() {
        let mock = MockTestedProtocol()
        stub(mock) { stub in
            when(stub.withClosure(anyClosure())).thenReturn(1)
            when(stub.withOptionalClosureAndReturn(anyString(), closure: anyOptionalThrowingClosure())).thenReturn(2)
            when(stub.withOptionalClosureAndReturn(anyString(), closure: isNil())).thenReturn(3)
            when(stub.readWriteProperty.set(anyInt())).thenDoNothing()
        }

        #expect(mock.withClosure { _ in 0 } == 1)
        #expect(mock.withOptionalClosureAndReturn("a", closure: { _ in }) == 2)
        #expect(mock.withOptionalClosureAndReturn("a", closure: nil) == 3)
        mock.readWriteProperty = 4

        #expect(hasLength(inRange: 1..<3).matches([1, 2, 3]))
        verify(mock).readWriteProperty.set(anyInt())
    }

    @Test
    func identityEqual() {
        let object = NonEquatableObject()
        #expect(equal(to: object).matches(object))
        #expect(!equal(to: object).matches(NonEquatableObject()))
    }

    @Test
    func matchableConformance() {
        let mock = MockTestedProtocol()
        stub(mock) { stub in
            when(stub.count(characters: Prefix("ab"))).thenReturn(9)
        }

        #expect(mock.count(characters: "abc") == 9)
        verify(mock).count(characters: Prefix("a"))
    }

    @Test
    func thenReturnInOrder() {
        let mock = MockTestedProtocol()
        stub(mock) { stub in
            when(stub.count(characters: any())).thenReturn(inOrder: [1, 2])
        }

        #expect(mock.count(characters: "") == 1)
        #expect(mock.count(characters: "") == 2)
        #expect(mock.count(characters: "") == 2)
    }

    @Test
    func verifyWithFileArguments() {
        let mock = MockTestedProtocol()
        stub(mock) { stub in
            when(stub.noReturn()).thenDoNothing()
        }
        mock.noReturn()

        let call: __DoNotUse<Void, Void> = verify(mock, times(1), file: #filePath, line: #line).noReturn()
        _ = call
        verifyNoMoreInteractions(mock, file: #filePath, line: #line)
    }

    @Test
    func registerDefaultValue() {
        DefaultValueRegistry.register(value: CompatibilityMarker(id: 1), forType: CompatibilityMarker.self)
        #expect(DefaultValueRegistry.defaultValue(for: CompatibilityMarker.self) == CompatibilityMarker(id: 1))
    }
}

private final class NonEquatableObject: Sendable {}

private struct CompatibilityMarker: Equatable, Sendable {
    let id: Int
}

/// A user's own `Matchable`, as Cuckoo 2's documentation taught.
private struct Prefix: Matchable {
    let prefix: String

    init(_ prefix: String) {
        self.prefix = prefix
    }

    var matcher: ParameterMatcher<String> {
        let prefix = prefix
        return ParameterMatcher { $0.hasPrefix(prefix) }
    }
}

// Exit tests need Swift 6.2.
#if (os(macOS) || os(Linux)) && compiler(>=6.2)
struct Cuckoo2FailOverrideTest {
    /// `MockManager.fail` takes every failure once assigned. It's global, so it runs in a child process, where no
    /// other test's failures reach it.
    @Test
    func failOverrideTakesFailures() async throws {
        let result = try #require(await #expect(processExitsWith: .success, observing: [\.standardOutputContent]) {
            MockManager.fail = { failure in
                print("custom failure:", failure.message)
            }
            _ = MockTestedProtocol().count(characters: "a")
        })
        #expect(String(decoding: result.standardOutputContent, as: UTF8.self).contains("custom failure: No stub for count(characters:)"))
    }
}
#endif
