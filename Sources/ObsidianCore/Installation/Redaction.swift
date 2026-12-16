import Foundation

/// Hides who the user is in files meant to be shared: the home folder becomes
/// `~` and the account name in a Mac or Windows path becomes `<user>`.
enum Redaction {
    static func apply(_ text: String, home: String = Paths.home.path,
                      names: Set<String> = [Paths.home.lastPathComponent, NSUserName()]) -> String {
        // Only the whole name: /Users/alexander and /Users/alex.old are other
        // folders, but a sentence may end right after /Users/alex.
        let end = #"(?![\w-]|\.[\w-])"#
        var result = home.count > 1 ? replace(NSRegularExpression.escapedPattern(for: home) + end, in: text, with: "~") : text
        // Wine writes the same folder as Z:\Users\<name>, also with doubled
        // backslashes and in lower case.
        for name in names where !name.isEmpty {
            let pattern = #"(?i)([\\/]users[\\/]+)"# + NSRegularExpression.escapedPattern(for: name) + end
            result = replace(pattern, in: result, with: "$1<user>")
        }
        return result
    }

    private static func replace(_ pattern: String, in text: String, with template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        return regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
    }

    static func write(_ data: Data, to destination: URL) throws {
        try destination.parent.makeDirectory()
        try Data(apply(String(decoding: data, as: UTF8.self)).utf8).write(to: destination)
    }
}
