import Cuckoo
import Foundation

// Shapes from the final review of the generator, one section per finding.

// A module type as a `Set` element or a dictionary key. With a default isolation its `Hashable` conformance is
// isolated to the default actor, so the stubbing proxy stubs on that actor.
struct ReviewItem: Hashable {
    var id = 0
}

protocol ReviewCatalog {
    func all() -> Set<ReviewItem>
    func counts(_ items: [ReviewItem: Int]) -> Int
    var tags: Set<ReviewItem> { get }
}

class ReviewStore {
    init() {}
    func items() -> Set<ReviewItem> { [] }
}

func useReviewCatalog() {
    let mock = MockReviewCatalog()
    stub(mock) { stub in
        when(stub.all()).thenReturn([ReviewItem()])
        when(stub.tags.get).thenReturn([])
    }
    _ = mock.all()
    verify(mock).all()
}

// A `rethrows` requirement of a protocol with associated types, and a generic one whose closure takes an `inout`
// associated type: the type eraser can't forward either to a default implementation, so they record a failure
// saying to stub them instead. They're still mocked.
protocol ReviewVisiting {
    associatedtype Element
    func each(_ body: (Element) throws -> Void) rethrows
    func update<R>(_ body: (inout Element) throws -> R) rethrows -> R
}

func useReviewVisiting() {
    let mock = MockReviewVisiting<Int>()
    stub(mock) { stub in
        when(stub.each(any())).thenDoNothing()
    }
    mock.each { _ in }
    verify(mock).each(any())
}

// A generic class naming itself without its arguments, as Swift allows inside it: the mock is another class, so it
// writes `ReviewBox<T, U>`, nested types and a nested class included.
class ReviewBox<T: Hashable, U> {
    struct Entry {
        var key: T
    }

    init() {}
    func merged(with other: ReviewBox) -> ReviewBox { self }
    func entries() -> [ReviewBox.Entry] { [] }
    func mapped<V: Hashable>(_ transform: (T) -> V) -> ReviewBox<V, U>? { nil }

    class Child {
        init() {}
        func parent() -> ReviewBox? { nil }
    }
}

// A property's type is read from its initializer: a literal, a cast, or a call naming a type, of the sources or of
// another module. A call that may not make the type it names, a failable initializer or an enum case, or a generic
// type without arguments, is left unmocked with a warning.
enum ReviewKind: Int {
    case one = 1
}

enum ReviewShape {
    case Circle(Int)
}

struct ReviewWrapper {
    init?(text: String) {}
}

struct ReviewRetries {
    init(_ count: Int) {}
}

enum ReviewOuter {
    struct Inner {}
}

struct ReviewGenericBox<T> {}

class ReviewGuesses {
    init() {}
    var kind = ReviewKind(rawValue: 1)
    var wrapper = ReviewWrapper(text: "x")
    var task = Task { 1 }
    var shape = ReviewShape.Circle(3)
    var numbers: Array = [1, 2]
    var count = 0
    var retries = ReviewRetries(3)
    var inner = ReviewOuter.Inner()
    var box = ReviewGenericBox<Int>()
    var date = Date()
    var identifier = UUID()
    var file = URL(fileURLWithPath: "/tmp")
    var names = [String]()
    var counts = [String: Int]()
}

// Two parents requiring one property or subscript with different accessors: the mock's is settable and has the
// fewer effects, so it conforms to both: an untyped `throws` and a typed one give the typed one.
protocol ReviewReading {
    var value: Int { get }
    var status: String { get async }
    var cached: Int { get throws }
    subscript(index: Int) -> Int { get }
    subscript(key: String) -> Int { get throws }
}

protocol ReviewWriting {
    var value: Int { get set }
    var status: String { get }
    var cached: Int { get throws(ReviewLoadError) }
    subscript(index: Int) -> Int { get set }
    subscript(key: String) -> Int { get throws(ReviewLoadError) }
}


protocol ReviewReadWriting: ReviewReading, ReviewWriting {}

func useReviewReadWriting() {
    let mock = MockReviewReadWriting()
    stub(mock) { stub in
        when(stub.value.set(any())).thenDoNothing()
    }
    mock.value = 1
    verify(mock).value.set(1)
}

// A class conforming to an error protocol is nonisolated with a default isolation, as Swift makes it.
class ReviewFailure: Error, @unchecked Sendable {
    init() {}
    func describe() -> String { "" }
}

class ReviewLocalizedFailure: LocalizedError, @unchecked Sendable {
    init() {}
    func describe() -> String { "" }
}

// A public subclass of a class whose mock is internal, because a member names an internal type, gets an internal
// mock too: it inherits that member.
struct ReviewInternalThing {}

open class ReviewOpenBase {
    public init() {}
    func use(_ thing: ReviewInternalThing) {}
}

public class ReviewPublicSub: ReviewOpenBase {
    public override init() {
        super.init()
    }
}

// A `nonisolated(unsafe)` stored property is the class's own storage: the mock leaves it alone.
@MainActor
class ReviewCounter {
    init() {}
    nonisolated(unsafe) var hits = 0
    func count() -> Int { 0 }
}

// A class's explicit `nonisolated init`: with a default isolation, the mock and stub override it as nonisolated,
// since the one they'd inherit takes the default actor, and its other designated initializers too, which an override
// would otherwise stop them inheriting. A convenience initializer is inherited.
class ReviewPlainMaker {
    nonisolated init() {}
    nonisolated init(seed: Int) throws {}
    init(name: String) {}
    nonisolated convenience init(other: Int) { self.init() }
    func make() -> Int { 0 }
}

// A subclass declaring a designated initializer has only its own, so only those are overridden.
class ReviewBaseMaker {
    nonisolated init() {}
    init(name: String) {}
}

class ReviewSubMaker: ReviewBaseMaker {
    nonisolated override init() { super.init() }
    init(count: Int) { super.init(name: "") }
}

class ReviewAsyncMaker {
    nonisolated init() async {}
    func make() -> Int { 0 }
}

// A child restating a parent's requirement with the type the parent fixes its associated type to is one
// requirement, not two.
protocol ReviewRepository {
    associatedtype Item
    func all() -> [Item]
}

protocol ReviewUserRepository: ReviewRepository where Item == String {}

protocol ReviewNamedUserRepository: ReviewUserRepository {
    func all() -> [String]
}

#if canImport(ObjectiveC)
// A C function pointer is a value, not a closure the call owns: the mock records it as it is.
@objc protocol ReviewCallbacks {
    func register(_ callback: @convention(c) (Int32) -> Int32)
}
#endif

// An associated type constrained through `Self` would make the mock's generic parameter name the mock itself:
// the protocol isn't mocked, with a warning. A plain recursive constraint is.
protocol ReviewTree {
    associatedtype Node: ReviewTree where Node.Node == Self
    func children() -> [Node]
}

protocol ReviewChain {
    associatedtype Next: ReviewChain
    func next() -> Next?
}

// Keyword argument labels: a call escapes only `inout`; escaping `var` or `let` warns.
class ReviewLabels {
    init() {}
    func labelled(`inout`: Int, `var` value: Int, `let` other: Int) {}
}

// With a default isolation, a generic async rethrowing member and an async member with a typed throw, of a protocol
// with associated types, aren't forwarded to a default implementation: the eraser would send their arguments
// across isolations. They're still mocked.
enum ReviewLoadError: Error {
    case missing
}

protocol ReviewLoading {
    associatedtype Value
    func load() async throws(ReviewLoadError) -> Value
    func mapped<U>(_ transform: (Value) async throws -> U) async rethrows -> [U]
}
