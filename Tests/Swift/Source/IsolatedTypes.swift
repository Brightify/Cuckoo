import Foundation

/// A view model the MainActor stubs below capture, to show that their `then` closures run on the MainActor.
@MainActor
final class RecordingViewModel {
    var events: [String] = []
}

@MainActor
protocol MainActorService {
    var title: String { get set }

    func load(id: Int) -> String
    func refresh() async throws
}

@MainActor
class MainActorViewModel {
    var state = ""

    func select(index: Int) -> Bool {
        true
    }

    func reload() async {
    }

    nonisolated func label(for index: Int) -> String {
        "item \(index)"
    }
}

@globalActor
actor TestDatabaseActor {
    static let shared = TestDatabaseActor()
}

@TestDatabaseActor
protocol DatabaseStore {
    func save(_ value: String)
    func all() -> [String]
}

protocol CounterStore: Actor {
    var count: Int { get }

    func increment(by amount: Int) -> Int
    func fetch(id: Int) async throws -> String
}

protocol SendableService: Sendable {
    func value(for key: String) -> Int
    func load() async -> String
}

/// Not `Sendable`, so an actor mock must hand it to a `then` closure without capturing it.
#if compiler(>=6.1)
nonisolated final class Ledger {
    var entries: [String] = []
}
#else
final class Ledger {
    var entries: [String] = []
}
#endif

protocol LedgerStore: Actor {
    var ledger: Ledger { get set }

    func record(_ entry: String, in ledger: Ledger) -> Int
    func archive(_ ledger: Ledger) async -> Int
    subscript(ledger: Ledger) -> String { get }
}

actor RealLedgerStore: LedgerStore {
    var ledger = Ledger()

    func record(_ entry: String, in ledger: Ledger) -> Int {
        ledger.entries.append(entry)
        return ledger.entries.count
    }

    func archive(_ ledger: Ledger) async -> Int {
        ledger.entries.count
    }

    subscript(ledger: Ledger) -> String {
        ledger.entries.joined(separator: ", ")
    }
}

/// Protocols that state no isolation of their own and take their parents': Swift isolates their requirements as
/// their parents', and so do the mocks.
protocol MainActorDetailService: MainActorService {
    func detail(id: Int) -> String
}

protocol DatabaseArchive: DatabaseStore {
    func archive() -> Int
}

protocol LimitedCounterStore: CounterStore {
    func reset() -> Int
}

protocol SendableCache: SendableService {
    func store(_ value: Int, for key: String)
}
