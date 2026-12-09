/// Creates a mock and stubs it before its initializer runs, which a mock of a class whose initializer calls its own
/// members needs.
///
/// - Parameters:
///   - mockType: The generated mock's type.
///   - configuration: Receives a ``MockBuilder`` and the stubbing proxy, and returns the new mock, which picks up
///     the stubs made here. Only mocks of `mockType` created while it runs share them: other mocks it creates, such
///     as the new mock's arguments, and mocks a task it starts creates after it returns, are separate.
public func createMock<MOCK: Mock>(
    _ mockType: MOCK.Type,
    configuration: (MockBuilder, MOCK.Stubbing) -> MOCK
) -> MOCK {
    let manager = MockManager(hasParent: MOCK.cuckoo_hasSuperclass)

    let builder = MockBuilder(manager: manager)
    let stubbing = MOCK.Stubbing(manager: manager)
    let preconfigured = MockManager.Preconfigured(manager: manager, mockType: ObjectIdentifier(MOCK.self))
    defer { preconfigured.isOpen.withLock { $0 = false } }
    return MockManager.$preconfigured.withValue(preconfigured) {
        configuration(builder, stubbing)
    }
}

/// Creates the mock of `mockedType`, which names its mock through ``Mocked``, as ``createMock(_:configuration:)``
/// does.
public func createMock<MOCKED: Mocked>(
    for mockedType: MOCKED.Type,
    configuration: (MockBuilder, MOCKED.MockType.Stubbing) -> MOCKED.MockType
) -> MOCKED.MockType {
    createMock(MOCKED.MockType.self, configuration: configuration)
}

/// A type that names its generated mock, for ``createMock(for:configuration:)``.
public protocol Mocked {
    /// The generated mock of this type.
    associatedtype MockType: Mock
}
