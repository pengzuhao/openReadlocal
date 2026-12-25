import Foundation

public enum HighlightGrouping: String, Codable, Sendable, CaseIterable {
    case byColor
    case chronological
}

public struct MarkdownExportOptions: Sendable, Equatable {
    public var includeFrontmatter: Bool
    public var includeHighlights: Bool
    public var includeArticleBody: Bool
    public var highlightGrouping: HighlightGrouping
    public var useObsidianCallouts: Bool

    public init(
        includeFrontmatter: Bool = true,
        includeHighlights: Bool = true,
        includeArticleBody: Bool = true,
        highlightGrouping: HighlightGrouping = .byColor,
        useObsidianCallouts: Bool = true
    ) {
        self.includeFrontmatter = includeFrontmatter
        self.includeHighlights = includeHighlights
        self.includeArticleBody = includeArticleBody
        self.highlightGrouping = highlightGrouping
        self.useObsidianCallouts = useObsidianCallouts
    }
}

public struct MarkdownExporter: Sendable {
    public init() {}

    public func export(article: Article, options: MarkdownExportOptions = MarkdownExportOptions()) -> String {
        var sections: [String] = []

        if options.includeFrontmatter {
            sections.append(buildFrontmatter(for: article))
        }

        sections.append("# \(sanitizeSingleLine(article.title))")

        let metaLine = buildMetadataSubtitle(for: article)
        if !metaLine.isEmpty {
            sections.append(metaLine)
        }

        if options.includeHighlights && !article.highlights.isEmpty {
            sections.append(buildHighlightsSection(for: article, options: options))
        }

        if options.includeArticleBody && !article.markdownBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            sections.append("## Article\n\n\(article.markdownBody)")
        }

        return sections.joined(separator: "\n\n") + "\n"
    }

    public func exportBatch(
        articles: [Article],
        options: MarkdownExportOptions = MarkdownExportOptions()
    ) -> [String: String] {
        var files: [String: String] = [:]
        var usedNames = Set<String>()

        for article in articles {
            let base = suggestedFilename(for: article)
            var candidate = base
            var counter = 2
            while usedNames.contains(candidate) {
                let stem = base.hasSuffix(".md") ? String(base.dropLast(3)) : base
                candidate = "\(stem)-\(counter).md"
                counter += 1
            }
            usedNames.insert(candidate)
            files[candidate] = export(article: article, options: options)
        }
        return files
    }

    private static let reservedFilenames: Set<String> = [
        "con", "prn", "aux", "nul",
        "com1", "com2", "com3", "com4", "com5", "com6", "com7", "com8", "com9",
        "lpt1", "lpt2", "lpt3", "lpt4", "lpt5", "lpt6", "lpt7", "lpt8", "lpt9"
    ]

    public func suggestedFilename(for article: Article) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_ "))
        let filtered = article.title.unicodeScalars.map { scalar -> Character in
            allowed.contains(scalar) ? Character(scalar) : " "
        }
        let slug = String(filtered)
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: "-")
            .lowercased()
        let truncated = String(slug.prefix(64)).trimmingCharacters(in: CharacterSet(charactersIn: "-_"))
        if truncated.isEmpty || Self.reservedFilenames.contains(truncated) {
            return "readlocal-article.md"
        }
        return "\(truncated).md"
    }

    // MARK: - Sections

    private func buildFrontmatter(for article: Article) -> String {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]

        var lines: [String] = ["---"]
        lines.append("title: \(yamlString(article.title))")
        if let author = article.author, !author.isEmpty {
            lines.append("author: \(yamlString(author))")
        }
        if let url = article.effectiveURL {
            lines.append("source: \(yamlString(url.absoluteString))")
        }
        if let published = article.publishedAt {
            lines.append("published: \(iso.string(from: published))")
        }
        lines.append("saved: \(iso.string(from: article.savedAt))")
        lines.append("status: \(article.status.rawValue)")
        lines.append("favorite: \(article.isFavorite ? "true" : "false")")
        lines.append("reading_time_minutes: \(article.readingTimeMinutes)")
        lines.append("word_count: \(article.wordCount)")
        lines.append("highlights_count: \(article.highlights.count)")

        if article.tags.isEmpty {
            lines.append("tags: []")
        } else {
            lines.append("tags:")
            for tag in article.tags {
                lines.append("  - \(yamlString(tag))")
            }
        }

        lines.append("---")
        return lines.joined(separator: "\n")
    }

    private func buildMetadataSubtitle(for article: Article) -> String {
        var parts: [String] = []
        if let author = article.author {
            let safeAuthor = sanitizeSingleLine(author)
                .replacingOccurrences(of: "*", with: "\\*")
            if !safeAuthor.isEmpty {
                parts.append("By **\(safeAuthor)**")
            }
        }
        if let url = article.effectiveURL, URLSecurityValidator.isSafeHTTPURL(url) {
            let label = sanitizeSingleLine(article.domainHost ?? url.absoluteString)
                .replacingOccurrences(of: "[", with: "\\[")
                .replacingOccurrences(of: "]", with: "\\]")
            let safeURL = escapeMarkdownURL(url.absoluteString)
            parts.append("[\(label)](\(safeURL))")
        }
        parts.append("\(article.readingTimeMinutes) min read")
        return parts.joined(separator: " · ")
    }

    private func buildHighlightsSection(for article: Article, options: MarkdownExportOptions) -> String {
        var lines: [String] = ["## Highlights & Notes"]

        switch options.highlightGrouping {
        case .byColor:
            for color in HighlightColor.allCases {
                let matching = article.highlights
                    .filter { $0.color == color }
                    .sorted { $0.createdAt < $1.createdAt }
                guard !matching.isEmpty else { continue }
                lines.append("")
                lines.append("### \(color.displayName) (\(matching.count))")
                for highlight in matching {
                    lines.append("")
                    lines.append(formatHighlight(highlight, useCallouts: options.useObsidianCallouts))
                }
            }
        case .chronological:
            let sorted = article.highlights.sorted { $0.createdAt < $1.createdAt }
            for highlight in sorted {
                lines.append("")
                lines.append(formatHighlight(highlight, useCallouts: options.useObsidianCallouts))
            }
        }

        return lines.joined(separator: "\n")
    }

    private func formatHighlight(_ highlight: Highlight, useCallouts: Bool) -> String {
        var out: [String] = []
        let quoteLines = highlight.quote
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }

        if useCallouts {
            let sectionSuffix = highlight.sectionHeading.map { heading -> String in
                let clean = sanitizeSingleLine(heading)
                return clean.isEmpty ? "" : " — \(clean)"
            } ?? ""
            out.append("> [!\(highlight.color.obsidianCalloutType)] \(highlight.color.displayName) Highlight\(sectionSuffix)")
            for line in quoteLines {
                out.append(line.isEmpty ? ">" : "> \(line)")
            }
        } else {
            for line in quoteLines {
                out.append(line.isEmpty ? ">" : "> \(line)")
            }
        }

        if let note = highlight.note, !note.isEmpty {
            let normalizedNote = note
                .replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
            let noteLines = normalizedNote.components(separatedBy: "\n")
            out.append("")
            out.append("- **Note:** \(noteLines[0])")
            for extraLine in noteLines.dropFirst() {
                out.append("  \(extraLine)")
            }
        }
        return out.joined(separator: "\n")
    }

    private func sanitizeSingleLine(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func escapeMarkdownURL(_ urlString: String) -> String {
        var out = ""
        out.reserveCapacity(urlString.count)
        for ch in urlString {
            switch ch {
            case "(": out.append("%28")
            case ")": out.append("%29")
            case " ": out.append("%20")
            case "<": out.append("%3C")
            case ">": out.append("%3E")
            default: out.append(ch)
            }
        }
        return out
    }

    private func yamlString(_ value: String) -> String {
        var escaped = ""
        escaped.reserveCapacity(value.count)
        for scalar in value.unicodeScalars {
            switch scalar.value {
            case 0x5C: escaped.append("\\\\") // \
            case 0x22: escaped.append("\\\"") // "
            case 0x0A: escaped.append("\\n")  // LF
            case 0x0D: escaped.append("\\r")  // CR
            case 0x09: escaped.append("\\t")  // TAB
            case 0x00...0x1F, 0x7F:
                escaped.append(String(format: "\\u%04X", scalar.value))
            case 0x0085, 0x2028, 0x2029:
                escaped.append(String(format: "\\u%04X", scalar.value))
            default:
                escaped.unicodeScalars.append(scalar)
            }
        }
        return "\"\(escaped)\""
    }
}
