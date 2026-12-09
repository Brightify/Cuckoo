# Getting started

Add Cuckoo to a test target, generate mocks with a build plugin, and write a first test.

## Overview

Cuckoo has two parts: the `Cuckoo` library that tests link against, and a generator that reads your sources and
writes a mock for each protocol and class. A SwiftPM or Xcode build plugin runs the generator on every build, so
the mocks always match the code.

### Requirements

- Swift 6.0 or later (Xcode 16 or later). The Swift 6 language mode is recommended; the mocks also compile in
  the Swift 5 mode, which CI doesn't test. The `.cuckoo()` test trait needs Swift 6.1, and `defaultIsolation` Swift 6.2.
- iOS 16, macOS 13, tvOS 16 or watchOS 9, or Linux. CI runs the tests on the macOS and iOS simulator of its
  Xcode images, the current releases, and builds for tvOS and watchOS; it doesn't run the oldest versions.

### Add the package

Add Cuckoo to the test targets only; the mocks and the library don't belong in an app.

In `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/Brightify/Cuckoo.git", exact: "3.0.0-beta.6"),
],
targets: [
    .testTarget(
        name: "AppTests",
        dependencies: ["App", .product(name: "Cuckoo", package: "Cuckoo")],
        plugins: [.plugin(name: "CuckooPlugin", package: "Cuckoo")]
    ),
]
```

In an Xcode project, add the package with File > Add Package Dependencies, link the `Cuckoo` library to the test
target, and add the plugin under the test target's Build Phases > Run Build Tool Plug-ins. Xcode asks you to trust
the plugin the first time it runs; on CI, pass `-skipPackagePluginValidation` to `xcodebuild`.

### How the plugin generates

`CuckooPlugin` generates one file of mocks per module the test target depends on, from the Cuckoofile entry with
that module's name, plus one from the entry named after the test target itself. Each file is its own build step, so
a change in one module regenerates and recompiles only that module's mocks, and the steps run in parallel. An entry
that lists its own `sources` is the exception: it may read any file, so a change to any of them regenerates it.

Cuckoo 2's plugins keep their names: `CuckooPluginModular` is `CuckooPlugin` under its old name, and
`CuckooPluginSingleFile` generates every entry of the Cuckoofile into one file, whatever the test target depends
on. See <doc:Cuckoofile> for how each picks the entries.

A release's plugin runs a prebuilt generator, on macOS and on Linux (x86_64 and arm64), so your build doesn't compile
swift-syntax: a release doesn't even declare the generator's dependencies, so its swift-syntax doesn't constrain the
version your other packages, such as macro packages, resolve. A dependency on a branch, or on a commit other than a
release tag's, instead builds the generator from source with the plugin, with swift-syntax `600.0.0..<605.0.0`.

Each release's zip carries a build-provenance attestation, so
`gh attestation verify CuckooGenerator.artifactbundle.zip --repo Brightify/Cuckoo` checks that the release workflow built
it.

On Linux the prebuilt generator needs glibc 2.35 or newer: Ubuntu 22.04, Debian 12, RHEL 10 or later. On an older
distribution, such as Amazon Linux 2023, it fails to start with "version `GLIBC_2.35' not found"; depend on a
commit instead, which builds the generator from source.

### Write a Cuckoofile

The plugin reads `Cuckoofile.toml` at the root of the package or project. The smallest one names the module whose
types you want mocked:

```toml
[modules.App]
testableImports = ["App"]
```

With no `sources`, the entry mocks every file of the test target's dependency named `App`. See <doc:Cuckoofile>
for every key.

In an Xcode project, Xcode doesn't tell the plugin which of the project's targets a test target depends on, so name
the entry after the test target and list the files to mock, or, as in Cuckoo 2, name the app's target in an
`xcodeproj` table (see <doc:Cuckoofile>):

```toml
[modules.AppTests]
testableImports = ["App"]
sources = ["App/**/*.swift"]
```

### Write a test

Each mocked type `Greeter` gets a mock `MockGreeter`, with the same initializers, and a stub `GreeterStub` that
returns default values:

```swift
import Cuckoo
import Testing
@testable import App

@Test(.cuckoo())
func welcomesTheUser() {
    let greeter = MockGreeter()
    stub(greeter) { stub in
        when(stub.greet(name: any())).thenReturn("Hello")
    }

    let screen = WelcomeScreen(greeter: greeter)

    #expect(screen.title == "Hello")
    verify(greeter).greet(name: "Ann")
}
```

A mock declares names of its own for Cuckoo, which all start with `Cuckoo`, `cuckoo` or `__`, such as
`Stubbing` and `cuckoo_manager`. Don't give your own declarations such names: they would clash in the mock.

The `.cuckoo()` trait is optional for instance members: it gives the test its own configuration and its own
registry for static members' stubs. In XCTest, wrap code that uses static members in `withStaticStubs { }`.

A call that no stub matches fails the test, then returns a default value so the test can go on. See
<doc:StubbingAndVerification> for stubbing, spies, default implementations and verification, and <doc:Matching>
for matching arguments.
