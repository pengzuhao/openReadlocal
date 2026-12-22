import SwiftUI

enum SyntaxHighlighter {
    private static let sharedKeywords: Set<String> = [
        "func", "fn", "def", "class", "struct", "enum", "actor", "protocol", "interface", "trait",
        "extension", "impl", "let", "var", "const", "mut", "static", "public", "private", "internal",
        "fileprivate", "open", "final", "override", "async", "await", "throws", "throw", "try", "catch",
        "return", "if", "else", "guard", "switch", "case", "default", "for", "while", "repeat", "in",
        "break", "continue", "import", "export", "from", "package", "type", "chan", "go", "defer",
        "select", "range", "match", "pub", "use", "mod", "where", "true", "false", "nil", "null",
        "None", "True", "False", "self", "Self", "super", "init", "deinit", "some", "any",
        "SELECT", "FROM", "WHERE", "CREATE", "INDEX", "USING", "INSERT", "INTO", "VALUES", "UPDATE",
        "DELETE", "JOIN", "ON", "GROUP", "BY", "ORDER", "LIMIT", "AS", "AND", "OR", "NOT"
    ]

    static func highlight(_ code: String, language: String?, isDarkSurface: Bool) -> AttributedString {
        var result = AttributedString()

        let baseColor: Color = isDarkSurface ? Color(red: 0.90, green: 0.92, blue: 0.96) : Color(red: 0.14, green: 0.16, blue: 0.21)
        let keywordColor: Color = isDarkSurface ? Color(red: 0.78, green: 0.56, blue: 0.98) : Color(red: 0.58, green: 0.14, blue: 0.68)
        let stringColor: Color = isDarkSurface ? Color(red: 0.60, green: 0.86, blue: 0.56) : Color(red: 0.12, green: 0.50, blue: 0.22)
        let commentColor: Color = isDarkSurface ? Color(red: 0.52, green: 0.57, blue: 0.66) : Color(red: 0.45, green: 0.50, blue: 0.56)
        let numberColor: Color = isDarkSurface ? Color(red: 0.96, green: 0.72, blue: 0.44) : Color(red: 0.74, green: 0.36, blue: 0.05)
        let typeColor: Color = isDarkSurface ? Color(red: 0.44, green: 0.80, blue: 0.96) : Color(red: 0.08, green: 0.42, blue: 0.68)

        let usesHashComment = ["python", "bash", "yaml", "ruby", "shell"].contains(language?.lowercased() ?? "")
        let usesDashComment = (language?.lowercased() == "sql")

        let lines = code.components(separatedBy: "\n")
        for (lineIndex, line) in lines.enumerated() {
            if lineIndex > 0 {
                result.append(AttributedString("\n"))
            }

            var idx = line.startIndex
            while idx < line.endIndex {
                let remaining = line[idx...]

                // Single-line comments
                if remaining.hasPrefix("//")
                    || (usesHashComment && remaining.hasPrefix("#"))
                    || (usesDashComment && remaining.hasPrefix("--")) {
                    var comment = AttributedString(String(remaining))
                    comment.foregroundColor = commentColor
                    result.append(comment)
                    break
                }

                // Quoted string literal
                let ch = line[idx]
                if ch == "\"" || ch == "'" {
                    let quote = ch
                    var end = line.index(after: idx)
                    var escaped = false
                    while end < line.endIndex {
                        let cur = line[end]
                        if escaped {
                            escaped = false
                        } else if cur == "\\" {
                            escaped = true
                        } else if cur == quote {
                            end = line.index(after: end)
                            break
                        }
                        end = line.index(after: end)
                    }
                    var strAttr = AttributedString(String(line[idx..<end]))
                    strAttr.foregroundColor = stringColor
                    result.append(strAttr)
                    idx = end
                    continue
                }

                // Numbers
                if ch.isNumber {
                    var end = line.index(after: idx)
                    while end < line.endIndex && (line[end].isNumber || line[end] == "." || line[end] == "_" || line[end] == "x") {
                        end = line.index(after: end)
                    }
                    var numAttr = AttributedString(String(line[idx..<end]))
                    numAttr.foregroundColor = numberColor
                    result.append(numAttr)
                    idx = end
                    continue
                }

                // Identifiers / keywords / types
                if ch.isLetter || ch == "_" || ch == "@" {
                    var end = line.index(after: idx)
                    while end < line.endIndex && (line[end].isLetter || line[end].isNumber || line[end] == "_") {
                        end = line.index(after: end)
                    }
                    let token = String(line[idx..<end])
                    var tokenAttr = AttributedString(token)
                    if sharedKeywords.contains(token) || token.hasPrefix("@") {
                        tokenAttr.foregroundColor = keywordColor
                    } else if let first = token.first, first.isUppercase, token.count > 1 {
                        tokenAttr.foregroundColor = typeColor
                    } else {
                        tokenAttr.foregroundColor = baseColor
                    }
                    result.append(tokenAttr)
                    idx = end
                    continue
                }

                // Punctuation / whitespace
                let next = line.index(after: idx)
                var plain = AttributedString(String(line[idx..<next]))
                plain.foregroundColor = baseColor
                result.append(plain)
                idx = next
            }
        }

        return result
    }
}
