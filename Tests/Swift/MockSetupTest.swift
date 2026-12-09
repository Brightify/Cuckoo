import Testing
@testable import Cuckoo
@testable import CuckooMocks
@testable import CuckooTestSources

/// Enabling the superclass spy or a default implementation, and how a failed `verify` leaves its calls.
struct MockSetupTest {
    /// Before its first stub or call, a mock's default implementation can be replaced.
    @Test
    func replacingTheDefaultImplementationBeforeTheFirstCallIsAllowed() {
        let mock = MockTestedProtocol()
        mock.enableDefaultImplementation(TestedProtocolStub())

        let failure = TestUtils.catchCuckooFail {
            mock.enableDefaultImplementation(TestedProtocolStub())
        }

        #expect(failure == nil)
        #expect(mock.count(characters: "b") == 0)
    }

    /// As in Cuckoo 2, stubs may come before the spy: only recorded calls close the setup.
    @Test
    func superclassSpyAfterAStubIsAllowed() {
        let mock = MockTestedClass()
        stub(mock) { stub in
            when(stub.count(characters: "a")).thenReturn(42)
        }
        mock.enableSuperclassSpy()

        #expect(mock.count(characters: "a") == 42)
        #expect(mock.count(characters: "abc") == 3)
    }

    /// `reset` clears the recorded calls, so the spy can be enabled again afterwards, as in Cuckoo 2.
    @Test
    func superclassSpyAfterResetIsAllowed() {
        let mock = MockTestedClass()
        stub(mock) { stub in
            when(stub.count(characters: any())).thenReturn(42)
        }
        _ = mock.count(characters: "a")
        reset(mock)
        mock.enableSuperclassSpy()

        #expect(mock.count(characters: "abc") == 3)
    }

    /// `clearInvocations` clears the recorded calls too, so the default implementation can be enabled afterwards.
    @Test
    func defaultImplementationAfterClearInvocationsIsAllowed() {
        let mock = MockTestedProtocol()
        stub(mock) { stub in
            when(stub.count(characters: any())).thenReturn(42)
        }
        _ = mock.count(characters: "a")
        clearInvocations(mock)
        clearStubs(mock)
        mock.enableDefaultImplementation(TestedProtocolStub())

        #expect(mock.count(characters: "b") == 0)
    }

    /// As in Cuckoo 2, `createMock` takes protocol mocks too, also through a `Mocked` type.
    @Test
    func createMockOfAProtocolMock() {
        let mock = createMock(for: TestedProtocolMocked.self) { _, stub in
            when(stub.count(characters: any())).thenReturn(7)
            return MockTestedProtocol()
        }

        #expect(mock.count(characters: "a") == 7)
    }

    @Test
    func superclassSpyOnAProtocolMockIsAFailureNotACrash() {
        // `ClassMock` alone has `enableSuperclassSpy()`: a call on the manager, or `createMock`'s builder, reaches this.
        let mock = MockTestedProtocol()
        let failure = TestUtils.catchCuckooFail {
            mock.cuckoo_manager.enableSuperclassSpy()
        }

        #expect(failure?.hasPrefix("A protocol mock has no superclass to spy on.") == true)
        // The spy wasn't enabled, so the call is unstubbed rather than a crash.
        let unstubbed = TestUtils.catchCuckooFail {
            _ = mock.count(characters: "a")
        }
        #expect(unstubbed?.hasPrefix("No stub for count(characters:)") == true)
    }

    @Test
    func aFailedVerifyLeavesItsCallsUnverified() {
        let mock = MockTestedProtocol()
        stub(mock) { stub in
            when(stub.noReturn()).thenDoNothing()
        }
        mock.noReturn()

        let failures = Locked<[String]>([])
        let collect = CuckooConfiguration(failureHandler: { failure in failures.withLock { $0.append(failure.message) } })
        CuckooConfiguration.$current.withValue(collect) {
            verify(mock, times(2)).noReturn()
            verifyNoMoreInteractions(mock)
        }

        let messages = failures.withLock { $0 }
        #expect(messages.count == 2)
        #expect(messages.first?.hasPrefix("Wanted 2 times but invoked 1 time.") == true)
        #expect(messages.last?.hasPrefix("No more interactions wanted but some found:") == true)
    }

    @Test
    func aPassingVerifyMarksItsCallsVerified() {
        let mock = MockTestedProtocol()
        stub(mock) { stub in
            when(stub.noReturn()).thenDoNothing()
        }
        mock.noReturn()

        verify(mock).noReturn()
        verifyNoMoreInteractions(mock)
    }
}

private enum TestedProtocolMocked: Mocked {
    typealias MockType = MockTestedProtocol
}
