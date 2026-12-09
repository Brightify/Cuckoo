/// A value that can stand for an argument in stubbing and verification, by producing its own matcher.
///
/// Literals and common standard types conform, so `when(stub.greet("Ann"))` matches the argument `"Ann"`.
/// Every `Equatable` type that adopts `Matchable` gets an `equal(to:)` matcher for free.
public protocol Matchable {
    /// The type of the arguments this value matches.
    associatedtype MatchedType

    /// The matcher this value stands for, usually `equal(to:)` of the value itself.
    var matcher: ParameterMatcher<MatchedType> { get }
}

/// A value that can stand for an optional argument, so `"Ann"` matches a `String?` parameter too.
public protocol OptionalMatchable {
    /// The wrapped type of the optional arguments this value matches.
    associatedtype OptionalMatchedType

    /// The matcher for an optional argument: it matches when the argument holds an equal value.
    var optionalMatcher: ParameterMatcher<OptionalMatchedType?> { get }
}

public extension Matchable {
    /// Returns a matcher that accepts an argument either this value or `otherMatchable` accepts.
    func or<M>(_ otherMatchable: M) -> ParameterMatcher<MatchedType> where M: Matchable, M.MatchedType == MatchedType {
        return ParameterMatcher {
            return self.matcher.matches($0) || otherMatchable.matcher.matches($0)
        }
    }
    
    /// Returns a matcher that accepts an argument only when this value and `otherMatchable` both accept it.
    func and<M>(_ otherMatchable: M) -> ParameterMatcher<MatchedType> where M: Matchable, M.MatchedType == MatchedType {
        return ParameterMatcher {
            return self.matcher.matches($0) && otherMatchable.matcher.matches($0)
        }
    }
}

public extension SendableMatchable {
    /// Returns a matcher that accepts an argument either this value or `otherMatchable` accepts.
    func or<M>(_ otherMatchable: M) -> SendableMatcher<MatchedType> where M: SendableMatchable, M.MatchedType == MatchedType {
        let matcher = sendableMatcher
        let otherMatcher = otherMatchable.sendableMatcher
        return SendableMatcher {
            matcher.matches($0) || otherMatcher.matches($0)
        }
    }

    /// Returns a matcher that accepts an argument only when this value and `otherMatchable` both accept it.
    func and<M>(_ otherMatchable: M) -> SendableMatcher<MatchedType> where M: SendableMatchable, M.MatchedType == MatchedType {
        let matcher = sendableMatcher
        let otherMatcher = otherMatchable.sendableMatcher
        return SendableMatcher {
            matcher.matches($0) && otherMatcher.matches($0)
        }
    }
}

extension Optional: Matchable where Wrapped: Matchable, Wrapped.MatchedType == Wrapped {
    /// An optional matches optional arguments.
    public typealias MatchedType = Wrapped?

    /// Matches `nil` against `nil`, and a wrapped value with the wrapped value's matcher.
    public var matcher: ParameterMatcher<Wrapped?> {
        return ParameterMatcher<Wrapped?> { other in
            switch (self, other) {
            case (.none, .none):
                return true
            case (.some(let lhs), .some(let rhs)):
                return lhs.matcher.matches(rhs)
            default:
                return false
            }
        }
    }
}

extension Optional: SendableMatchable where Wrapped: SendableMatchable, Wrapped.MatchedType == Wrapped {
    /// Matches `nil` against `nil`, and a wrapped value with the wrapped value's matcher.
    public var sendableMatcher: SendableMatcher<Wrapped?> {
        let wrappedMatcher = self?.sendableMatcher
        return SendableMatcher<Wrapped?> { other in
            switch (wrappedMatcher, other) {
            case (.none, .none):
                return true
            case (.some(let lhs), .some(let rhs)):
                return lhs.matches(rhs)
            default:
                return false
            }
        }
    }
}

extension Optional: OptionalMatchable where Wrapped: OptionalMatchable, Wrapped.OptionalMatchedType == Wrapped {
    /// An optional matches optional arguments of its wrapped type.
    public typealias OptionalMatchedType = Wrapped

    /// Matches `nil` against `nil`, and a wrapped value with the wrapped value's optional matcher.
    public var optionalMatcher: ParameterMatcher<Wrapped?> {
        return ParameterMatcher<Wrapped?> { other in
            switch (self, other) {
            case (.none, .none):
                return true
            case (.some(let lhs), .some(let rhs)):
                return lhs.optionalMatcher.matches(rhs)
            default:
                return false
            }
        }
    }
}

extension Optional: SendableOptionalMatchable where Wrapped: SendableOptionalMatchable, Wrapped.OptionalMatchedType == Wrapped {
    /// Matches `nil` against `nil`, and a wrapped value with the wrapped value's optional matcher.
    public var sendableOptionalMatcher: SendableMatcher<Wrapped?> {
        let wrappedMatcher = self?.sendableOptionalMatcher
        return SendableMatcher<Wrapped?> { other in
            switch (wrappedMatcher, other) {
            case (.none, .none):
                return true
            case (.some(let lhs), .some(let rhs)):
                return lhs.matches(rhs)
            default:
                return false
            }
        }
    }
}

extension Matchable where Self: Equatable {
    /// Matches an argument equal to this value.
    public var matcher: ParameterMatcher<Self> {
        return equal(to: self)
    }
}

extension OptionalMatchable where OptionalMatchedType == Self, Self: Equatable {
    /// Matches an optional argument that holds a value equal to this one.
    public var optionalMatcher: ParameterMatcher<OptionalMatchedType?> {
        return ParameterMatcher { other in
            return Optional(self) == other
        }
    }
}

extension SendableMatchable where Self: Equatable {
    /// Matches an argument equal to this value.
    public var sendableMatcher: SendableMatcher<Self> {
        equal(to: self)
    }

    /// Matches an argument equal to this value.
    public var matcher: ParameterMatcher<Self> {
        sendableMatcher.matcher
    }
}

extension SendableOptionalMatchable where OptionalMatchedType == Self, Self: Equatable {
    /// Matches an optional argument that holds a value equal to this one.
    public var sendableOptionalMatcher: SendableMatcher<OptionalMatchedType?> {
        SendableMatcher { other in
            Optional(self) == other
        }
    }

    /// Matches an optional argument that holds a value equal to this one.
    public var optionalMatcher: ParameterMatcher<OptionalMatchedType?> {
        sendableOptionalMatcher.matcher
    }
}

extension Bool: SendableMatchable {}
extension Bool: SendableOptionalMatchable {
    /// An optional `Bool` argument matches it.
    public typealias OptionalMatchedType = Bool
}

extension String: SendableMatchable {}
extension String: SendableOptionalMatchable {
    /// An optional `String` argument matches it.
    public typealias OptionalMatchedType = String
}

extension Float: SendableMatchable {}
extension Float: SendableOptionalMatchable {
    /// An optional `Float` argument matches it.
    public typealias OptionalMatchedType = Float
}

extension Double: SendableMatchable {}
extension Double: SendableOptionalMatchable {
    /// An optional `Double` argument matches it.
    public typealias OptionalMatchedType = Double
}

extension Character: SendableMatchable {}
extension Character: SendableOptionalMatchable {
    /// An optional `Character` argument matches it.
    public typealias OptionalMatchedType = Character
}

extension Int: SendableMatchable {}
extension Int: SendableOptionalMatchable {
    /// An optional `Int` argument matches it.
    public typealias OptionalMatchedType = Int
}

extension Int8: SendableMatchable {}
extension Int8: SendableOptionalMatchable {
    /// An optional `Int8` argument matches it.
    public typealias OptionalMatchedType = Int8
}

extension Int16: SendableMatchable {}
extension Int16: SendableOptionalMatchable {
    /// An optional `Int16` argument matches it.
    public typealias OptionalMatchedType = Int16
}

extension Int32: SendableMatchable {}
extension Int32: SendableOptionalMatchable {
    /// An optional `Int32` argument matches it.
    public typealias OptionalMatchedType = Int32
}

extension Int64: SendableMatchable {}
extension Int64: SendableOptionalMatchable {
    /// An optional `Int64` argument matches it.
    public typealias OptionalMatchedType = Int64
}

extension UInt: SendableMatchable {}
extension UInt: SendableOptionalMatchable {
    /// An optional `UInt` argument matches it.
    public typealias OptionalMatchedType = UInt
}

extension UInt8: SendableMatchable {}
extension UInt8: SendableOptionalMatchable {
    /// An optional `UInt8` argument matches it.
    public typealias OptionalMatchedType = UInt8
}

extension UInt16: SendableMatchable {}
extension UInt16: SendableOptionalMatchable {
    /// An optional `UInt16` argument matches it.
    public typealias OptionalMatchedType = UInt16
}

extension UInt32: SendableMatchable {}
extension UInt32: SendableOptionalMatchable {
    /// An optional `UInt32` argument matches it.
    public typealias OptionalMatchedType = UInt32
}

extension UInt64: SendableMatchable {}
extension UInt64: SendableOptionalMatchable {
    /// An optional `UInt64` argument matches it.
    public typealias OptionalMatchedType = UInt64
}
