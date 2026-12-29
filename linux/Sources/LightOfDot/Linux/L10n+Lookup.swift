import Foundation

/// How the texts of `Generated/L10n.swift` are looked up: in the language the desktop is in when the source
/// has it, otherwise in the source language. Values are filled in the same way in every language.
extension L10n {
    /// The language the texts are in. It follows the desktop's language, as the environment gives it.
    static let languageTag = choose(preferredLanguages(ProcessInfo.processInfo.environment))

    /// What the environment asks for, most wanted first, the way gettext reads it: `LANGUAGE` is a list, and
    /// after it the first of `LC_ALL`, `LC_MESSAGES` and `LANG` that is set counts.
    static func preferredLanguages(_ environment: [String: String]) -> [String] {
        var wanted: [String] = []
        if let list = environment["LANGUAGE"], !list.isEmpty {
            wanted += list.split(separator: ":").map(String.init)
        }
        for name in ["LC_ALL", "LC_MESSAGES", "LANG"] {
            if let value = environment[name], !value.isEmpty {
                wanted.append(value)
                break
            }
        }
        return wanted
    }

    /// The first of `wanted` the source has texts in: `ro_MD.UTF-8` finds `ro-MD`, or else `ro`. A language
    /// the source does not have falls back to the source language.
    static func choose(_ wanted: [String]) -> String {
        for raw in wanted {
            // "ro_MD.UTF-8@latin" is the language "ro-MD".
            let tag = raw.prefix { $0 != "." && $0 != "@" }.replacingOccurrences(of: "_", with: "-").lowercased()
            guard !tag.isEmpty else { continue }
            if let exact = tables.keys.first(where: { $0.lowercased() == tag }) {
                return exact
            }
            let primary = tag.split(separator: "-").first.map(String.init) ?? tag
            if let close = tables.keys.sorted().first(where: { $0.lowercased().split(separator: "-").first.map(String.init) == primary }) {
                return close
            }
        }
        return sourceLanguage
    }

    static func text(_ key: String) -> String {
        lookup(key) ?? key
    }

    /// The text with `{name}` replaced by the value of that name.
    static func text(_ key: String, _ values: [String: String]) -> String {
        fill(text(key), values)
    }

    /// The text in the plural form `count` takes, with the number filled in.
    static func plural(_ key: String, _ name: String, _ count: Int) -> String {
        let text = lookup(key + "/" + pluralForm(languageTag, count)) ?? lookup(key + "/other") ?? key
        return fill(text, [name: String(count)])
    }

    /// The plural form a whole number takes in a language, as the Unicode plural rules name the forms.
    /// Languages not listed here count the way English does. The same table as in the Windows app.
    static func pluralForm(_ language: String, _ count: Int) -> String {
        let n = count.magnitude
        let primary = language.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? ""
        switch primary {
        case "fr", "pt":
            return n <= 1 ? "one" : "other"
        case "ro":
            if n == 1 { return "one" }
            return n == 0 || (1...19).contains(n % 100) ? "few" : "other"
        case "ru", "uk":
            if n % 10 == 1, n % 100 != 11 { return "one" }
            return (2...4).contains(n % 10) && !(12...14).contains(n % 100) ? "few" : "many"
        case "pl":
            if n == 1 { return "one" }
            return (2...4).contains(n % 10) && !(12...14).contains(n % 100) ? "few" : "many"
        case "ja", "zh", "ko", "tr":
            return "other"
        default:
            return n == 1 ? "one" : "other"
        }
    }

    private static func lookup(_ key: String) -> String? {
        tables[languageTag]?[key] ?? tables[sourceLanguage]?[key]
    }

    /// Replaces every `{name}` that has a value. Anything else in braces stays as it is written.
    static func fill(_ text: String, _ values: [String: String]) -> String {
        guard text.contains("{") else { return text }
        var result = ""
        var rest = Substring(text)
        while let open = rest.firstIndex(of: "{") {
            result += rest[..<open]
            let after = rest.index(after: open)
            guard let close = rest[after...].firstIndex(of: "}") else {
                rest = rest[open...]
                break
            }
            let name = String(rest[after..<close])
            if let value = values[name] {
                result += value
            } else {
                result += rest[open...close]
            }
            rest = rest[rest.index(after: close)...]
        }
        return result + rest
    }
}
