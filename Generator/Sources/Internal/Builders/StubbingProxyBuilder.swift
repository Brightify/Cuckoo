import SwiftSyntax

/// Builds `__StubbingProxy_<Type>` and `__StaticStubbingProxy_<Type>`, the types `stub(_:block:)` hands its block,
/// whose members return the stubs of the mock's members.
///
/// Like ``NopImplStubBuilder``, each member is parsed as it's built, and `GeneratorHelper.format` lays the file out.
enum StubbingProxyBuilder {
    /// - Parameter isStatic: whether the proxy is for the mock type's static members (`stub(MockX.self)`), or its
    ///   instance members.
    static func build(_ container: any ContainerToken, isStatic: Bool) throws -> String {
        let name = container.derivedName(isStatic ? "__StaticStubbingProxy_" : "__StubbingProxy_")
        let mockName = container.mockName
        let access = container.accessibility.spaced
        var members = MemberList()

        try members.append("private let cuckoo_manager: Cuckoo.MockManager", of: name)
        members.separate()
        try members.append(lines([
            "\(access)init(manager: Cuckoo.MockManager) {",
            "    self.cuckoo_manager = manager",
            "}",
        ]), of: name)
        for property in container.mockedProperties where property.isStatic == isStatic {
            try members.append(property, source: source(of: property, mockName: mockName, access: GeneratorHelper.proxyAccess(of: property, in: container)), of: "\(container.name).\(property.name)")
        }
        let methods = container.mockedMethods.filter { $0.isStatic == isStatic }
        // An async method with a sync overload of the same signature would make `when(stub.load())` ambiguous: the
        // two members differ only in the stub they return. `stub.load()` is the sync one, and the async one is a
        // member of `stub.async`, which a synchronous block can name. Where a mocked member has taken that name, the
        // async one's member is `async` instead, so a call picks one as Swift picks a call's overload.
        let overloads = GeneratorHelper.asyncOverloads(among: methods)
        let hasNamespace = GeneratorHelper.canDeclareAsyncNamespace(in: container, isStatic: isStatic)
        var asyncOverloads: [Method] = []
        for (index, method) in methods.enumerated() {
            let isOverload = overloads.contains(index)
            if isOverload, hasNamespace {
                asyncOverloads.append(method)
                continue
            }
            try members.append(method, source: source(of: method, mockName: mockName, access: GeneratorHelper.proxyAccess(of: method, in: container), isAsync: isOverload), of: "\(container.name).\(method.name)")
        }
        if !asyncOverloads.isEmpty {
            var overloads = MemberList()
            try overloads.append("fileprivate let cuckoo_manager: Cuckoo.MockManager", of: name)
            for method in asyncOverloads {
                try overloads.append(method, source: source(of: method, mockName: mockName, access: GeneratorHelper.proxyAccess(of: method, in: container), isAsync: false), of: "\(container.name).\(method.name)")
            }
            let namespace = "\(access)\(GeneratorHelper.nonisolatedTypeModifier)struct \(GeneratorHelper.asyncNamespaceType) {\n}"
            guard var namespaceDeclaration = try Fragment.declaration(namespace, of: name).as(StructDeclSyntax.self) else {
                throw FragmentError.unparsable(declaration: name, source: namespace)
            }
            namespaceDeclaration.memberBlock.members = overloads.list
            members.separate()
            try members.append(lines([
                "/// The async overloads of the methods that have a sync one too, for a synchronous block.",
                "\(access)var async: \(GeneratorHelper.asyncNamespaceType) {",
                "    return .init(cuckoo_manager: cuckoo_manager)",
                "}",
            ]), of: name)
            members.separate()
            try members.append(namespaceDeclaration.description, of: name)
        }
        let subscripts = container.mockedSubscripts.filter { $0.isStatic == isStatic }
        for (index, subscriptDeclaration) in subscripts.enumerated() {
            let declaration = "\(container.name)[]"
            let (accessor, type) = sources(of: subscriptDeclaration, number: index + 1, mockName: mockName, access: GeneratorHelper.proxyAccess(of: subscriptDeclaration, in: container))
            if subscriptDeclaration.hasCompilationCondition {
                try members.append(subscriptDeclaration, source: lines([accessor, "", type]), of: declaration)
            } else {
                try members.append(subscriptDeclaration, source: accessor, of: declaration)
                members.separate()
                try members.append(type, of: declaration)
            }
        }

        let header = "\(access)\(GeneratorHelper.nonisolatedTypeModifier)struct \(name): Cuckoo.StubbingProxy {\n}"
        guard var structDeclaration = try Fragment.declaration(header, of: name).as(StructDeclSyntax.self) else {
            throw FragmentError.unparsable(declaration: name, source: header)
        }
        structDeclaration.memberBlock.members = members.list
        return structDeclaration.description
    }

    private static func source(of property: Variable, mockName: String, access memberAccess: Accessibility) -> String {
        var source = property.repeatedAttributes.map(\.description)
        let arguments = GeneratorHelper.genericSafeType(from: property.stubGenericArguments)
        source.append(contentsOf: isolation(property.stubIsolation))
        source.append("\(memberAccess.spaced)var \(property.name): Cuckoo.\(property.stubType)<\(mockName), \(arguments)> {")
        source.append("    return .init(manager: cuckoo_manager, name: \(Fragment.literal(property.name)))")
        source.append("}")
        return lines(source)
    }

    private static func source(of method: Method, mockName: String, access memberAccess: Accessibility, isAsync: Bool) -> String {
        let types = method.proxyStubTypes
        var arguments = ["(\(GeneratorHelper.genericSafeType(from: types.input)))"]
        if (method.returnType?.description ?? "") != "Void" {
            arguments.append(GeneratorHelper.genericSafeType(from: types.output))
        }
        if method.isThrowing {
            arguments.append(method.signature.throwType?.type ?? "")
        }
        arguments.append(GeneratorHelper.genericSafeType(from: types.implementation))
        arguments.append(method.stubIsolation.sharingType)

        let sendable = method.stubIsolation.sharing == .shared
        let generics = GeneratorHelper.matchableGenericTypes(from: method, sendable: sendable)
        let parameters = GeneratorHelper.matchableParameterSignature(with: method.signature.parameters, of: method)
        let whereClause = GeneratorHelper.matchableGenericsWhereClause(from: method)
        var source = method.repeatedAttributes.map(\.description)
        if !isAsync {
            source.append(contentsOf: isolation(method.stubIsolation))
        }
        // The async member runs on its caller's actor: a plain `async` one would send the proxy, which isn't
        // `Sendable`, off a caller on the main actor.
        source.append("\(memberAccess.spaced)\(isAsync ? GeneratorHelper.nonsendingModifier : "")func \(method.proxyName)\(generics)(\(parameters))\(isAsync ? " async" : "") -> \(method.stubFunction)<\(arguments.joined(separator: ", "))>\(whereClause) {")
        source.append("    \(GeneratorHelper.parameterMatchers(for: method.signature.parameters, sendable: sendable))")
        source.append(contentsOf: createStub(for: method, mockName: mockName))
        source.append("}")
        return lines(source)
    }

    /// The subscript, which takes the keys' matchers, and the type it returns, `__Subscript<number>`, whose `get`
    /// and `set(_:)` return the accessors' stubs.
    private static func sources(of subscriptDeclaration: Subscript, number: Int, mockName: String, access memberAccess: Accessibility) -> (accessor: String, type: String) {
        let getter = subscriptDeclaration.getter
        let getterTypes = getter.proxyStubTypes
        let getterInput = GeneratorHelper.genericSafeType(from: getterTypes.input)
        let keys = getter.signature.parameters
        let attributes = subscriptDeclaration.repeatedAttributes.map(\.description)

        let sendable = getter.stubIsolation.sharing == .shared
        let generics = GeneratorHelper.matchableGenericTypes(from: getter, sendable: sendable)
        let parameters = GeneratorHelper.matchableParameterSignature(with: keys, of: getter)
        let whereClause = GeneratorHelper.matchableGenericsWhereClause(from: getter)
        var accessor = attributes
        accessor.append(contentsOf: isolation(getter.stubIsolation))
        accessor.append("\(memberAccess.spaced)subscript\(generics)(\(parameters)) -> __Subscript\(number)\(subscriptDeclaration.genericArgumentsClause)\(whereClause) {")
        accessor.append("    \(GeneratorHelper.parameterMatchers(for: keys, sendable: sendable))")
        accessor.append("    return .init(cuckoo_manager: cuckoo_manager, matchers: matchers)")
        accessor.append("}")

        var getterArguments = ["(\(getterInput))", GeneratorHelper.genericSafeType(from: getterTypes.output)]
        if getter.isThrowing {
            getterArguments.append(getter.signature.throwType?.type ?? "")
        }
        getterArguments.append(GeneratorHelper.genericSafeType(from: getterTypes.implementation))
        getterArguments.append(getter.stubIsolation.sharingType)

        var type = attributes
        type.append("\(memberAccess.spaced)\(GeneratorHelper.nonisolatedTypeModifier)struct __Subscript\(number)\(subscriptDeclaration.genericParametersClause)\(subscriptDeclaration.whereClause) {")
        type.append("    fileprivate let cuckoo_manager: Cuckoo.MockManager")
        type.append("    fileprivate let matchers: [\(GeneratorHelper.matcherType(sendable: sendable))<(\(getterInput))>]")
        type.append("")
        type.append(contentsOf: isolation(getter.stubIsolation).map { "    \($0)" })
        type.append("    \(memberAccess.spaced)var get: \(getter.stubFunction)<\(getterArguments.joined(separator: ", "))> {")
        type.append(contentsOf: createStub(for: getter, mockName: mockName).map { "    \($0)" })
        type.append("    }")
        if !subscriptDeclaration.isReadOnly {
            let setter = subscriptDeclaration.setter
            let setterTypes = setter.proxyStubTypes
            let setterInput = GeneratorHelper.genericSafeType(from: setterTypes.input)
            let setterArguments = [
                "(\(setterInput))",
                GeneratorHelper.genericSafeType(from: setterTypes.implementation),
                setter.stubIsolation.sharingType,
            ]
            let index = subscriptDeclaration.newValueMatcherIndex
            type.append("")
            type.append(contentsOf: isolation(setter.stubIsolation).map { "    \($0)" })
            type.append("    \(memberAccess.spaced)func set<\(subscriptDeclaration.newValueMatcherGeneric(sendable: sendable))>(_ \(subscriptDeclaration.newValueName): \(GeneratorHelper.matcherPrefix)\(index)) -> \(setter.stubFunction)<\(setterArguments.joined(separator: ", "))> where \(subscriptDeclaration.newValueMatcherConstraint) {")
            type.append("        let matchers: [\(GeneratorHelper.matcherType(sendable: sendable))<(\(setterInput))>] = \(subscriptDeclaration.keyMatchers(sendable: sendable))[\(subscriptDeclaration.newValueMatcher(sendable: sendable))]")
            type.append(contentsOf: createStub(for: setter, mockName: mockName).map { "    \($0)" })
            type.append("    }")
        }
        type.append("}")
        return (lines(accessor), lines(type))
    }

    /// The lines that return the member's stub, made from the matchers in `matchers`.
    private static func createStub(for method: Method, mockName: String) -> [String] {
        [
            "    return .init(stub: cuckoo_manager.createStub(for: \(mockName).self,",
            "        method: \(Fragment.literal(method.fullyQualifiedName)),",
            "        parameterMatchers: matchers",
            "    ))",
        ]
    }

    private static func lines(_ lines: [String]) -> String {
        lines.joined(separator: "\n")
    }

    /// With a default isolation, a synchronous member stubs on the member's global actor, as the verification proxy's
    /// member verifies there: the module's types are isolated to it, so `Set<Item>` needs `Item`'s `Hashable`
    /// conformance on that actor. A nonisolated member stays nonisolated, so a nonisolated test can stub it, and an
    /// async member runs on its caller's actor already. Without a default isolation, stubbing stays nonisolated, so a
    /// nonisolated test can stub a `@MainActor` mock.
    private static func isolation(_ stubIsolation: StubIsolation) -> [String] {
        guard GeneratorHelper.defaultIsolation != nil, let actor = stubIsolation.globalActor else { return [] }
        return ["@\(actor)"]
    }
}
