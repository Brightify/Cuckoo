import Testing
import Cuckoo
@testable import CuckooMocks
@testable import CuckooTestSources

struct VerificationTest {
    @Test
    func testVerify() {
        let mock = MockTestedClass()
        stub(mock) { mock in
            when(mock.noReturn()).thenDoNothing()
        }
        
        mock.noReturn()
        
        verify(mock).noReturn()
    }

    @Test
    func verifyWithCallMatcher() {
        let mock = MockTestedClass()
        stub(mock) { mock in
            when(mock.noReturn()).thenDoNothing()
        }
        
        mock.noReturn()
        mock.noReturn()
        
        verify(mock, times(2)).noReturn()
    }

    @Test
    func verifyWithMultipleDifferentCalls() {
        let mock = MockTestedClass()
        stub(mock) { mock in
            when(mock.noReturn()).thenDoNothing()
            when(mock.count(characters: any())).thenReturn(1)
        }

        _ = mock.count(characters: "a")
        mock.noReturn()

        verify(mock).noReturn()
        verify(mock).count(characters: any())
    }

    @Test
    func verifyWithGenericReturn() {
        let mock = MockGenericMethodClass<String>()
        stub(mock) { mock in
            when(mock.genericReturn(any())).thenReturn("")
        }

        let _: String? = mock.genericReturn("Foo")

        verify(mock).genericReturn(equal(to: "Foo")).with(returnType: String?.self)
    }

    /// As in Cuckoo 2, a generic member's calls count whatever they returned: `with(returnType:)` only names the type.
    @Test
    func verifyCountsCallsWithAnyReturnType() {
        let mock = MockGenericMethodClass<String>()
        stub(mock) { mock in
            when(mock.genericReturn(any())).thenReturn("")
            when(mock.genericReturn(any())).thenReturn(1)
        }

        let _: String? = mock.genericReturn("Foo")
        let _: String? = mock.genericReturn("Foo")
        let _: Int? = mock.genericReturn("Foo")

        verify(mock, times(3)).genericReturn("Foo").with(returnType: String?.self)
        verify(mock, times(3)).genericReturn("Foo").with(returnType: Bool?.self)
        verifyNoMoreInteractions(mock)
    }
}
