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

            // Fenced code block (3+ backticks or 3+ tildes)
            if let fence = parseCodeFenceOpen(trimmed) {
                i += 1
                var codeLines: [String] = []
                while i < lines.count {
                    let candidate = lines[i].trimmingCharacters(in: .whitespaces)
                    if isCodeFenceClose(candidate, marker: fence.marker, minCount: fence.count) {
                        i += 1
                        break
                    }
                    codeLines.append(lines[i])
                    i += 1
                }
                emit(.codeBlock(id: nextID, language: fence.language, code: codeLines.joined(separator: "\n")))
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

            // Standalone image line
            if let image = parseStandaloneImage(trimmed) {
                emit(.image(id: nextID, url: image.url, alt: image.alt))
                i += 1
                continue
            }

            // Paragraph (with inline image extraction if present)
            var paraLines: [String] = [trimmed]
            i += 1
            while i < lines.count {
                let nextTrimmed = lines[i].trimmingCharacters(in: .whitespaces)
                if nextTrimmed.isEmpty
                    || parseCodeFenceOpen(nextTrimmed) != nil
                    || parseHeading(nextTrimmed) != nil
                    || nextTrimmed.hasPrefix(">")
                    || (nextTrimmed.hasPrefix("|") && i + 1 < lines.count && isTableSeparatorRow(lines[i + 1]))
                    || nextTrimmed == "---"
                    || nextTrimmed == "***"
                    || nextTrimmed == "___"
                    || isUnorderedListItem(nextTrimmed)
                    || parseOrderedListItem(nextTrimmed) != nil
                    || parseStandaloneImage(nextTrimmed) != nil {
                    break
                }
                paraLines.append(nextTrimmed)
                i += 1
            }

            let joinedParagraph = paraLines.joined(separator: " ")
            let segments = splitInlineImages(from: joinedParagraph)
            for segment in segments {
                switch segment {
                case .text(let text):
                    let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !cleaned.isEmpty {
                        emit(.paragraph(id: nextID, text: cleaned))
                    }
                case .image(let url, let alt):
                    emit(.image(id: nextID, url: url, alt: alt))
                }
            }
        }

        return blocks
    }

    private enum InlineSegment {
        case text(String)
        case image(url: String, alt: String)
    }

    private static func parseStandaloneImage(_ line: String) -> (url: String, alt: String)? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("![") else { return nil }
        guard let parsed = parseImageToken(in: trimmed, from: trimmed.startIndex),
              parsed.nextIndex == trimmed.endIndex else {
            return nil
        }
        return (parsed.url, parsed.alt)
    }

    private static func splitInlineImages(from text: String) -> [InlineSegment] {
        guard text.contains("![") else {
            return [.text(text)]
        }

        var segments: [InlineSegment] = []
        var textStart = text.startIndex
        var cursor = text.startIndex

        // Fast check: if there is no `](`, no valid Markdown image token can exist (prevents O(n²) scans)
        guard let lastBoundary = text.range(of: "](", options: .backwards)?.lowerBound else {
            return [.text(text)]
        }

        while cursor < text.endIndex {
            if cursor >= lastBoundary {
                break
            }
            if text[cursor] == "!" {
                let next = text.index(after: cursor)
                if next < text.endIndex && text[next] == "[",
                   let parsed = parseImageToken(in: text, from: cursor) {
                    if textStart < cursor {
                        segments.append(.text(String(text[textStart..<cursor])))
                    }
                    segments.append(.image(url: parsed.url, alt: parsed.alt))
                    cursor = parsed.nextIndex
                    textStart = cursor
                    continue
                }
            }
            cursor = text.index(after: cursor)
        }

        if textStart < text.endIndex {
            segments.append(.text(String(text[textStart..<text.endIndex])))
        }

        return segments
    }

    private static func parseImageToken(
        in text: String,
        from start: String.Index
    ) -> (url: String, alt: String, nextIndex: String.Index)? {
        guard start < text.endIndex, text[start] == "!" else { return nil }
        let openBracket = text.index(after: start)
        guard openBracket < text.endIndex, text[openBracket] == "[" else { return nil }

        // Scan alt text up to matching unescaped ']' (bounded to prevent pathological O(n²) scans)
        var idx = text.index(after: openBracket)
        var bracketDepth = 1
        var alt = ""
        var scannedAltChars = 0
        let maxAltScanChars = 2048
        while idx < text.endIndex && bracketDepth > 0 {
            scannedAltChars += 1
            if scannedAltChars > maxAltScanChars || bracketDepth > 16 {
                return nil
            }
            let ch = text[idx]
            if ch == "\\" {
                let escapedIdx = text.index(after: idx)
                if escapedIdx < text.endIndex {
                    alt.append(text[escapedIdx])
                    idx = text.index(after: escapedIdx)
                    continue
                }
            } else if ch == "[" {
                bracketDepth += 1
            } else if ch == "]" {
                bracketDepth -= 1
                if bracketDepth == 0 {
                    break
                }
            }
            alt.append(ch)
            idx = text.index(after: idx)
        }

        guard bracketDepth == 0, idx < text.endIndex, text[idx] == "]" else { return nil }
        let openParen = text.index(after: idx)
        guard openParen < text.endIndex, text[openParen] == "(" else { return nil }

        // Scan destination inside (...) supporting balanced parens and optional title
        var destIdx = text.index(after: openParen)
        while destIdx < text.endIndex && text[destIdx].isWhitespace {
            destIdx = text.index(after: destIdx)
        }
        guard destIdx < text.endIndex else { return nil }

        let rawURL: String
        if text[destIdx] == "<" {
            let urlStart = text.index(after: destIdx)
            guard let closeAngle = text[urlStart...].firstIndex(of: ">") else { return nil }
            rawURL = String(text[urlStart..<closeAngle]).trimmingCharacters(in: .whitespacesAndNewlines)
            destIdx = text.index(after: closeAngle)
            guard let closeParen = findClosingParen(in: text, from: destIdx) else { return nil }
            guard !rawURL.isEmpty else { return nil }
            return (rawURL, alt.trimmingCharacters(in: .whitespacesAndNewlines), text.index(after: closeParen))
        } else {
            var parenDepth = 0
            var scan = destIdx
            var urlEnd: String.Index?
            var closeParen: String.Index?

            while scan < text.endIndex {
                let ch = text[scan]
                if ch == "(" {
                    parenDepth += 1
                } else if ch == ")" {
                    if parenDepth == 0 {
                        if urlEnd == nil { urlEnd = scan }
                        closeParen = scan
                        break
                    }
                    parenDepth -= 1
                } else if ch.isWhitespace && parenDepth == 0 {
                    if urlEnd == nil { urlEnd = scan }
                }
                scan = text.index(after: scan)
            }

            guard let resolvedEnd = urlEnd, let resolvedClose = closeParen else { return nil }
            rawURL = String(text[destIdx..<resolvedEnd]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rawURL.isEmpty else { return nil }
            return (rawURL, alt.trimmingCharacters(in: .whitespacesAndNewlines), text.index(after: resolvedClose))
        }
    }

    private static func findClosingParen(in text: String, from start: String.Index) -> String.Index? {
        var idx = start
        var inQuote: Character?
        while idx < text.endIndex {
            let ch = text[idx]
            if let q = inQuote {
                if ch == "\\" {
                    let next = text.index(after: idx)
                    if next < text.endIndex {
                        idx = text.index(after: next)
                        continue
                    }
                } else if ch == q {
                    inQuote = nil
                }
            } else {
                if ch == "\"" || ch == "'" {
                    inQuote = ch
                } else if ch == ")" {
                    return idx
                }
            }
            idx = text.index(after: idx)
        }
        return nil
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

    private static func parseCodeFenceOpen(_ line: String) -> (marker: Character, count: Int, language: String?)? {
        guard let first = line.first, first == "`" || first == "~" else { return nil }
        var count = 0
        for ch in line {
            if ch == first { count += 1 } else { break }
        }
        guard count >= 3 else { return nil }
        let rest = String(line.dropFirst(count)).trimmingCharacters(in: .whitespaces)
        if first == "`" && rest.contains("`") { return nil }
        let language = rest.isEmpty ? nil : rest
        return (first, count, language)
    }

    private static func isCodeFenceClose(_ line: String, marker: Character, minCount: Int) -> Bool {
        var count = 0
        for ch in line {
            if ch == marker {
                count += 1
            } else {
                return false
            }
        }
        return count >= minCount
    }

    private static func parseTableRow(_ line: String) -> [String] {
        var trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("|") { trimmed.removeFirst() }
        if trimmed.hasSuffix("|") && !trimmed.hasSuffix("\\|") { trimmed.removeLast() }

        var cells: [String] = []
        var current = ""
        var escaped = false
        for ch in trimmed {
            if escaped {
                if ch == "|" {
                    current.append("|")
                } else {
                    current.append("\\")
                    current.append(ch)
                }
                escaped = false
            } else if ch == "\\" {
                escaped = true
            } else if ch == "|" {
                cells.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(ch)
            }
        }
        if escaped {
            current.append("\\")
        }
        cells.append(current.trimmingCharacters(in: .whitespaces))
        return cells
    }
}
