import SwiftSyntax

/// The type of a stored property with no annotation, read from its initializer: a literal, a cast, a collection
/// literal, or a call that names a type, as `Retries(3)`, `Outer.Inner()`, `Box<Int>()` or `[String: Int]()`. A
/// call that may not make the type it names is `nil`, so the property gets the "add a type annotation" warning
/// instead of a type that makes the mock fail to compile: a failable initializer, `URL(string:)`, `Int(text)` or
/// `Kind(rawValue:)`, an enum case, `Shape.Circle(3)`, a capitalized function, or a generic type without its
/// arguments, `Task { … }`. A call whose last name is lowercased, as `Factory.make()`, names no type.
enum TypeGuesser {
    /// - Parameters:
    ///   - functions: the sources' functions, methods and enum cases with a capitalized name, whose calls
    ///     initialize nothing, and their failable initializers as ``failableInitializerName(of:firstLabel:)``. A
    ///     name that's also a type's name isn't listed: its call may be the type's initializer.
    ///   - declaredTypes: the sources' structs, classes, enums, actors and protocols. A type of another module may
    ///     have a failable `init(rawValue:)`, which one of the sources declares, when it does, as failable.
    static func guessType(
        from initializer: ExprSyntax,
        genericTypes: Set<String> = [],
        functions: Set<String> = [],
        declaredTypes: Set<String> = []
    ) -> String? {
        if let literal = literalType(of: initializer) {
            return literal
        }
        if let collection = collectionLiteralType(of: initializer, genericTypes: genericTypes) {
            return collection
        }
        if let cast = castType(of: initializer) {
            return cast
        }
        if let call = initializer.as(FunctionCallExprSyntax.self) {
            let callee = call.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName.text
                ?? call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text
            guard callee.map({ !functions.contains($0) }) ?? true else { return nil }
            return callType(of: call, genericTypes: genericTypes, functions: functions, declaredTypes: declaredTypes)
        }
        return nil
    }

    /// The key in `functions` for a type's failable initializer, by its first argument label: `_` for an
    /// unlabelled one, empty for one taking no argument.
    static func failableInitializerName(of type: String, firstLabel: String) -> String {
        "\(type)(\(firstLabel)"
    }

    /// The standard library's generic types, which a call or an annotation can't name without its generic arguments.
    private static let standardGenericTypes: Set<String> = [
        "Array", "Set", "Dictionary", "Optional", "Result", "ContiguousArray", "Range", "ClosedRange",
        "Task", "AsyncStream", "AsyncThrowingStream",
    ]

    /// Whether `name` is a generic type that needs its arguments to name a type.
    static func isGeneric(_ name: String, genericTypes: Set<String>) -> Bool {
        standardGenericTypes.contains(name) || genericTypes.contains(name)
    }

    /// The type a call initializes. A call to a generic type without generic arguments, `Array(...)`, is guessed
    /// only where the arguments settle it, and a known failable initializer isn't.
    private static func callType(
        of call: FunctionCallExprSyntax,
        genericTypes: Set<String>,
        functions: Set<String>,
        declaredTypes: Set<String>
    ) -> String? {
        // `[Int]()`, `[String: Int](minimumCapacity: 8)`: no initializer of an array or dictionary is failable.
        if call.calledExpression.is(ArrayExprSyntax.self) || call.calledExpression.is(DictionaryExprSyntax.self) {
            return typeName(of: call.calledExpression)
        }
        guard let type = initializedType(by: call.calledExpression) else { return nil }
        let components = type.prefix { $0 != "<" }.split(separator: ".")
        // A stored property can't have the dynamic `Self` type.
        guard components.first != "Self", let baseName = components.last.map(String.init) else { return nil }
        let isGenericWithoutArguments = !type.contains("<")
            && (standardGenericTypes.contains(baseName) || genericTypes.contains(baseName))
        if isGenericWithoutArguments {
            // `Array(repeating: <literal>, count: n)` is `[Literal]`; anything else needs the type checker.
            if baseName == "Array", call.arguments.count == 2,
               call.arguments.first?.label?.text == "repeating", call.arguments.last?.label?.text == "count",
               let element = call.arguments.first.flatMap({ guessType(from: $0.expression, genericTypes: genericTypes, functions: functions) }) {
                return "[\(element)]"
            }
            return nil
        }
        let firstLabel = call.arguments.first.map { $0.label?.text ?? "_" } ?? ""
        // The sources' failable initializers, and an enum's `init(rawValue:)`, are known. Another module's
        // `init(rawValue:)` may be an enum's, and `init(coder:)` is failable wherever `NSCoding` declares it.
        if functions.contains(failableInitializerName(of: baseName, firstLabel: firstLabel))
            || (["rawValue", "coder"].contains(firstLabel) && !declaredTypes.contains(baseName)) {
            return nil
        }
        if !declaredTypes.contains(baseName), isFailableStandardInitializer(call, type: baseName, firstLabel: firstLabel) {
            return nil
        }
        return type
    }

    private static let numericTypes: Set<String> = [
        "Int", "Int8", "Int16", "Int32", "Int64", "UInt", "UInt8", "UInt16", "UInt32", "UInt64",
        "Double", "Float", "Float16", "CGFloat",
    ]

    /// The labels of numeric initializers that don't fail, as `Int(truncatingIfNeeded:)`.
    private static let nonFailableNumericLabels: Set<String> = ["bitPattern", "truncatingIfNeeded", "clamping"]

    /// The first argument labels of the standard library's and Foundation's failable initializers, by type, `_`
    /// for an unlabelled one.
    private static let failableInitializerLabels: [String: Set<String>] = [
        "String": ["data", "validatingCString", "validatingUTF8", "validating", "utf8String", "bytes", "bytesNoCopy"],
        "Range": ["_"],
        "NSRange": ["_"],
        "Scalar": ["_"],
        "UnicodeScalar": ["_"],
        "URL": ["string", "dataRepresentation", "resource"],
        "NSURL": ["string"],
        "URLComponents": ["string", "url"],
        "UUID": ["uuidString"],
        "Data": ["base64Encoded"],
        "Decimal": ["string"],
        "TimeZone": ["identifier", "abbreviation", "secondsFromGMT"],
        "Bundle": ["identifier", "path", "url"],
        "UserDefaults": ["suiteName"],
        "CharacterSet": ["contentsOfFile"],
        "FileHandle": ["forReadingAtPath", "forWritingAtPath", "forUpdatingAtPath"],
        "InputStream": ["url", "fileAtPath"],
        "OutputStream": ["url", "toFileAtPath"],
        "UIImage": ["named", "contentsOfFile", "data", "systemName"],
        "NSImage": ["named", "contentsOfFile", "contentsOf", "data", "systemSymbolName"],
        "UIColor": ["named"],
        "NSColor": ["named"],
    ]

    /// Whether the call is one of the standard library's or Foundation's failable initializers: a number or
    /// `Bool` made from anything but a literal of its kind, as `Int(text)`, or one of
    /// ``failableInitializerLabels``, as `URL(string:)`.
    private static func isFailableStandardInitializer(_ call: FunctionCallExprSyntax, type: String, firstLabel: String) -> Bool {
        if let labels = failableInitializerLabels[type] {
            return labels.contains(firstLabel)
                // `String(cString:)` isn't failable, `String(cString:encoding:)` is.
                || (type == "String" && call.arguments.map { $0.label?.text ?? "_" } == ["cString", "encoding"])
        }
        guard numericTypes.contains(type) || type == "Bool", let first = call.arguments.first else { return false }
        if let label = first.label?.text {
            return !(numericTypes.contains(type) && nonFailableNumericLabels.contains(label))
        }
        let literal = literalType(of: first.expression)
        let isLiteralOfItsKind = type == "Bool" ? literal == "Bool" : literal == "Int" || literal == "Double"
        return !(call.arguments.count == 1 && isLiteralOfItsKind)
    }

    /// `[1, 2]` is `[Int]` and `["a": 1]` is `[String: Int]` when every element is the same kind of literal.
    private static func collectionLiteralType(of expression: ExprSyntax, genericTypes: Set<String>) -> String? {
        if let array = expression.as(ArrayExprSyntax.self), !array.elements.isEmpty {
            let types = Set(array.elements.map { literalType(of: $0.expression) })
            guard types.count == 1, let element = types.first ?? nil else { return nil }
            return "[\(element)]"
        }
        if let dictionary = expression.as(DictionaryExprSyntax.self), case .elements(let elements) = dictionary.content, !elements.isEmpty {
            let keys = Set(elements.map { literalType(of: $0.key) })
            let values = Set(elements.map { literalType(of: $0.value) })
            guard keys.count == 1, values.count == 1, let key = keys.first ?? nil, let value = values.first ?? nil else { return nil }
            return "[\(key): \(value)]"
        }
        return nil
    }

    /// The type of `value as Type`, `value as! Type` or `value as? Type`. The parser leaves operators unfolded,
    /// so the cast is the last two elements of a sequence: a lower-precedence operator before it would apply to the
    /// cast's result, which this doesn't try to work out.
    private static func castType(of expression: ExprSyntax) -> String? {
        guard let elements = expression.as(SequenceExprSyntax.self)?.elements, elements.count == 3,
              let cast = elements.dropFirst().first?.as(UnresolvedAsExprSyntax.self),
              let type = elements.last?.as(TypeExprSyntax.self)?.type.trimmedDescription
        else { return nil }
        return cast.questionOrExclamationMark?.tokenKind == .postfixQuestionMark ? "Optional<\(type)>" : type
    }

    /// The type of a literal, also with a leading `-`.
    private static func literalType(of expression: ExprSyntax) -> String? {
        if let prefix = expression.as(PrefixOperatorExprSyntax.self), prefix.operator.text == "-" {
            return literalType(of: prefix.expression).flatMap { $0 == "Int" || $0 == "Double" ? $0 : nil }
        }
        if expression.is(IntegerLiteralExprSyntax.self) {
            return "Int"
        }
        if expression.is(FloatLiteralExprSyntax.self) {
            return "Double"
        }
        if expression.is(StringLiteralExprSyntax.self) {
            return "String"
        }
        if expression.is(BooleanLiteralExprSyntax.self) {
            return "Bool"
        }
        return nil
    }

    /// The type a call initializes, when the called expression names one: `Retries`, `Outer.Inner`, `Box<Int>`
    /// or `Retries.init`. A function, a method such as `UUID().uuidString` or a static member such as
    /// `Style.default` doesn't.
    private static func initializedType(by calledExpression: ExprSyntax) -> String? {
        if let member = calledExpression.as(MemberAccessExprSyntax.self), member.declName.baseName.tokenKind == .keyword(.`init`) {
            return member.base.flatMap(typeName(of:))
        }
        return typeName(of: calledExpression)
    }

    /// `expression` as a type name, if it reads as one: capitalized names, joined by `.`, with generic arguments,
    /// or an array or dictionary of such types, `[Int]` or `[String: Int?]`.
    private static func typeName(of expression: ExprSyntax) -> String? {
        if let reference = expression.as(DeclReferenceExprSyntax.self) {
            return reference.baseName.text.first?.isUppercase == true ? reference.trimmedDescription : nil
        }
        if let member = expression.as(MemberAccessExprSyntax.self), let base = member.base {
            guard member.declName.baseName.text.first?.isUppercase == true, typeName(of: base) != nil else { return nil }
            return member.trimmedDescription
        }
        if let specialization = expression.as(GenericSpecializationExprSyntax.self) {
            return typeName(of: specialization.expression).map { _ in specialization.trimmedDescription }
        }
        if let optional = expression.as(OptionalChainingExprSyntax.self) {
            return typeName(of: optional.expression).map { "\($0)?" }
        }
        if let type = expression.as(TypeExprSyntax.self) {
            return type.type.trimmedDescription
        }
        if let array = expression.as(ArrayExprSyntax.self), array.elements.count == 1, let element = array.elements.first,
           element.trailingComma == nil {
            return typeName(of: element.expression).map { "[\($0)]" }
        }
        if let dictionary = expression.as(DictionaryExprSyntax.self), case .elements(let elements) = dictionary.content,
           elements.count == 1, let element = elements.first, element.trailingComma == nil,
           let key = typeName(of: element.key), let value = typeName(of: element.value) {
            return "[\(key): \(value)]"
        }
        return nil
    }
}
