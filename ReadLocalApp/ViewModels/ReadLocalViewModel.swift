import Foundation
import ReadLocalCore
import SwiftUI

@Observable
@MainActor
final class ReadLocalViewModel {
    let store: ArticleStore
    let shareQueue: ShareQueueStore
    let fetcher: FeedFetcher
    let exporter: MarkdownExporter
    let imageCache: OfflineImageCache
    let opmlCodec: OPMLCodec

    var articles: [Article] = []
    var subscriptions: [FeedSubscription] = []
    var allTags: [String] = []
    var pendingShareCount: Int = 0
    var searchResults: [ArticleSearchResult] = []

    var isLoading = false
    var isSyncingFeeds = false
    var isDrainingShareQueue = false
    var statusBanner: String?
    var errorMessage: String?

    private static let seededDefaultsKey = "readlocal.didSeedStarterLibrary.v1"

    init(
        store: ArticleStore = ArticleStore(storageDirectory: ArticleStore.defaultStorageDirectory()),
        shareQueue: ShareQueueStore = ShareQueueStore(),
        fetcher: FeedFetcher = FeedFetcher(),
        exporter: MarkdownExporter = MarkdownExporter(),
        imageCache: OfflineImageCache = OfflineImageCache(),
        opmlCodec: OPMLCodec = OPMLCodec()
    ) {
        self.store = store
        self.shareQueue = shareQueue
        self.fetcher = fetcher
        self.exporter = exporter
        self.imageCache = imageCache
        self.opmlCodec = opmlCodec
    }

    func bootstrap() async {
        isLoading = true
        defer { isLoading = false }

        do {
            try await store.loadIfNeeded()
            let existing = try await store.allArticles()
            if existing.isEmpty && !UserDefaults.standard.bool(forKey: Self.seededDefaultsKey) {
                try await seedStarterArticles()
                UserDefaults.standard.set(true, forKey: Self.seededDefaultsKey)
            }
            try await refreshFromStore()
            await checkShareQueue()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func refreshFromStore() async throws {
        articles = try await store.allArticles()
        subscriptions = try await store.allSubscriptions()
        allTags = try await store.allTags()
    }

    func articles(status: ReadingStatus, favoritesOnly: Bool, selectedTag: String?) -> [Article] {
        articles.filter { article in
            guard article.status == status else { return false }
            if favoritesOnly && !article.isFavorite { return false }
            if let selectedTag, !selectedTag.isEmpty, !article.tags.contains(selectedTag) { return false }
            return true
        }
    }

    func article(id: UUID) -> Article? {
        articles.first { $0.id == id }
    }

    // MARK: - Saving & Importing Articles

    func saveFromURL(_ urlString: String, tags: [String] = []) async -> Bool {
        guard let url = URL(string: urlString.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            errorMessage = "Please enter a valid http:// or https:// URL."
            return false
        }

        isLoading = true
        defer { isLoading = false }

        do {
            let fetched = try await fetcher.fetchArticle(from: url, tags: tags)
            _ = try await store.saveArticle(fetched)
            try await refreshFromStore()
            statusBanner = "Saved \"\(fetched.title)\" for offline reading."
            return true
        } catch {
            errorMessage = "Failed to fetch article: \(error.localizedDescription)"
            return false
        }
    }

    func saveFromRawHTML(_ html: String, titleOverride: String?, sourceURLString: String?, tags: [String]) async -> Bool {
        let trimmed = html.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = "Paste HTML or Markdown content to save."
            return false
        }

        let baseURL: URL?
        if let rawURL = sourceURLString?.trimmingCharacters(in: .whitespacesAndNewlines), !rawURL.isEmpty {
            if let parsed = URL(string: rawURL),
               let scheme = parsed.scheme?.lowercased(),
               scheme == "http" || scheme == "https" {
                baseURL = parsed
            } else {
                errorMessage = "Source URL must start with http:// or https://."
                return false
            }
        } else {
            baseURL = nil
        }
        let extracted = await Task.detached(priority: .userInitiated) {
            ArticleExtractor().extract(html: trimmed, baseURL: baseURL)
        }.value
        var article = extracted.toArticle(sourceURL: baseURL, tags: tags)
        if let override = titleOverride?.trimmingCharacters(in: .whitespacesAndNewlines), !override.isEmpty {
            article.title = override
        }

        do {
            _ = try await store.saveArticle(article, allowDuplicate: true)
            try await refreshFromStore()
            statusBanner = "Imported \"\(article.title)\" offline."
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    // MARK: - Share Queue Drain

    func checkShareQueue() async {
        do {
            let pending = try await shareQueue.pendingItems()
            pendingShareCount = pending.count
        } catch {
            pendingShareCount = 0
        }
    }

    func drainShareQueue() async {
        guard !isDrainingShareQueue else { return }
        isDrainingShareQueue = true
        defer { isDrainingShareQueue = false }

        do {
            let items = try await shareQueue.pendingItems()
            guard !items.isEmpty else { return }

            var processedIDs = Set<UUID>()
            for item in items {
                if let fetched = try? await fetcher.fetchArticle(from: item.url, tags: item.tags) {
                    var article = fetched
                    if let note = item.note, !note.isEmpty {
                        article.highlights.append(Highlight(quote: item.title ?? item.url.absoluteString, note: note, color: .blue))
                    }
                    _ = try await store.saveArticle(article)
                    processedIDs.insert(item.id)
                } else {
                    // Save offline placeholder bookmark so the shared link is never lost offline
                    let safeURLString = item.url.absoluteString
                        .replacingOccurrences(of: "(", with: "%28")
                        .replacingOccurrences(of: ")", with: "%29")
                        .replacingOccurrences(of: " ", with: "%20")
                    let safeLabel = item.url.absoluteString
                        .replacingOccurrences(of: "[", with: "\\[")
                        .replacingOccurrences(of: "]", with: "\\]")
                    let fallback = Article(
                        title: item.title ?? item.url.host() ?? item.url.absoluteString,
                        sourceURL: item.url,
                        canonicalURL: item.url,
                        excerpt: item.note ?? "Saved from iOS Share Queue while offline.",
                        markdownBody: "Saved offline from Share Sheet: [\(safeLabel)](\(safeURLString))",
                        tags: item.tags
                    )
                    _ = try await store.saveArticle(fallback)
                    processedIDs.insert(item.id)
                }
            }

            try await shareQueue.markProcessed(ids: processedIDs)
            try await refreshFromStore()
            await checkShareQueue()
            statusBanner = "Imported \(processedIDs.count) shared link(s) from Share Queue."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Article Mutations

    func toggleStatus(for articleID: UUID) async {
        guard let current = article(id: articleID) else { return }
        let target: ReadingStatus = current.status == .inbox ? .archive : .inbox
        do {
            _ = try await store.setStatus(target, for: articleID)
            try await refreshFromStore()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func toggleFavorite(for articleID: UUID) async {
        do {
            _ = try await store.toggleFavorite(for: articleID)
            try await refreshFromStore()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func updateProgress(_ progress: Double, for articleID: UUID) async {
        do {
            _ = try await store.updateReadingProgress(progress, for: articleID)
            try await refreshFromStore()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func deleteArticle(id: UUID) async {
        do {
            try await store.deleteArticle(id: id)
            try await refreshFromStore()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func addTag(_ tag: String, to articleID: UUID) async {
        do {
            _ = try await store.addTag(tag, to: articleID)
            try await refreshFromStore()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func removeTag(_ tag: String, from articleID: UUID) async {
        do {
            _ = try await store.removeTag(tag, from: articleID)
            try await refreshFromStore()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Highlights

    func addHighlight(_ highlight: Highlight, to articleID: UUID) async {
        do {
            _ = try await store.addHighlight(highlight, to: articleID)
            try await refreshFromStore()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func updateHighlight(_ highlight: Highlight, in articleID: UUID) async {
        do {
            _ = try await store.updateHighlight(highlight, in: articleID)
            try await refreshFromStore()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func deleteHighlight(id highlightID: UUID, from articleID: UUID) async {
        do {
            _ = try await store.deleteHighlight(id: highlightID, from: articleID)
            try await refreshFromStore()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Feeds

    func addSubscription(feedURLString: String, titleOverride: String?, tags: [String]) async -> Bool {
        guard let url = URL(string: feedURLString.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            errorMessage = "Please enter a valid RSS/Atom feed URL."
            return false
        }

        isSyncingFeeds = true
        defer { isSyncingFeeds = false }

        do {
            let parsed = try await fetcher.fetchFeed(from: url)
            let title = titleOverride?.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedTitle = (title?.isEmpty == false) ? title! : parsed.title
            let sub = try await store.saveSubscription(
                FeedSubscription(title: resolvedTitle, feedURL: url, siteURL: parsed.siteURL, defaultTags: tags)
            )
            let summary = try await store.ingest(feed: parsed, subscriptionID: sub.id, defaultTags: sub.defaultTags)
            try await refreshFromStore()
            statusBanner = "Subscribed to \(resolvedTitle) (\(summary.insertedCount) new articles)."
            return true
        } catch {
            errorMessage = "Could not subscribe to feed: \(error.localizedDescription)"
            return false
        }
    }

    func importRawFeedXML(_ xml: String, tags: [String]) async -> Bool {
        do {
            let parsed = try await Task.detached(priority: .userInitiated) {
                try FeedParser().parse(xmlString: xml)
            }.value
            let summary = try await store.ingest(feed: parsed, defaultTags: tags)
            try await refreshFromStore()
            statusBanner = "Imported \(summary.insertedCount) article(s) from \"\(parsed.title)\" (\(summary.skippedDuplicateCount) duplicates skipped)."
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func refreshAllFeeds() async {
        guard !subscriptions.isEmpty else { return }
        isSyncingFeeds = true
        defer { isSyncingFeeds = false }

        var totalNew = 0
        for sub in subscriptions {
            do {
                let parsed = try await fetcher.fetchFeed(from: sub.feedURL)
                let summary = try await store.ingest(feed: parsed, subscriptionID: sub.id, defaultTags: sub.defaultTags)
                totalNew += summary.insertedCount
            } catch {
                var failedSub = sub
                failedSub.lastError = error.localizedDescription
                _ = try? await store.saveSubscription(failedSub)
            }
        }
        try? await refreshFromStore()
        statusBanner = "Feeds refreshed: \(totalNew) new article(s)."
    }

    func deleteSubscription(id: UUID) async {
        do {
            try await store.deleteSubscription(id: id)
            try await refreshFromStore()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - OPML 2.0 Import / Export

    func exportSubscriptionsOPML() -> String {
        opmlCodec.export(subscriptions: subscriptions, title: "ReadLocal Subscriptions")
    }

    func makeOPMLExportFileURL() throws -> URL {
        let xml = exportSubscriptionsOPML()
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ReadLocal-Subscriptions.opml")
        try Data(xml.utf8).write(to: fileURL, options: [.atomic])
        return fileURL
    }

    func importOPML(xmlString: String) async -> Bool {
        do {
            let codec = opmlCodec
            let document = try await Task.detached(priority: .userInitiated) {
                try codec.parse(xmlString: xmlString)
            }.value
            guard !document.outlines.isEmpty else {
                errorMessage = "No valid RSS/Atom feed URLs were found in this OPML document."
                return false
            }

            let existingKeys = Set(subscriptions.map { FeedEntry.canonicalURLKey($0.feedURL) })
            var importedCount = 0
            var skippedCount = 0

            for outline in document.outlines {
                let key = FeedEntry.canonicalURLKey(outline.xmlURL)
                if existingKeys.contains(key) {
                    skippedCount += 1
                    continue
                }
                let tags = outline.category.map { [$0] } ?? []
                let sub = FeedSubscription(
                    title: outline.title,
                    feedURL: outline.xmlURL,
                    siteURL: outline.htmlURL,
                    defaultTags: tags
                )
                _ = try await store.saveSubscription(sub)
                importedCount += 1
            }

            try await refreshFromStore()
            if skippedCount > 0 {
                statusBanner = "Imported \(importedCount) feed(s) from OPML (\(skippedCount) already subscribed)."
            } else {
                statusBanner = "Imported \(importedCount) feed(s) from OPML."
            }
            return true
        } catch {
            errorMessage = "OPML import failed: \(error.localizedDescription)"
            return false
        }
    }

    func importOPML(from fileURL: URL) async -> Bool {
        let accessed = fileURL.startAccessingSecurityScopedResource()
        defer {
            if accessed {
                fileURL.stopAccessingSecurityScopedResource()
            }
        }

        do {
            let maxBytes = OPMLCodec.defaultMaxXMLBytes
            let data = try await Task.detached(priority: .userInitiated) {
                let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey])
                if let size = values?.fileSize, size > maxBytes {
                    throw OPMLCodecError.invalidXML("OPML file exceeds maximum allowed size (\(maxBytes / (1024 * 1024)) MB).")
                }
                return try Data(contentsOf: fileURL)
            }.value
            guard let xmlString = String(data: data, encoding: .utf8)
                    ?? String(data: data, encoding: .utf16)
                    ?? String(data: data, encoding: .isoLatin1) else {
                errorMessage = "Could not decode OPML file as text."
                return false
            }
            return await importOPML(xmlString: xmlString)
        } catch {
            errorMessage = "Could not read OPML file: \(error.localizedDescription)"
            return false
        }
    }

    // MARK: - Search

    func performSearch(query: String, status: ReadingStatus? = nil, favoritesOnly: Bool = false) async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            searchResults = []
            return
        }
        do {
            searchResults = try await store.search(query: trimmed, status: status, favoritesOnly: favoritesOnly)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Starter Offline Samples

    private func seedStarterArticles() async throws {
        let sampleHTML1 = """
        <article>
            <h1>Welcome to ReadLocal: Offline-First Reading for Developers</h1>
            <p>ReadLocal stores your saved articles, RSS feeds, code snippets, and highlights locally as open JSON and Markdown — with zero cloud lock-in and zero monthly subscriptions.</p>
            <h2>Why Syntax-Clean Code Blocks Matter</h2>
            <p>Most read-it-later apps collapse indentation and wrap long lines until code becomes unreadable. ReadLocal preserves fenced language tags and scrolls wide code blocks horizontally.</p>
            <pre><code class="language-swift">actor ArticleVault {
            private var articles: [Article] = []

            func save(_ article: Article) throws {
                articles.append(article)
                try persistAtomically()
            }
        }</code></pre>
            <h2>Feature Comparison</h2>
            <table>
                <thead>
                    <tr><th>Capability</th><th>ReadLocal</th><th>Cloud Readers</th></tr>
                </thead>
                <tbody>
                    <tr><td>Offline Storage</td><td>100% Local JSON + Markdown</td><td>Cloud Required</td></tr>
                    <tr><td>Obsidian Export</td><td>Built-in YAML Frontmatter</td><td>Paid Tier</td></tr>
                    <tr><td>Code Blocks</td><td>Horizontal Scroll + Syntax</td><td>Line-Wrapped</td></tr>
                </tbody>
            </table>
            <blockquote><p>Your reading highlights are part of your personal knowledge graph. You should own them in plain Markdown forever.</p></blockquote>
        </article>
        """

        let extracted1 = ArticleExtractor().extract(
            html: sampleHTML1,
            baseURL: URL(string: "https://readlocal.local/guide/welcome")
        )
        var welcome = extracted1.toArticle(
            sourceURL: URL(string: "https://readlocal.local/guide/welcome"),
            tags: ["readlocal", "swift", "offline-first"]
        )
        welcome.author = "ReadLocal Contributors"
        welcome.highlights = [
            Highlight(
                quote: "Your reading highlights are part of your personal knowledge graph. You should own them in plain Markdown forever.",
                note: "Try tapping Export Markdown in the reader toolbar to see Obsidian YAML frontmatter + callouts.",
                color: .yellow,
                sectionHeading: "Feature Comparison"
            )
        ]
        _ = try await store.saveArticle(welcome)
    }
}
