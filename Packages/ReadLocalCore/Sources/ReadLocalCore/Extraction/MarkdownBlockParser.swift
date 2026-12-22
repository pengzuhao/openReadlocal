import Foundation

public enum MarkdownBlockParser {
    public static func parse(_ markdown: String) -> [ReaderBlock] {
        let lines = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")

        var blocks: [ReaderBlock] = []
        var nextID = 0
        var i = 0

        func emit(_ block: ReaderBlock) {
            blocks.append(block)
            nextID += 1
        }

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                i += 1
                continue
            }

            // Fenced code block (``` or ````)
            if trimmed.hasPrefix("```") {
                let fencePrefix = trimmed.hasPrefix("````") ? "````" : "```"
                let langRaw = String(trimmed.dropFirst(fencePrefix.count)).trimmingCharacters(in: .whitespaces)
                let language = langRaw.isEmpty ? nil : langRaw
                i += 1
                var codeLines: [String] = []
                while i < lines.count {
                    let candidate = lines[i].trimmingCharacters(in: .whitespaces)
                    if candidate.hasPrefix(fencePrefix) {
                        i += 1
                        break
                    }
                    codeLines.append(lines[i])
                    i += 1
                }
                emit(.codeBlock(id: nextID, language: language, code: codeLines.joined(separator: "\n")))
                continue
            }

            // Horizontal divider
            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                emit(.divider(id: nextID))
                i += 1
                continue
            }

            // Heading
            if let heading = parseHeading(trimmed) {
                emit(.heading(id: nextID, level: heading.level, text: heading.text))
                i += 1
                continue
            }

            // Markdown table (header row + separator row)
            if trimmed.hasPrefix("|"),
               i + 1 < lines.count,
               isTableSeparatorRow(lines[i + 1]) {
                let headers = parseTableRow(trimmed)
                i += 2
                var rows: [[String]] = []
                while i < lines.count {
                    let rowTrimmed = lines[i].trimmingCharacters(in: .whitespaces)
                    guard rowTrimmed.hasPrefix("|") else { break }
                    rows.append(parseTableRow(rowTrimmed))
                    i += 1
                }
                emit(.table(id: nextID, table: MarkdownTable(headers: headers, rows: rows)))
                continue
            }

            // Blockquote
            if trimmed.hasPrefix(">") {
                var quoteLines: [String] = []
                while i < lines.count {
                    let q = lines[i].trimmingCharacters(in: .whitespaces)
                    guard q.hasPrefix(">") else { break }
                    let content = String(q.dropFirst()).trimmingCharacters(in: .whitespaces)
                    quoteLines.append(content)
                    i += 1
                }
                emit(.blockquote(id: nextID, text: quoteLines.joined(separator: "\n")))
                continue
            }

            // Unordered list
            if isUnorderedListItem(trimmed) {
                var items: [String] = []
                while i < lines.count {
                    let itemTrimmed = lines[i].trimmingCharacters(in: .whitespaces)
                    guard isUnorderedListItem(itemTrimmed) else { break }
                    items.append(String(itemTrimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces))
                    i += 1
                }
                emit(.unorderedList(id: nextID, items: items))
                continue
            }

            // Ordered list
            if let firstOrdered = parseOrderedListItem(trimmed) {
                var items: [String] = [firstOrdered]
                i += 1
                while i < lines.count {
                    let itemTrimmed = lines[i].trimmingCharacters(in: .whitespaces)
                    guard let parsedItem = parseOrderedListItem(itemTrimmed) else { break }
                    items.append(parsedItem)
                    i += 1
                }
                emit(.orderedList(id: nextID, items: items))
                continue
            }

            // Paragraph
            var paraLines: [String] = [trimmed]
            i += 1
            while i < lines.count {
                let nextTrimmed = lines[i].trimmingCharacters(in: .whitespaces)
                if nextTrimmed.isEmpty
                    || nextTrimmed.hasPrefix("```")
                    || nextTrimmed.hasPrefix("#")
                    || nextTrimmed.hasPrefix(">")
                    || nextTrimmed.hasPrefix("|")
                    || nextTrimmed == "---"
                    || isUnorderedListItem(nextTrimmed)
                    || parseOrderedListItem(nextTrimmed) != nil {
                    break
                }
                paraLines.append(nextTrimmed)
                i += 1
            }
            emit(.paragraph(id: nextID, text: paraLines.joined(separator: " ")))
        }

        return blocks
    }

    private static func parseHeading(_ line: String) -> (level: Int, text: String)? {
        var hashes = 0
        for ch in line {
            if ch == "#" {
                hashes += 1
            } else {
                break
            }
        }
        guard (1...6).contains(hashes) else { return nil }
        let remainder = line.dropFirst(hashes)
        guard remainder.first == " " else { return nil }
        return (hashes, remainder.trimmingCharacters(in: .whitespaces))
    }

    private static func isUnorderedListItem(_ line: String) -> Bool {
        line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("+ ")
    }

    private static func parseOrderedListItem(_ line: String) -> String? {
        guard let dotIndex = line.firstIndex(of: ".") else { return nil }
        let prefix = line[..<dotIndex]
        guard !prefix.isEmpty, prefix.allSatisfy(\.isNumber) else { return nil }
        let afterDot = line.index(after: dotIndex)
        guard afterDot < line.endIndex, line[afterDot] == " " else { return nil }
        return String(line[line.index(after: afterDot)...]).trimmingCharacters(in: .whitespaces)
    }

    private static func isTableSeparatorRow(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("|") else { return false }
        let cells = parseTableRow(trimmed)
        guard !cells.isEmpty else { return false }
        return cells.allSatisfy { cell in
            let stripped = cell.replacingOccurrences(of: ":", with: "").replacingOccurrences(of: "-", with: "").trimmingCharacters(in: .whitespaces)
            return stripped.isEmpty && cell.contains("-")
        }
    }

    private static func parseTableRow(_ line: String) -> [String] {
        var trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("|") { trimmed.removeFirst() }
        if trimmed.hasSuffix("|") { trimmed.removeLast() }
        return trimmed
            .components(separatedBy: "|")
            .map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\\|", with: "|") }
    }
}
