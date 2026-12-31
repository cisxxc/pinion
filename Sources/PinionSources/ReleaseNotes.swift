import Foundation

/// Release notes as people read them. Projects write them in Markdown, often with parts that only make sense on GitHub.
public enum ReleaseNotes {
    /// - Returns: Plain text with `•` for lists. Nil if nothing is left.
    public static func plain(_ markdown: String) -> String? {
        var text = markdown.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        text = text.replacing("<!--(?s:.*?)-->", "").replacing("(?i)<br ?/?>|</p>", "\n").replacing("(?i)</?[a-z][a-z0-9]*(\\s[^<>]*)?/?>", "")
        for (code, character) in [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&amp;", "&")] {
            text = text.replacingOccurrences(of: code, with: character)
        }

        var lines: [String] = []
        for var line in text.components(separatedBy: "\n") {
            line = line.replacing("\\s+$", "").replacing("^\\s*(> ?)+", "")
            let bare = line.trimmingCharacters(in: .whitespaces)
            // Fences, dividers, the kind of a quote, and what GitHub adds by itself.
            if bare.hasPrefix("```") || bare.matches("^([-*_] ?){3,}$|^=+$|^\\|?[-:| ]*-{3,}[-:| ]*$|^\\[!\\w+\\]$") { continue }
            if bare.matches("(?i)^[-*]?\\s*(\\*\\*)?full changelog(\\*\\*)?:?|^#* *new contributors$|made their first contribution in https?://") { continue }

            let isTitle = bare.matches("^#{1,6}\\s")
            line = line.replacing("^\\s*#{1,6}\\s+", "").replacing("^\\*\\*([^*]+)\\*\\*:?$", "$1")
            line = line.replacing("^(\\s*)[-*+]\\s+(\\[[ xX]\\]\\s+)?", "$1• ").replacing("^\\t+| {3,}(?=• )", "  ")
            line = line.replacing("!\\[[^\\]]*\\](\\([^)]*\\)|\\[[^\\]]*\\])", "").replacing("\\[([^\\]]+)\\](\\([^)]*\\)|\\[[^\\]]*\\])", "$1")
            line = line.replacing(" (by @[\\w\\[\\]-]+ )?in https?://\\S+/pull/\\d+$", "")
            line = line.replacing("(\\*\\*|__)(?=\\S)(.+?)\\1", "$2").replacing("(?<![\\w*])\\*(?=\\S)([^*]+)\\*(?![\\w*])", "$1").replacing("`+", "")
            line = line.replacing("\\\\([-*_#\\[\\]()!.`~])", "$1").replacing("\\s+$", "")

            if line.trimmingCharacters(in: .whitespaces).matches("^•?$") {
                if lines.last?.isEmpty == false { lines.append("") }
            } else {
                if isTitle, lines.last?.isEmpty == false { lines.append("") }
                lines.append(line)
            }
        }
        let result = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return result.isEmpty ? nil : result
    }

    /// Which lines of plain notes are titles: short ones with a list under them.
    public static func titles(in lines: [String]) -> Set<Int> {
        Set(lines.indices.filter { index in
            let line = lines[index].trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, line.count <= 60, !line.hasPrefix("•") else { return false }
            return lines[(index + 1)...].first { !$0.isEmpty }?.trimmingCharacters(in: .whitespaces).hasPrefix("•") == true
        })
    }
}

extension String {
    fileprivate func replacing(_ pattern: String, _ replacement: String) -> String {
        replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
    }

    fileprivate func matches(_ pattern: String) -> Bool { range(of: pattern, options: .regularExpression) != nil }
}
