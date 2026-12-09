import Foundation
import Testing
@testable import CuckooGenerator

/// A stored property without a type annotation is mocked with the type its initializer names, and skipped with a
/// warning when the initializer doesn't name one, or may not make the type it names.
struct TypeGuesserTests {
    @Test(arguments: [
        ("1", "Int"),
        ("-1", "Int"),
        ("0xbeef", "Int"),
        ("1_000", "Int"),
        ("1.5", "Double"),
        ("-1e3", "Double"),
        ("\"a as b\"", "String"),
        ("\"\"\"\n    text\n    \"\"\"", "String"),
        ("#\"raw\"#", "String"),
        ("true", "Bool"),
        ("Swift.Int(3)", "Swift.Int"),
        ("Array<Int>()", "Array<Int>"),
        ("value as Double", "Double"),
        ("value as! [Int]", "[Int]"),
        ("value as? any Sendable", "Optional<any Sendable>"),
        ("[1, 2]", "[Int]"),
        ("[\"a\": 1.5]", "[String: Double]"),
        ("Array(repeating: 0, count: 3)", "[Int]"),
        ("Int(3)", "Int"),
        ("Int(truncatingIfNeeded: value)", "Int"),
        ("Bool(true)", "Bool"),
        ("String(describing: value)", "String"),
        ("String(repeating: \"a\", count: 3)", "String"),
        ("String(value)", "String"),
        ("String(cString: pointer)", "String"),
        ("String(format: \"%d\", 3)", "String"),
        ("Character(\"a\")", "Character"),
        // Any other type's call, as Cuckoo 2 guessed it.
        ("Retries(3)", "Retries"),
        ("Retries.init(3)", "Retries"),
        ("Outer.Inner()", "Outer.Inner"),
        ("Box<Int>()", "Box<Int>"),
        ("Box<Int>(value: 1)", "Box<Int>"),
        ("GenericClass<Int, Int, Int>(theT: 1, theU: 2, theV: 3)", "GenericClass<Int, Int, Int>"),
        ("Date()", "Date"),
        ("UUID()", "UUID"),
        ("URL(fileURLWithPath: path)", "URL"),
        ("URL(filePath: path)", "URL"),
        ("Foundation.URL(fileURLWithPath: path)", "Foundation.URL"),
        ("Options(rawValue: 1)", "Options"),
        ("Service(coder: coder)", "Service"),
        ("[Int]()", "[Int]"),
        ("[Outer.Inner]()", "[Outer.Inner]"),
        ("[Int?]()", "[Int?]"),
        ("[[String]](repeating: [], count: 2)", "[[String]]"),
        ("[String: Int]()", "[String: Int]"),
        ("[String: [Int]](minimumCapacity: 8)", "[String: [Int]]"),
    ])
    func initializerNamesTheType(initializer: String, type: String) throws {
        let source = "struct Options: OptionSet { let rawValue: Int }\nclass Service {\n    var value = \(initializer)\n}\n"
        #expect(try guessedType(in: source) == type)
    }

    @Test(arguments: [
        "Style.default",
        "UUID().uuidString",
        "makeConnection()",
        "Factory.make()",
        "Shape.circle(3)",
        "[1, 2.5]",
        "[]",
        "[makeConnection()]",
        "[value]()",
        "Array()",
        "Dictionary(uniqueKeysWithValues: pairs)",
        "Box(1)",
        "Task { 1 }",
        "URL(string: text)",
        "URL(string: text, relativeTo: base)",
        "UUID(uuidString: text)",
        "Data(base64Encoded: text)",
        "TimeZone(identifier: \"UTC\")",
        "Kind(rawValue: 1)",
        "Int(text)",
        "Int(\"3\")",
        "Int(exactly: 1.5)",
        "Double(\"1.5\")",
        "Bool(\"true\")",
        "String(data: data, encoding: .utf8)",
        "String(validatingCString: pointer)",
        "String(cString: pointer, encoding: .utf8)",
        "Range<Int>(nsRange)",
        "View(coder: coder)",
        "Self.Inner()",
        ".init()",
        "-value",
        "a + b",
    ])
    func initializerThatDoesNotNameATypeIsSkipped(initializer: String) throws {
        let source = "struct Box<T> { init(_ value: T) {} }\nclass Service {\n    var value = \(initializer)\n}\n"
        #expect(try guessedType(in: source) == nil)
    }

    /// The sources' failable initializers, an enum's `init(rawValue:)`, enum cases and capitalized functions make
    /// no value of the type they name.
    @Test(arguments: [
        "struct Maybe { init?(text: String) {} }\nclass Service {\n    var value = Maybe(text: \"a\")\n}",
        "struct Maybe { init?(text: String = \"\") {} }\nclass Service {\n    var value = Maybe()\n}",
        "struct Maybe {}\nextension Maybe { init?(_ text: String) {} }\nclass Service {\n    var value = Maybe(\"a\")\n}",
        "enum Outer { struct Maybe { init?(text: String) {} } }\nclass Service {\n    var value = Outer.Maybe(text: \"a\")\n}",
        "enum Kind: Int { case one = 1 }\nclass Service {\n    var value = Kind(rawValue: 1)\n}",
        "enum Shape { case Circle(Int) }\nclass Service {\n    var value = Shape.Circle(3)\n}",
        "enum Factory { static func Make() -> Int { 1 } }\nclass Service {\n    var value = Factory.Make()\n}",
        "class Service {\n    var value = Task { 1 }\n}",
        "class Service {\n    var value: Array = [1]\n}",
    ])
    func unclearInitializerIsSkipped(source: String) throws {
        let crawler = Crawler.crawl(source: source, url: URL(filePath: "/project/Service.swift"))
        let service = try #require(crawler.tokens.compactMap { $0 as? ClassDeclaration }.first)
        #expect(service.members.isEmpty)
    }

    /// A type of the sources with a failable initializer is still guessed from its other initializers' calls, and
    /// a nested type named like an enum case is still a type.
    @Test(arguments: [
        ("struct Maybe { init?(text: String) {}\n init(count: Int) {} }\nclass Service {\n    var value = Maybe(count: 1)\n}", "Maybe"),
        ("enum Shape { case Circle(Int) }\nenum Outer { struct Circle {} }\nclass Service {\n    var value = Outer.Circle()\n}", "Outer.Circle"),
        ("struct Kind: RawRepresentable { var rawValue: Int }\nclass Service {\n    var value = Kind(rawValue: 1)\n}", "Kind"),
    ])
    func sourcesTypeIsGuessed(source: String, type: String) throws {
        #expect(try guessedType(in: source) == type)
    }

    private func guessedType(in source: String) throws -> String? {
        // A generation scans every file for the generic types; a crawl of one file for a test doesn't.
        let crawler = Crawler.crawl(source: source, url: URL(filePath: "/project/Service.swift"), genericTypes: ["Box"])
        let service = try #require(crawler.tokens.compactMap { $0 as? ClassDeclaration }.first)
        return service.members.compactMap { $0 as? Variable }.first?.type.description
    }
}
