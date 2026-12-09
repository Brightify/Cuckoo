# The Cuckoofile

Tell the generator which files to read, which types to mock and what to import, in `Cuckoofile.toml`.

## Overview

`Cuckoofile.toml` sits at the root of the package or Xcode project, where the build plugin looks for it. It holds
one table per module of mocks, `[modules.<Name>]`, and an optional top-level `output`:

```toml
# The file a module without its own `output` writes to. The build plugin picks the output itself.
output = "Tests/Generated/GeneratedMocks.swift"

[modules.App]
imports = ["Foundation"]
testableImports = ["App"]
sources = ["Sources/App/**/*.swift"]
exclude = ["AppDelegate"]

[modules.App.options]
keepDocumentation = false
defaultIsolation = "MainActor"
```

A key Cuckoo doesn't read, such as a misspelled `testableImport` or an option outside the `options` table, is a
build warning that names the keys Cuckoo knows there.

The name of a module matters with the build plugin. `CuckooPlugin`, also available under its Cuckoo 2 name
`CuckooPluginModular`, generates one file per dependency of the test target, from the entry with that dependency's
module name, plus one from the entry named after the test target.
A target `My-Core` has the module `My_Core`, so its entry is `[modules.My_Core]`. A
dependency without an entry gets an empty file, and an entry named after neither isn't generated for that target. A
target that gets no entry at all is a build warning. To mock files from several modules in one entry, name it after
the test target and list its `sources`. (The plugin works the same on a regular target, such as a module of mocks
that several test targets share.)

A dependency is a library or executable target the test target depends on directly, or a target of a package product
it depends on: the dependencies of those dependencies aren't mocked unless an entry lists their `sources`. Xcode
tells the plugin about a test target's package products, but not about the targets of its own project. So in an
Xcode project, name the entry after the test target and list its `sources`, or its `xcodeproj` target, as in
Cuckoo 2; a test target that uses the plugin with no entry it can generate gets a build warning saying so, and so
does one whose own entry lists no files.

`CuckooPluginSingleFile`, Cuckoo 2's other plugin, generates every entry of the Cuckoofile into one file instead,
whatever their names, as one `output` shared by all of them does when you run the generator yourself. Each entry
mocks its `sources` and its `xcodeproj` target's files; one with neither mocks the files of the test target's
dependency with its name. Every test target that uses it compiles every entry's mocks, so it suits a project with
one test target, or entries that all of them can import.

### Sources

- term `sources`: The files to read, relative to the Cuckoofile, as globs. `*` matches within a folder, `**`
  matches any number of folders except hidden ones such as `.build`, `{A,B}` matches either name, and `?` one
  character. A folder whose name has one of these characters, such as the Cuckoofile's own folder or one a `**`
  walks into, is matched as it is; in a pattern, write the character with a backslash before it, `\\[Legacy\\]` in
  TOML's basic string, or `?` in its place. A `**` that isn't a whole folder name, as in `Sources/**.swift`, is a
  `*`. A pattern that matches no file is a warning:

  ```toml
  [modules.App]
  sources = ["Sources/App/**/*.swift", "Sources/Shared/{Clock,Store}.swift"]
  ```

  Or a table of them by the Swift module the files belong to. The mocks then refer to each type by its module,
  so a type that another import also declares, such as SwiftUI's `Namespace`, isn't ambiguous in them:

  ```toml
  [modules.AppAndCore]
  sources = { App = ["Sources/App/**/*.swift"], Core = ["Sources/Core/**/*.swift"] }
  ```

  In a package, the build plugin lets you leave `sources` out to mock the files of the test target's dependency
  that has the entry's name. The entry named after the test target mocks its dependencies among the package's own
  targets; another package's modules get an entry of their own, or are listed in `sources`. The plugin lists the target's own files, so this follows the target's membership, and
  tells the generator which module the files belong to, as the table form does. An Xcode project's entries list
  their `sources`, or an `xcodeproj` target. An entry that sets `sources` is regenerated when any source file of the package or Xcode
  project, or of the test target's dependencies, changes, since its patterns may match any of them. A file they
  don't include, such as one in a folder or package outside them that a pattern reaches, isn't an input of the
  build: editing it leaves the mocks stale until another change regenerates them.
- term `exclude`: Names of types not to mock, such as `["AppDelegate", "LegacyService"]`.
- term `regex`: Mock only the protocols and classes whose name matches one of these regular expressions:
  `regex = ["Service$", "^Repository"]`. A single pattern needs no array: `regex = "Service$"`.
- term `globalActors`: Global actors declared in other modules, such as `["DatabaseActor"]`. The generator
  knows `MainActor` and the global actors declared in `sources`; a type marked with another one, `@DatabaseActor`,
  gets a mock that isn't isolated to it, with a comment in the mock, and a warning when its name ends in `Actor`,
  unless it's listed here.
- term `xcodeproj`: An Xcode target whose Swift files to mock along with `sources`, as in Cuckoo 2: its `target`,
  and optionally a `path`, relative to the Cuckoofile, to the folder of the Xcode project or to its `.xcodeproj`;
  without one, it's the project next to the Cuckoofile. In an Xcode project, the build plugins read the target's
  files from Xcode, synchronized folders included, so the entry follows the target's membership. A table without a
  `target` is an error. Only the plugins in Xcode can read the target, and only in the project they build: a `path`
  to another project, a package, or running the generator yourself gets a warning, and the entry mocks its
  `sources` alone.

  ```toml
  [modules.MyAppTests]
  testableImports = ["MyApp"]

  [modules.MyAppTests.xcodeproj]
  target = "MyApp"
  ```

Outside an Xcode build, list the target's folders with globs. Running the generator yourself, the entry also needs
an `output`:

```toml
[modules.MyApp]
output = "MyAppTests/GeneratedMocks.swift"
testableImports = ["MyApp"]
sources = ["MyApp/**/*.swift", "Shared/**/*.swift"]
```

With `CuckooPlugin` in an Xcode project, which only generates the entry named after the test target, name it
`[modules.MyAppTests]`; the plugin writes the file itself, so it needs no `output`:

```toml
[modules.MyAppTests]
testableImports = ["MyApp"]
sources = ["MyApp/**/*.swift", "Shared/**/*.swift"]
```

Globs select files by folder, not by target membership. If a folder also holds files the target doesn't compile,
narrow the glob or list those types in `exclude`. In a package, the build plugin can leave `sources` out instead,
to mock the files of the target, and in an Xcode project an `xcodeproj` table can name the target.

A mock also overrides the members its type inherits from the other protocols and classes in `sources`. A parent is found
as Swift finds it: in the type's own scope and the enclosing ones, written qualified or through a typealias in
`sources`. A parent found nowhere in `sources`, such as Swift's `Error`, or one named through a typealias declared in
another module, is declared outside them: the mock implements only the requirements that have default implementations,
and says so in a comment. A protocol refining one of the standard library's with requirements of its own, such as
`Identifiable`, `Comparable`, `Codable`, `Sequence` or `RawRepresentable`, gets a mock that doesn't conform: leave it
out with `exclude`, or mock a protocol that doesn't refine it.

### Imports

- term `imports`: Modules the generated file imports, such as `["Foundation"]`.
- term `publicImports`: Modules imported with `public import`, for mocks whose public API uses their types.
  Imports are internal by default in Swift 6.
- term `testableImports`: Modules imported with `@testable import`, which mocks of internal types need. If the
  mocked declarations use `@_spi(Group)`, these imports get the same groups, since a testable import doesn't make
  SPI visible.

The generated file always imports `Cuckoo`.

### Output

- term `output`: Where to write the module's mocks. A path with a file extension is one file; modules with the
  same `output` are joined into it. An existing directory, or a path with no extension, gets one file per source
  file, named after it; source files that share a name get their parent directories in front, such as `A_User`
  and `B_User` for `A/User.swift` and `B/User.swift`. The build plugin replaces `output` with a file in the build
  directory.
- term `filenameFormat`: For a directory `output`, the name of each file, with `{}` where the source file's name
  goes, such as `"{}Mocks"`. It must contain `{}`.

Two modules can't write the same file into one directory, even with names differing only in case: the run fails
and names them, and neither writes it. A directory output keeps the files of sources that were renamed or deleted,
so give the mocks a folder of their own, and clear it when sources move.

### Options

The `[modules.<Name>.options]` table:

- term `keepDocumentation`: Whether mocks keep the mocked declarations' doc comments, `true` by default. Other
  comments are always left out.
- term `protocolsOnly`: Mock protocols only, not classes. `false` by default.
- term `mockPrefix`, `mockSuffix`: Mocks are named `<mockPrefix><Type><mockSuffix>`, `MockGreeter` by default
  (`"Mock"` and `""`). Each may hold letters, digits and underscores; they can't both be empty, and the prefix
  can't start with a digit. `mockSuffix = "Stub"` with no prefix is refused, because the generated
  `<Type>Stub` classes already have those names.
- term `defaultIsolation`: The module's default actor isolation, `"MainActor"` or `"nonisolated"` (the default).
  The generator can't read build settings, so set this when the module builds with
  `.defaultIsolation(MainActor.self)` in SwiftPM, or Xcode's Default Actor Isolation setting: the mocks of types
  that state no isolation are then `@MainActor`, as the types are, and their stubbing proxies stub on the main
  actor, as verification does. A class conforming to `Error` is nonisolated, as Swift makes it. Swift also makes a
  class conforming to an imported protocol that refines `Sendable`, such as `URLSessionDelegate`, nonisolated,
  which the generator can't see: declare it `nonisolated class`. A module type used as a `Set` element or a
  dictionary key in a `nonisolated` or actor protocol needs a nonisolated conformance, `struct Item: nonisolated
  Hashable`, as any implementation of that protocol does.
- term `glob`: Whether `sources` are globs, `true` by default. With `false`, each is the path of one file, as in
  Cuckoo 2, and one that doesn't exist is a warning.
- term `omitHeaders`: Leave out the comment before each source file's mocks that names the file. `false` by
  default.
- term `enableInheritance`: Cuckoo 2's option, still accepted but without effect: a mock always overrides the
  members its type inherits from the protocols and classes in `sources`, as Cuckoo 2's default did.

### Running the generator yourself

The build plugin is the way to run the generator. To run it from the command line, as a pre-build script or
to look at what it writes, run `CuckooGenerator` and pass the Cuckoofile:

```sh
swift run --package-path path/to/Cuckoo CuckooGenerator --configuration Cuckoofile.toml --verbose
```

`CuckooGenerator` is an executable product wherever Cuckoo builds the generator from source: in a clone, or in a
package that depends on a branch or a commit, which runs it with `swift run CuckooGenerator`. A release's manifest
uses the prebuilt generator and declares no generator target or product, so for a release run the generator inside
its `CuckooGenerator.artifactbundle.zip`.

Outside the plugin nothing passes the generator a target's files, so each module needs its own `sources`, and an
`output`, its own or the top-level one, to write to. `--verbose` prints each module's settings as the generator reads
them.
