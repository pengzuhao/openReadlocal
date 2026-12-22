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

        sections.append("# \(article.title)")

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
                let stem = base.replacingOccurrences(of: ".md", with: "")
                candidate = "\(stem)-\(counter).md"
                counter += 1
            }
            usedNames.insert(candidate)
            files[candidate] = export(article: article, options: options)
        }
        return files
    }

    public func suggestedFilename(for article: Article) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_ "))
        let filtered = article.title.unicodeScalars.map { scalar -> Character in
            allowed.contains(scalar) ? Character(scalar) : " "
        }
        let slug = String(filtered)
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: "-")
            .lowercased()
        let truncated = String(slug.prefix(64)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return "\(truncated.isEmpty ? "readlocal-article" : truncated).md"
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
        if let author = article.author, !author.isEmpty {
            parts.append("By **\(author)**")
        }
        if let url = article.effectiveURL {
            let label = article.domainHost ?? url.absoluteString
            parts.append("[\(label)](\(url.absoluteString))")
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
            let sectionSuffix = highlight.sectionHeading.map { " — \($0)" } ?? ""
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
            out.append("")
            out.append("- **Note:** \(note)")
        }
        return out.joined(separator: "\n")
    }

    private func yamlString(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
        return "\"\(escaped)\""
    }
}
