// `TestScoping`, which the trait needs to set each test up, is Swift 6.1's. Before it, set a configuration with
// `CuckooConfiguration.$current.withValue(…)` and static stubs with `withStaticStubs { }`.
#if canImport(Testing) && compiler(>=6.1)
public import Testing

/// Applies a `CuckooConfiguration` to a Swift Testing test, or to every test in a suite, and gives each test
/// (each case of a parameterized one) its own registry for static members' stubs, `StaticStubs`.
public struct CuckooTrait: TestTrait, SuiteTrait, TestScoping {
    fileprivate let configure: @Sendable (inout CuckooConfiguration) -> Void

    /// `true`: on a suite, the trait applies to every test in it and in its nested suites.
    public var isRecursive: Bool {
        true
    }

#if compiler(>=6.2)
    /// Runs `function` with the trait's configuration and a fresh ``StaticStubs`` registry.
    public func provideScope(
        for test: Test,
        testCase: Test.Case?,
        performing function: @Sendable @concurrent () async throws -> Void
    ) async throws {
        var configuration = CuckooConfiguration.current
        configure(&configuration)
        try await CuckooConfiguration.$current.withValue(configuration) {
            try await StaticStubs.$current.withValue(StaticStubs()) {
                try await function()
            }
        }
    }
#else
    /// Runs `function` with the trait's configuration and a fresh ``StaticStubs`` registry.
    public func provideScope(
        for test: Test,
        testCase: Test.Case?,
        performing function: @Sendable () async throws -> Void
    ) async throws {
        var configuration = CuckooConfiguration.current
        configure(&configuration)
        try await CuckooConfiguration.$current.withValue(configuration) {
            try await StaticStubs.$current.withValue(StaticStubs()) {
                try await function()
            }
        }
    }
#endif
}

extension Trait where Self == CuckooTrait {
    /// Configures the mocks used by a test or suite. `defaultValues` left `nil` keeps the enclosing ones.
    ///
    ///     @Suite(.cuckoo(defaultValues: values))
    public static func cuckoo(defaultValues: DefaultValues? = nil) -> Self {
        CuckooTrait { configuration in
            if let defaultValues {
                configuration.defaultValues = defaultValues
            }
        }
    }
}
#endif
