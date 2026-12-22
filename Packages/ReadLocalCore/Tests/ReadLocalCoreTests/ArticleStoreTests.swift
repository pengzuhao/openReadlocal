import Foundation
import Testing
@testable import ReadLocalCore

@Suite("ArticleStore Tests")
struct ArticleStoreTests {

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ReadLocalTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("Persists CRUD, inbox/archive/favorites, tags, reading progress, and highlights across reloads")
    func crudAndPersistence() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = ArticleStore(storageDirectory: dir)
        let saved = try await store.saveArticle(
            Article(
                title: "Building Local-First Apps",
                author: "Martin Kleppmann",
                sourceURL: URL(string: "https://inkandswitch.com/local-first/"),
                markdownBody: "Local-first software keeps your data on your device first.",
                codeBlocks: [
                    ExtractedCodeBlock(language: "swift", code: "let doc = CRDTDocument()")
                ],
                wordCount: 10,
                readingTimeMinutes: 1,
                tags: ["Local-First", "Architecture", "local-first"]
            )
        )

        #expect(saved.tags == ["local-first", "architecture"])
        #expect(saved.status == .inbox)
        #expect(!saved.isFavorite)

        // Update status, favorite, progress, tags
        _ = try await store.setStatus(.archive, for: saved.id)
        _ = try await store.toggleFavorite(for: saved.id)
        _ = try await store.updateReadingProgress(1.4, for: saved.id) // clamped to 1.0
        _ = try await store.addTag("#CRDT", to: saved.id)

        // Add, update, and verify highlight
        let highlight = Highlight(
            quote: "keeps your data on your device first",
            note: "Core principle for ReadLocal",
            color: .green,
            sectionHeading: "Principles"
        )
        _ = try await store.addHighlight(highlight, to: saved.id)

        var editedHighlight = highlight
        editedHighlight.note = "Updated principle note"
        editedHighlight.color = .blue
        _ = try await store.updateHighlight(editedHighlight, in: saved.id)

        // Reload in a brand new ArticleStore instance to verify atomic JSON persistence
        let reloadedStore = ArticleStore(storageDirectory: dir)
        let fetched = try #require(await reloadedStore.article(id: saved.id))
        #expect(fetched.status == .archive)
        #expect(fetched.isFavorite == true)
        #expect(fetched.readingProgress == 1.0)
        #expect(fetched.tags == ["local-first", "architecture", "crdt"])
        #expect(fetched.highlights.count == 1)
        #expect(fetched.highlights[0].note == "Updated principle note")
        #expect(fetched.highlights[0].color == .blue)

        // Delete highlight & article
        _ = try await reloadedStore.deleteHighlight(id: highlight.id, from: saved.id)
        let afterHighlightDelete = try #require(await reloadedStore.article(id: saved.id))
        #expect(afterHighlightDelete.highlights.isEmpty)

        try await reloadedStore.deleteArticle(id: saved.id)
        #expect(try await reloadedStore.allArticles().isEmpty)
    }

    @Test("Full-text search matches body, code blocks, tags, highlights, and notes")
    func fullTextSearchAcrossAllFields() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = ArticleStore(storageDirectory: dir)
        let a1 = try await store.saveArticle(
            Article(
                title: "Async Sequences in Practice",
                author: "Jane Dev",
                sourceURL: URL(string: "https://example.com/async-seq"),
                markdownBody: "Streams let you process chunks incrementally without buffering the whole payload.",
                codeBlocks: [
                    ExtractedCodeBlock(language: "swift", code: "for try await byte in url.resourceBytes { process(byte) }")
                ],
                tags: ["swift", "concurrency"],
                highlights: [
                    Highlight(
                        quote: "process chunks incrementally",
                        note: "Great pattern for offline sync queues",
                        color: .yellow
                    )
                ]
            )
        )

        _ = try await store.saveArticle(
            Article(
                title: "PostgreSQL Indexing Guide",
                author: "Alex DB",
                sourceURL: URL(string: "https://example.com/pg-index"),
                markdownBody: "GIN indexes accelerate full-text search and JSONB queries.",
                codeBlocks: [
                    ExtractedCodeBlock(language: "sql", code: "CREATE INDEX idx_docs_tsv ON docs USING GIN (tsv);")
                ],
                tags: ["postgres", "database"]
            )
        )

        // Match inside code block
        let codeResults = try await store.search(query: "resourceBytes")
        #expect(codeResults.count == 1)
        #expect(codeResults[0].article.id == a1.id)
        #expect(codeResults[0].matchedFields.contains(.codeBlock))

        // Match inside highlight note
        let noteResults = try await store.search(query: "offline sync queues")
        #expect(noteResults.count == 1)
        #expect(noteResults[0].article.id == a1.id)
        #expect(noteResults[0].matchedFields.contains(.note))

        // Match across tag + SQL code block
        let multiTermResults = try await store.search(query: "postgres GIN")
        #expect(multiTermResults.count == 1)
        #expect(multiTermResults[0].article.title == "PostgreSQL Indexing Guide")
        #expect(multiTermResults[0].matchedFields.contains(.tag))
        #expect(multiTermResults[0].matchedFields.contains(.codeBlock))
    }

    @Test("Deduplicates articles on save and repeated feed ingestion")
    func deduplicatesArticlesAndFeedIngestion() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = ArticleStore(storageDirectory: dir)

        let feed = ParsedFeed(
            format: .rss2,
            title: "Engineering Feed",
            siteURL: URL(string: "https://eng.example.com"),
            entries: [
                FeedEntry(
                    guid: "guid-1",
                    title: "First Post",
                    link: URL(string: "https://eng.example.com/1/"),
                    contentHTML: "<p>Hello world from feed 1.</p>"
                ),
                FeedEntry(
                    guid: "guid-2",
                    title: "Second Post",
                    link: URL(string: "https://eng.example.com/2"),
                    contentHTML: "<p>Hello world from feed 2.</p>"
                )
            ]
        )

        let sub = try await store.saveSubscription(
            FeedSubscription(title: "Engineering Feed", feedURL: URL(string: "https://eng.example.com/rss.xml")!, defaultTags: ["eng"])
        )

        let firstRun = try await store.ingest(feed: feed, subscriptionID: sub.id, defaultTags: sub.defaultTags)
        #expect(firstRun.insertedCount == 2)
        #expect(firstRun.skippedDuplicateCount == 0)

        let secondRun = try await store.ingest(feed: feed, subscriptionID: sub.id, defaultTags: sub.defaultTags)
        #expect(secondRun.insertedCount == 0)
        #expect(secondRun.skippedDuplicateCount == 2)

        // Manual save with canonical URL (no trailing slash) should also deduplicate
        let manualDup = try await store.saveArticle(
            Article(
                title: "First Post Again",
                sourceURL: URL(string: "https://eng.example.com/1"),
                markdownBody: "Duplicate body"
            )
        )
        #expect(manualDup.title == "First Post")
        #expect(try await store.allArticles().count == 2)
    }

    @Test("End-to-end journey: deeply nested HTML + CJK + Unicode case-expanding search + highlight + Obsidian MD export + reload")
    func endToEndUnicodeSearchDeepHTMLAndExport() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        // Deeply nested HTML (>200 levels) must not stack-overflow
        let deepHTML = String(repeating: "<div>", count: 250)
            + "<article><h1>İSTANBUL 深度学习架构</h1><p>İSTANBUL İSTANBUL Swift 并发与离线阅读</p></article>"
            + String(repeating: "</div>", count: 250)
        let extracted = ArticleExtractor().extract(html: deepHTML, baseURL: URL(string: "https://example.com/post"))
        #expect(extracted.title.contains("深度学习"))

        let store = ArticleStore(storageDirectory: dir)
        let saved = try await store.saveArticle(extracted.toArticle(tags: ["中文", "swift"]))
        _ = try await store.addHighlight(
            Highlight(quote: "Swift 并发与离线阅读", note: "核心要点", color: .green),
            to: saved.id
        )

        // Reload from disk to verify persistence
        let reloaded = ArticleStore(storageDirectory: dir)
        let unicodeHits = try await reloaded.search(query: "并发")
        #expect(unicodeHits.count == 1)
        #expect(unicodeHits[0].snippet?.contains("并发") == true)

        // Verify Obsidian Markdown export preserves CJK highlights and YAML frontmatter
        let reloadedArticle = try #require(try await reloaded.article(id: saved.id))
        let md = MarkdownExporter().export(article: reloadedArticle)
        #expect(md.contains("title: \"İSTANBUL 深度学习架构\""))
        #expect(md.contains("Swift 并发与离线阅读"))
        #expect(md.contains("核心要点"))
    }
}
