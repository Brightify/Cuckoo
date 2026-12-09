import Foundation

// The plugin's reading of a Cuckoofile, line by line: a plugin can't depend on a TOML parser. The generator's tests
// link this file too (Generator/Tests/CuckoofileScan.swift), since a test target can't depend on a plugin.

/// A target as the unused-entry check sees it: its name, whether it depends on Cuckoo, as a target compiling mocks
/// does, and the modules it depends on directly.
struct ScannedTarget {
    var name: String
    var dependsOnCuckoo: Bool
    var dependencies: [String]
}

/// The names a Cuckoofile entry can generate for: the targets that depend on Cuckoo, as the ones compiling mocks do,
/// and their direct dependencies. A module those reach only through another one isn't among them, as the plugin
/// generates only for its target's direct dependencies.
func usableEntryNames(of targets: [ScannedTarget]) -> Set<String> {
    Set(targets.filter(\.dependsOnCuckoo).flatMap { [$0.name] + $0.dependencies })
}

/// The warning for the Cuckoofile's entries that no target can use, as a misspelled `[modules.Netwrk]` is, or nil
/// when every entry names a target, or a module that a target depending on Cuckoo depends on directly: the plugin
/// generates only for its target's direct dependencies. Every plugin run sees every target, so each warns about the
/// same entries.
///
/// - Parameter moduleNames: the module name of each target whose module is named otherwise, as `My-Core`'s is
///   `My_Core`: an entry is named after the module, so one named after such a target is told which name to use.
func unusedCuckoofileEntriesWarning(entries: Set<String>, usableNames: Set<String>, moduleNames: [String: String] = [:]) -> String? {
    let unused = entries.subtracting(usableNames).sorted()
    guard !unused.isEmpty else { return nil }
    let renamed = unused.compactMap { entry in moduleNames[entry].map { (entry, $0) } }.filter { usableNames.contains($0.1) }
    let named = unused.filter { moduleNames[$0].map(usableNames.contains) != true }
    let renames = renamed.map { entry, module in
        "The entry '\(entry)' names a target whose module is '\(module)': an entry is named after the module, [modules.\(module)]."
    }
    guard !named.isEmpty else { return renames.joined(separator: " ") }
    let list = named.map { "'\($0)'" }.joined(separator: ", ")
    let warning = "The Cuckoofile's \(named.count == 1 ? "entry" : "entries") \(list) \(named.count == 1 ? "names" : "name") no target, and no module "
        + "that a target using Cuckoo depends on directly, so \(named.count == 1 ? "it generates" : "they generate") nothing. "
        + "Rename \(named.count == 1 ? "it" : "them") after one, or make the module a direct dependency of the test target: "
        + "one it reaches only through another module gets no mocks."
    return ([warning] + renames).joined(separator: " ")
}

/// The names of the Cuckoofile's entries: `App` for `[modules.App]`, `[modules.App.options]`, a dotted
/// `modules.App.sources = …` key, or an `App = { … }` key in a `[modules]` table. Like
/// ``cuckoofileEntry(named:listsSourcesIn:)``, it reads the lines rather than the TOML.
func cuckoofileModuleNames(in configuration: String) -> Set<String> {
    var names: Set<String> = []
    for line in cuckoofileKeyLines(configuration) where line.key.first == "modules" {
        if line.key.count >= 2 {
            names.insert(line.key[1])
        } else if line.key.count == 1 {
            // The whole table on one line, `modules = { App = { … }, Core = { … } }`.
            names.formUnion(inlineTableKeys(withoutComment(line.value)))
        }
    }
    return names
}

/// The keys at the top level of an inline table, `{ App = { … }, "My App" = { … } }`: `App` and `My App`.
func inlineTableKeys(_ value: Substring) -> [String] {
    var keys: [String] = []
    var depth = 0
    var quote: Character?
    var isEscaped = false
    var keyStart: Substring.Index?
    for index in value.indices {
        let character = value[index]
        if let open = quote {
            if isEscaped {
                isEscaped = false
            } else if open == "\"", character == "\\" {
                isEscaped = true
            } else if character == open {
                quote = nil
            }
            continue
        }
        switch character {
        case "\"", "'":
            quote = character
        case "{", "[":
            depth += 1
            if depth == 1, character == "{" { keyStart = value.index(after: index) }
        case "}", "]":
            depth -= 1
        case ",":
            if depth == 1 { keyStart = value.index(after: index) }
        case "=":
            if depth == 1, let start = keyStart {
                keys.append(tomlKeySegments(value[start..<index], endingAt: "=").first ?? "")
                keyStart = nil
            }
        default:
            break
        }
    }
    return keys.filter { !$0.isEmpty }
}

/// Whether the Cuckoofile entry `name` lists its own `sources`, or an `xcodeproj` target to read them from as in
/// Cuckoo 2, in a `[modules.name]` table, a `[modules.name.sources]` or `[modules.name.xcodeproj]` table, a dotted
/// `modules.name.sources` or `sources.Module` key or an inline table. It reads the lines rather than the TOML, since
/// a plugin can't depend on a parser; a wrong yes only costs a generator run.
func cuckoofileEntry(named name: String, listsSourcesIn configuration: String) -> Bool {
    let keys = ["sources", "xcodeproj"]
    return cuckoofileKeyLines(configuration).contains { line in
        // An inline table, `App = { sources = [...] }`, or the whole `modules` table on one line, counts if it
        // mentions `sources` or `xcodeproj` at all.
        keys.contains { line.key.starts(with: ["modules", name, $0]) }
            || ((line.key == ["modules", name] || line.key == ["modules"]) && keys.contains { withoutComment(line.value).contains($0) })
    }
}

/// A Cuckoofile entry's `xcodeproj` table, Cuckoo 2's way of mocking an Xcode target's files: the target, and the
/// path, relative to the Cuckoofile, of the folder that holds the project or of its `.xcodeproj`.
struct CuckoofileXcodeproj: Equatable {
    var target: String?
    var path: String?
}

/// The entries' `xcodeproj` tables, by entry: a `[modules.App.xcodeproj]` table, dotted `modules.App.xcodeproj.target`
/// keys, or an inline `xcodeproj = { target = "App" }`. A table inside a one-line entry, `App = { xcodeproj = … }`,
/// isn't read; the generator then says it got no files for it.
func cuckoofileXcodeprojs(in configuration: String) -> [String: CuckoofileXcodeproj] {
    var tables: [String: CuckoofileXcodeproj] = [:]
    for line in cuckoofileKeyLines(configuration) where line.key.count >= 3 && line.key[0] == "modules" && line.key[2] == "xcodeproj" {
        var table = tables[line.key[1]] ?? CuckoofileXcodeproj()
        switch line.key.dropFirst(3).first {
        case nil:
            let values = inlineTableStringValues(withoutComment(line.value))
            table.target = values["target"] ?? table.target
            table.path = values["path"] ?? table.path
        case "target" where line.key.count == 4:
            table.target = tomlStringLiteral(line.value)?.value
        case "path" where line.key.count == 4:
            table.path = tomlStringLiteral(line.value)?.value
        default:
            break
        }
        tables[line.key[1]] = table
    }
    return tables
}

/// Whether an `xcodeproj` table's `path` names the Xcode project `projectName` in `projectDirectory`, the folder of
/// the Cuckoofile the plugin reads: no `path`, a path to that folder, or one to its `<projectName>.xcodeproj`. A
/// path to another project doesn't: the plugin only sees the targets of the project it builds.
func xcodeprojPath(_ path: String?, namesProject projectName: String, in projectDirectory: URL) -> Bool {
    guard let path else { return true }
    func standardized(_ url: URL) -> String {
        var path = url.standardizedFileURL.path(percentEncoded: false)
        while path.count > 1 && path.hasSuffix("/") {
            path.removeLast()
        }
        return path
    }
    let expanded = (path as NSString).expandingTildeInPath
    let url = expanded.hasPrefix("/") ? URL(filePath: expanded) : projectDirectory.appending(path: expanded)
    let resolved = standardized(url)
    let directory = standardized(projectDirectory)
    return resolved == directory || resolved == directory + "/" + projectName + ".xcodeproj"
}

/// The string at the start of `text`, after any spaces, in double or single quotes, and the index after its closing
/// quote; nil if there's none.
func tomlStringLiteral(_ text: Substring) -> (value: String, end: Substring.Index)? {
    let text = text.drop { $0 == " " || $0 == "\t" }
    guard let quote = text.first, quote == "\"" || quote == "'" else { return nil }
    var value = ""
    var index = text.index(after: text.startIndex)
    while index < text.endIndex {
        let character = text[index]
        if character == quote {
            return (value, text.index(after: index))
        }
        // A basic string's backslash escapes the character after it; a literal one, in single quotes, has none.
        if quote == "\"", character == "\\" {
            let escaped = text.index(after: index)
            guard escaped < text.endIndex else { return nil }
            switch text[escaped] {
            case "n": value.append("\n")
            case "t": value.append("\t")
            default: value.append(text[escaped])
            }
            index = text.index(after: escaped)
            continue
        }
        value.append(character)
        index = text.index(after: index)
    }
    return nil
}

/// The string values at the top level of an inline table, `{ target = "App", path = "." }`, by key.
func inlineTableStringValues(_ value: Substring) -> [String: String] {
    var values: [String: String] = [:]
    var depth = 0
    var keyStart: Substring.Index?
    var index = value.startIndex
    while index < value.endIndex {
        let character = value[index]
        switch character {
        case "\"", "'":
            // A quoted key, which `tomlKeySegments` reads with the rest of the key, or a value that isn't read.
            guard let string = tomlStringLiteral(value[index...]) else { return values }
            index = string.end
            continue
        case "{", "[":
            depth += 1
            if depth == 1, character == "{" { keyStart = value.index(after: index) }
        case "}", "]":
            depth -= 1
        case ",":
            if depth == 1 { keyStart = value.index(after: index) }
        case "=":
            if depth == 1, let start = keyStart {
                let key = tomlKeySegments(value[start..<index], endingAt: "=").first ?? ""
                keyStart = nil
                if let string = tomlStringLiteral(value[value.index(after: index)...]) {
                    values[key] = string.value
                    index = string.end
                    continue
                }
            }
        default:
            break
        }
        index = value.index(after: index)
    }
    return values
}

/// Whether a line inside a multi-line string closes it: three of its quotes in a row, which up to two more may come
/// before, as in `x""""`. In a basic string, `"""`, a backslash escapes the character after it, so `\"""` is an
/// escaped quote and two more, while `\\"""` is an escaped backslash and the delimiter.
func closesMultilineString(_ line: Substring, delimiter: Character) -> Bool {
    var index = line.startIndex
    while index < line.endIndex {
        let character = line[index]
        if delimiter == "\"", character == "\\" {
            index = line.index(index, offsetBy: 2, limitedBy: line.endIndex) ?? line.endIndex
            continue
        }
        guard character == delimiter else {
            index = line.index(after: index)
            continue
        }
        let run = line[index...].prefix { $0 == delimiter }
        if run.count >= 3 {
            return true
        }
        index = run.endIndex
    }
    return false
}

/// Each table header and key of a Cuckoofile, as the full key it defines (a key inside a table is prefixed with
/// the table's name), and the text after a key's `=`.
func cuckoofileKeyLines(_ configuration: String) -> [(key: [String], value: Substring)] {
    var lines: [(key: [String], value: Substring)] = []
    var table: [String] = []
    var multilineDelimiter: String?
    for line in configuration.split(whereSeparator: \.isNewline) {
        // Lines inside a multi-line string are its text, not keys.
        if let delimiter = multilineDelimiter {
            if closesMultilineString(line, delimiter: delimiter.first ?? "\"") {
                multilineDelimiter = nil
            }
            continue
        }
        // Only a delimiter in the line's TOML counts, not one in a comment or a one-line string.
        multilineDelimiter = openMultilineDelimiter(in: line)
        let line = line.drop { $0 == " " || $0 == "\t" }
        if line.first == "[" {
            table = tomlKeySegments(line.drop { $0 == "[" }, endingAt: "]")
            lines.append((table, ""))
        } else if line.first != "#", let (key, value) = tomlKeyAndValue(line) {
            lines.append((table + key, value))
        }
    }
    return lines
}

/// The delimiter of a multi-line string the line opens and doesn't close, `\"\"\"` or `'''`, or nil: three quotes
/// inside a one-line string, as in `'\"\"\"'`, are its text, and so is a `#` inside a string; one outside every
/// string starts a comment.
private func openMultilineDelimiter(in code: Substring) -> String? {
    var index = code.startIndex
    var open: String?
    while index < code.endIndex {
        let rest = code[index...]
        if let delimiter = open {
            // Inside a multi-line string, a basic one's backslash escapes what follows.
            if delimiter == "\"\"\"", rest.first == "\\" {
                index = code.index(index, offsetBy: 2, limitedBy: code.endIndex) ?? code.endIndex
            } else if rest.hasPrefix(delimiter) {
                open = nil
                index = code.index(index, offsetBy: 3)
            } else {
                index = code.index(after: index)
            }
            continue
        }
        if rest.first == "#" {
            break
        } else if rest.hasPrefix("\"\"\"") || rest.hasPrefix("'''") {
            open = String(rest.prefix(3))
            index = code.index(index, offsetBy: 3)
        } else if let quote = rest.first, quote == "\"" || quote == "'" {
            // A one-line string, to its closing quote.
            index = code.index(after: index)
            while index < code.endIndex, code[index] != quote {
                if quote == "\"", code[index] == "\\" { index = code.index(index, offsetBy: 2, limitedBy: code.endIndex) ?? code.endIndex; continue }
                index = code.index(after: index)
            }
            index = index < code.endIndex ? code.index(after: index) : index
        } else {
            index = code.index(after: index)
        }
    }
    return open
}

/// A line up to its `#` comment, if it has one outside quotes.
private func withoutComment(_ line: Substring) -> Substring {
    var quote: Character?
    var isEscaped = false
    for index in line.indices {
        let character = line[index]
        if let open = quote {
            // A basic string, in double quotes, escapes with a backslash; a literal one, in single quotes, doesn't.
            if isEscaped {
                isEscaped = false
            } else if open == "\"", character == "\\" {
                isEscaped = true
            } else if character == open {
                quote = nil
            }
        } else if character == "\"" || character == "'" {
            quote = character
        } else if character == "#" {
            return line[..<index]
        }
    }
    return line
}

/// The segments of a TOML key that runs until `terminator` outside quotes: `modules."My App".options` is
/// `["modules", "My App", "options"]`. Dots outside quotes separate segments, whitespace outside quotes is
/// dropped, and a quoted segment keeps its contents.
func tomlKeySegments(_ text: Substring, endingAt terminator: Character) -> [String] {
    var segments: [String] = []
    var current = ""
    var quote: Character?
    var isEscaped = false
    for character in text {
        if let open = quote {
            // A basic string's backslash escapes the character after it, as in `"Shop \"Tests\""`.
            if isEscaped {
                current.append(character)
                isEscaped = false
            } else if open == "\"", character == "\\" {
                isEscaped = true
            } else if character == open {
                quote = nil
            } else {
                current.append(character)
            }
            continue
        }
        switch character {
        case terminator:
            return segments + [current]
        case "\"", "'":
            quote = character
        case ".":
            segments.append(current)
            current = ""
        case " ", "\t":
            continue
        default:
            current.append(character)
        }
    }
    return segments + [current]
}

/// A `key = value` line's key segments and the text after its `=`, or nil when the line has no `=` outside quotes.
private func tomlKeyAndValue(_ line: Substring) -> (key: [String], value: Substring)? {
    var quote: Character?
    for index in line.indices {
        let character = line[index]
        if let open = quote {
            if character == open { quote = nil }
        } else if character == "\"" || character == "'" {
            quote = character
        } else if character == "=" {
            return (tomlKeySegments(line[..<index], endingAt: "="), line[line.index(after: index)...])
        }
    }
    return nil
}
