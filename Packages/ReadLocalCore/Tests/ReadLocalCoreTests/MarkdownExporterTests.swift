import Foundation
import Testing
@testable import ReadLocalCore

@Suite("MarkdownExporter Tests")
struct MarkdownExporterTests {

    @Test("Exports Obsidian YAML frontmatter, grouped highlights with notes, and article body")
    func exportsFullObsidianMarkdown() {
        let published = Date(timeIntervalSince1970: 1_740_000_000)
        let saved = Date(timeIntervalSince1970: 1_740_100_000)

        let article = Article(
            title: "Designing \"Fast\" Offline Readers: A Guide",
            author: "Samira Patel",
            sourceURL: URL(string: "https://blog.example.dev/offline-readers"),
            markdownBody: "## Intro\n\nLocal files beat cloud lock-in.\n\n```swift\nlet ok = true\n```",
            wordCount: 420,
            readingTimeMinutes: 2,
            publishedAt: published,
            savedAt: saved,
            status: .archive,
            isFavorite: true,
            tags: ["ios", "markdown"],
            highlights: [
                Highlight(
                    quote: "Local files beat cloud lock-in.",
                    note: "Export cleanly to Obsidian vault.",
                    color: .yellow,
                    sectionHeading: "Intro",
                    createdAt: saved
                ),
                Highlight(
                    quote: "Zero telemetry by default.",
                    note: "Key privacy selling point.",
                    color: .green,
                    sectionHeading: "Privacy",
                    createdAt: saved.addingTimeInterval(60)
                )
            ]
        )

        let exporter = MarkdownExporter()
        let md = exporter.export(article: article)

        // YAML frontmatter
        #expect(md.hasPrefix("---\n"))
        #expect(md.contains("title: \"Designing \\\"Fast\\\" Offline Readers: A Guide\""))
        #expect(md.contains("author: \"Samira Patel\""))
        #expect(md.contains("source: \"https://blog.example.dev/offline-readers\""))
        #expect(md.contains("status: archive"))
        #expect(md.contains("favorite: true"))
        #expect(md.contains("highlights_count: 2"))
        #expect(md.contains("  - \"ios\""))
        #expect(md.contains("  - \"markdown\""))

        // Grouped highlights + Obsidian callouts + notes
        #expect(md.contains("## Highlights & Notes"))
        #expect(md.contains("### Yellow (1)"))
        #expect(md.contains("> [!quote] Yellow Highlight — Intro"))
        #expect(md.contains("> Local files beat cloud lock-in."))
        #expect(md.contains("- **Note:** Export cleanly to Obsidian vault."))
        #expect(md.contains("### Green (1)"))
        #expect(md.contains("> [!tip] Green Highlight — Privacy"))

        // Body included
        #expect(md.contains("## Article"))
        #expect(md.contains("```swift\nlet ok = true\n```"))
    }

    @Test("Supports highlights-only chronological plain-blockquote export and unique filenames")
    func highlightsOnlyAndBatchFilenames() {
        let a1 = Article(
            title: "Swift Concurrency",
            markdownBody: "Long body text here.",
            highlights: [
                Highlight(quote: "Quote one", color: .blue, createdAt: Date(timeIntervalSince1970: 100)),
                Highlight(quote: "Quote two", note: "Second note", color: .pink, createdAt: Date(timeIntervalSince1970: 200))
            ]
        )
        let a2 = Article(
            title: "Swift Concurrency",
            markdownBody: "Another article with the same title."
        )

        let exporter = MarkdownExporter()
        let options = MarkdownExportOptions(
            includeFrontmatter: false,
            includeHighlights: true,
            includeArticleBody: false,
            highlightGrouping: .chronological,
            useObsidianCallouts: false
        )

        let md = exporter.export(article: a1, options: options)
        #expect(!md.hasPrefix("---"))
        #expect(!md.contains("## Article"))
        #expect(!md.contains("[!info]"))
        #expect(md.contains("> Quote one"))
        #expect(md.contains("> Quote two"))
        #expect(md.contains("- **Note:** Second note"))

        let batch = exporter.exportBatch(articles: [a1, a2], options: options)
        #expect(batch.count == 2)
        #expect(batch["swift-concurrency.md"] != nil)
        #expect(batch["swift-concurrency-2.md"] != nil)
    }
}
