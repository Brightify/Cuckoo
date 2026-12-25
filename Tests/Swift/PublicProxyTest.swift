import XCTest
import Cuckoo
import CuckooMocks

final class PublicProxyTest: XCTestCase {
    // A separate client should be able to use both proxies without @testable import.
    func testPublicProtocolMembers() {
        let mock = MockPublicoProtocolo<String>(hola: "hola")
        stub(mock) { proxy in
            when(proxy.stringoStar.get).thenReturn("value")
            when(proxy.internalMethod()).thenDoNothing()
        }

        XCTAssertEqual(mock.stringoStar, "value")
        mock.internalMethod()

        verify(mock).stringoStar.get()
        verify(mock).internalMethod()
    }
}
