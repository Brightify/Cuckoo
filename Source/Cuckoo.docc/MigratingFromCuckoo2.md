# Migrating from Cuckoo 2

Move a test suite from Cuckoo 2 to Cuckoo 3, which is built for Swift 6's data-race safety.

## Overview

Cuckoo 3 keeps the generator, the Cuckoofile and the Mockito-style API, so most tests compile unchanged. What
changes comes from Swift 6: mocks now keep the isolation and `Sendable`-ness of the types they mock, per-test
settings replace global ones, and a call with no stub fails the test and, when its type has a default value, answers
with it, where Cuckoo 2 crashed the test process. CocoaPods and the `run` script are gone.

Work through the sections in order: first the setup, so the mocks generate, then the compiler errors in the
tests, then the behaviour changes, which show up as test failures.

### Requirements and installation

- Swift 6.0 or later (Xcode 16 or later). The Swift 6 language mode is recommended, and it's what brings the
  isolation checks below; the mocks also compile in the Swift 5 mode, which CI doesn't test. Some features need a newer
  compiler: the `.cuckoo()` test trait needs Swift 6.1, and `defaultIsolation` and `then` closures that run on their
  caller's actor need Swift 6.2. Before 6.2 the plugins have the generator leave `nonisolated(nonsending)` and
  `nonisolated` types and conformances out of the mocks; run by hand, it takes `--swift-version`.
- iOS 16, macOS 13, tvOS 16 or watchOS 9, up from iOS 13, macOS 11, tvOS 13 and watchOS 8.
- SwiftPM only. The podspec and the `run` script, which downloaded or built the generator for build-phase
  scripts, are gone. Add the package and the build plugin as <doc:GettingStarted> shows. To run the
  generator from a script anyway, see "Running the generator yourself" in <doc:Cuckoofile>.
- The `CuckooGenerator` executable product remains wherever the generator builds from source, as with a dependency on
  a branch or a commit, so `swift run CuckooGenerator` works there. A release's manifest uses the prebuilt generator
  and has no such product: run the generator inside its `CuckooGenerator.artifactbundle.zip`.
- The plugin of a release runs a prebuilt generator, so your build no longer compiles swift-syntax, and a release
  doesn't depend on swift-syntax at all: your macro packages can use any version. A dependency on a branch or a
  commit still builds the generator from source, with swift-syntax `600.0.0..<605.0.0`. Built with 600 or 601, it
  writes the mocks for compilers before Swift 6.2.

### The Cuckoofile

A Cuckoo 2 Cuckoofile keeps working, with the same meaning, and so do both build plugins:

- `CuckooPluginSingleFile` still generates every entry into one file, and `CuckooPluginModular` one file per
  dependency, plus one from the entry named after the test target. `CuckooPlugin` is the new name of the modular
  plugin; switch to it when convenient. In Xcode, a test target that gets no entry, or whose entry lists no files,
  gets a build warning.
- `glob` and `omitHeaders` do what they did. `enableInheritance` is accepted but has no effect: mocks always repeat
  inherited members, as its default did, so a module that set it to `false` gets them too.
- The `xcodeproj` table is read by the build plugins in an Xcode project, which pass the target's Swift files to the
  generator, synchronized folders included. In Cuckoo 2 it found few or no files: it resolved the project's paths
  inside the `.xcodeproj` bundle and silently dropped what didn't exist there. An entry that relied on its `sources`
  may now mock more types; list the ones it shouldn't in `exclude`. Running the generator yourself, or in a package,
  the table gets a warning and the entry mocks its `sources` alone.
- With the build plugin, a module without `sources` (or `xcodeproj`) mocks the files the plugin lists, where Cuckoo 2
  mocked nothing: `CuckooPlugin` the files of the dependency with the module's name, or for the entry named after
  the test target, of its dependencies in the package; `CuckooPluginSingleFile` those of the dependency with its
  name. Entries that list `sources` work as before.
- New keys: `regex` also takes an array of patterns, `sources` takes a table by Swift module, `globalActors` lists
  the global actors the types use from other modules, and the options `mockPrefix`, `mockSuffix` and
  `defaultIsolation`. Set `defaultIsolation = "MainActor"` for a module built with MainActor default isolation, or
  its mocks won't match its types; list a global actor such as `@DatabaseActor` from another module in
  `globalActors`, or its types' mocks aren't isolated to it.

### Mocks follow the mocked type's isolation

Cuckoo 2 marked every mock `@unchecked Sendable` and left the rest to the compiler. In Cuckoo 3 a mock is `Sendable`
exactly when the mocked type is, and has its isolation: the mock of a `@MainActor` protocol is `@MainActor`, and
the mock of an `actor` protocol is an actor. Errors this brings to light are races the old mocks hid:

- Passing the mock of a non-`Sendable` type to another task or actor no longer compiles. Make the protocol
  `Sendable`, or keep the mock in one isolation domain, as the real type would have to be.
- A `@MainActor` mock is created, stubbed and verified on the main actor. Mark the test `@MainActor`. Its
  verification proxy is `@MainActor` too, as is a mock of another global actor's, so `verify` on it from a test
  that isn't on that actor no longer compiles, and `verifyNoMoreInteractions` records a failure there.
- `thenReturn` on the mock of a `Sendable` type takes `Sendable` values, and its `then` closures are `@Sendable`.
  A `@MainActor` mock's closures are `@MainActor`, so they can use main-actor state directly.
- An actor mock's `then` closures receive the mock itself, `isolated`, before the call's arguments:
  `then { mock, entry in … }`. Actor mocks have no default implementation; stub their members instead.

Mocks and the `<Type>Stub` classes are `final`, which a checked `Sendable` mock has to be. Subclass the mocked class,
not the mock, if a test needs its own behaviour on top.

### API changes

Cuckoo 2's names stay: `cuckoo_manager`, `MocksType`, `Stubbing`, `Verification`, `getStubbingProxy()`,
`__DoNotUse`, `Matchable`, `MockManager.fail`, `verify(_:_:file:line:)`, `register(value:forType:)`, the `any…()`
matchers, `hasLength(inRange:)`, `thenReturn(inOrder:)`, `Mocked` and `createMock(for:)` work as before. What changes:

- ``DefaultValueRegistry/register(value:forType:)`` takes `Sendable` values; register a non-`Sendable` type's default
  with ``DefaultValueRegistry/register(forType:factory:)``, which makes a new value for each call. The registry still
  applies to every test; for values only some tests need, register them in `DefaultValues` through
  `.cuckoo(defaultValues:)`, which tests running in parallel don't share.
- `MockManager.fail` takes a `@Sendable` closure, and its location is a ``CuckooSourceLocation``,
  `(fileID:filePath:line:column:)`: Cuckoo 2's `SourceLocation` clashes with Swift Testing's in a test that imports
  both, so it's only a fix-it now. `file:` defaults to `#filePath`, the full path Xcode needs to show a failure.
- `enableDefaultImplementation(mutating:)` is unavailable: it kept a pointer to your variable after the call
  returned. A `struct` default implementation is copied once and keeps the changes made through the mock; pass a
  class instance to share state with the test.
- `MockBuilder.enableDefaultStubImplementation()` is removed. It made a mock created by `createMock` forward
  unstubbed calls to a default implementation it didn't have yet, so its first unstubbed call crashed. Call
  `enableDefaultImplementation(_:)` on the mock, or `withEnabledDefaultImplementation(_:)`, once it exists.
- A `then` closure that spells out an `inout` parameter's type needs `inout`, as in `{ (value: inout Int) in … }`.
  What the closure writes now reaches the caller. Closures that let Swift infer the types are unaffected.
- The stub function types that `when` returns, such as `ProtocolStubFunction`, have more generic parameters. Code
  that names them, rather than letting `when` infer them, needs updating.
- The stubs of a `Sendable` or actor mock take only ``SendableMatcher``s, since the mock can be called from any task.
  A matcher that keeps a non-`Sendable` value doesn't compile there, and neither does a `Matchable` of your own:
  conform it to `SendableMatchable`. In a project that isolates code to the main actor by default, make the value's
  conformance `nonisolated Equatable` for such a mock.
- `any()`, `isNil()`, `notNil()`, the `any…()` matchers, `hasLength` and `sameInstance(as:)` return a
  ``SendableMatcher``. Code that names their type as `ParameterMatcher<…>` needs `SendableMatcher<…>`, or `.matcher`
  for a `ParameterMatcher`.
- The Objective-C bridge (`objcStub`, `objcVerify` and the OCMock dependency) is removed. Put a small Swift
  protocol in front of an Objective-C dependency and mock that, or use OCMock directly in those tests.

### Behaviour changes

- A call with no matching stub records a failure, then answers so the test can go on: a member that throws
  `any Error` throws ``CuckooError/unstubbedCall(method:)``, and any other, a `rethrows` one included, returns a
  default value. Cuckoo 2 crashed the test process. A call still crashes when its return type has no default
  value: register one, as <doc:StubbingAndVerification> describes. A test that relied on a mock answering with
  defaults, without stubs, now fails: stub those calls with `any()`, or make the mock answer quietly with
  `withEnabledDefaultImplementation(GreeterStub())`, which can't forward members with a variadic or `~Copyable`
  parameter, or that take or return `Self`.
- Failures go to the framework running the test only: Swift Testing records an issue, XCTest an `XCTFail`.
  Cuckoo 2 reported each failure to both.
- A failed `verify` leaves the calls it looked at unverified, so a later `verifyNoMoreInteractions` still reports
  them.
- An ``ArgumentCaptor`` captures only from the calls a passing `verify` matched, or that its stub answered. Cuckoo 2
  captured every argument its matcher saw, also from a failing `verify` and from calls another matcher rejected, so
  a test that read `allValues` after those may see fewer values.
- Failure messages list the calls a member received, and the argument each stub or `verify` rejected.

### Swift 7 features

Under the `MemberImportVisibility` upcoming feature, a type that relies on `ObservableObject`'s default
`objectWillChange` needs `import Combine` in its file: importing SwiftUI doesn't make Combine's extension members
visible. The generated mocks copy each source file's imports, so adding it to the source fixes both.

### New in Cuckoo 3

Once the suite compiles, these can replace workarounds:

- Static and class members can be mocked: `stub(MockClock.self) { … }`, inside a `.cuckoo()` test or
  `withStaticStubs { }`.
- ``inOrder(strict:fileID:filePath:line:column:_:)`` verifies call order.
- Typed throws, `inout`, `~Copyable` arguments and parameter packs can be stubbed. On Apple platforms, a
  closure parameter with typed throws, `(Int) throws(LoadError) -> Void`, can only be mocked from macOS 15, iOS 18,
  tvOS 18 or watchOS 11: the mock keeps the closure's type at runtime, which older runtimes don't support. Mark the
  requirement `@available` accordingly.

See <doc:StubbingAndVerification> and <doc:Matching> for all of them.
