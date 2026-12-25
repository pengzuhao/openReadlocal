import Foundation

public enum SearchMatchField: String, Codable, Sendable, CaseIterable, Hashable {
    case title
    case author
    case body
    case codeBlock
    case tag
    case highlight
    case note
}

public struct ArticleSearchResult: Sendable, Equatable, Identifiable {
    public var id: UUID { article.id }
    public let article: Article
    public let score: Int
    public let matchedFields: [SearchMatchField]
    public let snippet: String?

    public init(article: Article, score: Int, matchedFields: [SearchMatchField], snippet: String?) {
        self.article = article
        self.score = score
        self.matchedFields = matchedFields
        self.snippet = snippet
    }
}

public enum ArticleStoreError: Error, LocalizedError, Sendable, Equatable {
    case articleNotFound(UUID)
    case highlightNotFound(UUID)
    case feedNotFound(UUID)
    case unsafeStoragePath(String)

    public var errorDescription: String? {
        switch self {
        case .articleNotFound(let id):
            return "Article not found: \(id.uuidString)"
        case .highlightNotFound(let id):
            return "Highlight not found: \(id.uuidString)"
        case .feedNotFound(let id):
            return "Feed subscription not found: \(id.uuidString)"
        case .unsafeStoragePath(let path):
            return "Refused to access unsafe storage path: \(path)"
        }
    }
}

public struct FeedIngestionSummary: Sendable, Equatable {
    public let insertedCount: Int
    public let skippedDuplicateCount: Int
    public let insertedArticles: [Article]

    public init(insertedCount: Int, skippedDuplicateCount: Int, insertedArticles: [Article]) {
        self.insertedCount = insertedCount
        self.skippedDuplicateCount = skippedDuplicateCount
        self.insertedArticles = insertedArticles
    }
}

private struct VaultSnapshot: Codable, Sendable {
    var schemaVersion: Int = 1
    var articles: [Article] = []
    var subscriptions: [FeedSubscription] = []
}

public actor ArticleStore {
    public let storageDirectory: URL
    private let vaultFileURL: URL
    private var snapshot: VaultSnapshot
    private var isLoaded = false
    public private(set) var lastCorruptedVaultBackupURL: URL?

    public init(storageDirectory: URL) {
        self.storageDirectory = storageDirectory
        self.vaultFileURL = storageDirectory.appendingPathComponent("readlocal_vault.json")
        self.snapshot = VaultSnapshot()
    }

    public static func defaultStorageDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("ReadLocal", isDirectory: true)
    }

    // MARK: - Persistence

    public func loadIfNeeded() throws {
        guard !isLoaded else { return }
        try reload()
    }

    public func reload() throws {
        if FileSecurityUtilities.isSymbolicLink(at: storageDirectory)
            || FileSecurityUtilities.isSymbolicLink(at: vaultFileURL) {
            throw ArticleStoreError.unsafeStoragePath(vaultFileURL.lastPathComponent)
        }
        if !FileManager.default.fileExists(atPath: vaultFileURL.path) {
            snapshot = VaultSnapshot()
            isLoaded = true
            return
        }
        let data = try Data(contentsOf: vaultFileURL)
        guard !data.isEmpty else {
            lastCorruptedVaultBackupURL = FileSecurityUtilities.quarantineCorruptedFile(at: vaultFileURL)
            snapshot = VaultSnapshot()
            isLoaded = true
            return
        }
        let decoder = Self.makeDecoder()
        do {
            snapshot = try decoder.decode(VaultSnapshot.self, from: data)
            isLoaded = true
        } catch {
            // Quarantine corrupted vault so user data is preserved and app remains usable
            lastCorruptedVaultBackupURL = FileSecurityUtilities.quarantineCorruptedFile(at: vaultFileURL)
            snapshot = VaultSnapshot()
            isLoaded = true
        }
    }

    private func persist() throws {
        if FileSecurityUtilities.isSymbolicLink(at: storageDirectory)
            || FileSecurityUtilities.isSymbolicLink(at: vaultFileURL) {
            throw ArticleStoreError.unsafeStoragePath(vaultFileURL.lastPathComponent)
        }
        try FileManager.default.createDirectory(at: storageDirectory, withIntermediateDirectories: true)
        let encoder = Self.makeEncoder()
        let data = try encoder.encode(snapshot)
        #if os(iOS)
        try data.write(to: vaultFileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: vaultFileURL, options: [.atomic])
        #endif
    }

    private func persistOrRollback(previousSnapshot: VaultSnapshot) throws {
        do {
            try persist()
        } catch {
            snapshot = previousSnapshot
            throw error
        }
    }

    private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    // MARK: - Article Queries

    public func allArticles() throws -> [Article] {
        try loadIfNeeded()
        return snapshot.articles.sorted { $0.savedAt > $1.savedAt }
    }

    public func articles(
        status: ReadingStatus? = nil,
        favoritesOnly: Bool = false,
        tag: String? = nil
    ) throws -> [Article] {
        try loadIfNeeded()
        let normalizedTag = tag?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return snapshot.articles
            .filter { article in
                if let status, article.status != status {
                    return false
                }
                if favoritesOnly && !article.isFavorite {
                    return false
                }
                if let normalizedTag, !normalizedTag.isEmpty, !article.tags.contains(normalizedTag) {
                    return false
                }
                return true
            }
            .sorted { $0.savedAt > $1.savedAt }
    }

    public func article(id: UUID) throws -> Article? {
        try loadIfNeeded()
        return snapshot.articles.first { $0.id == id }
    }

    public func allTags() throws -> [String] {
        try loadIfNeeded()
        var set = Set<String>()
        for article in snapshot.articles {
            set.formUnion(article.tags)
        }
        return set.sorted()
    }

    // MARK: - Article Mutations

    /// Saves a new article or updates an existing one with the same ID.
    /// If an article with a matching canonical URL or external GUID already exists (and different ID),
    /// returns the existing article without duplicating unless `allowDuplicate` is true.
    @discardableResult
    public func saveArticle(_ article: Article, allowDuplicate: Bool = false) throws -> Article {
        try loadIfNeeded()
        var updated = article
        updated.tags = Article.normalizeTags(article.tags)
        updated.readingProgress = min(max(article.readingProgress, 0.0), 1.0)
        updated.updatedAt = Date()

        let previousSnapshot = snapshot
        if let idx = snapshot.articles.firstIndex(where: { $0.id == updated.id }) {
            snapshot.articles[idx] = updated
            try persistOrRollback(previousSnapshot: previousSnapshot)
            return updated
        }

        if !allowDuplicate, let existing = findDuplicate(of: updated) {
            return existing
        }

        snapshot.articles.append(updated)
        try persistOrRollback(previousSnapshot: previousSnapshot)
        return updated
    }

    public func deleteArticle(id: UUID) throws {
        try loadIfNeeded()
        guard let idx = snapshot.articles.firstIndex(where: { $0.id == id }) else {
            throw ArticleStoreError.articleNotFound(id)
        }
        let previousSnapshot = snapshot
        snapshot.articles.remove(at: idx)
        try persistOrRollback(previousSnapshot: previousSnapshot)
    }

    @discardableResult
    public func setStatus(_ status: ReadingStatus, for articleID: UUID) throws -> Article {
        try mutateArticle(id: articleID) { article in
            article.status = status
        }
    }

    @discardableResult
    public func toggleFavorite(for articleID: UUID) throws -> Article {
        try mutateArticle(id: articleID) { article in
            article.isFavorite.toggle()
        }
    }

    @discardableResult
    public func updateReadingProgress(_ progress: Double, for articleID: UUID) throws -> Article {
        try mutateArticle(id: articleID) { article in
            article.readingProgress = min(max(progress, 0.0), 1.0)
        }
    }

    @discardableResult
    public func addTag(_ tag: String, to articleID: UUID) throws -> Article {
        try mutateArticle(id: articleID) { article in
            article.tags = Article.normalizeTags(article.tags + [tag])
        }
    }

    @discardableResult
    public func removeTag(_ tag: String, from articleID: UUID) throws -> Article {
        let normalized = tag.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return try mutateArticle(id: articleID) { article in
            article.tags.removeAll { $0 == normalized }
        }
    }

    // MARK: - Highlights

    @discardableResult
    public func addHighlight(_ highlight: Highlight, to articleID: UUID) throws -> Article {
        try mutateArticle(id: articleID) { article in
            article.highlights.append(highlight)
        }
    }

    @discardableResult
    public func updateHighlight(_ highlight: Highlight, in articleID: UUID) throws -> Article {
        try mutateArticle(id: articleID) { article in
            guard let hIdx = article.highlights.firstIndex(where: { $0.id == highlight.id }) else {
                throw ArticleStoreError.highlightNotFound(highlight.id)
            }
            var copy = highlight
            copy.updatedAt = Date()
            article.highlights[hIdx] = copy
        }
    }

    @discardableResult
    public func deleteHighlight(id highlightID: UUID, from articleID: UUID) throws -> Article {
        try mutateArticle(id: articleID) { article in
            guard let hIdx = article.highlights.firstIndex(where: { $0.id == highlightID }) else {
                throw ArticleStoreError.highlightNotFound(highlightID)
            }
            article.highlights.remove(at: hIdx)
        }
    }

    private func mutateArticle(id: UUID, _ mutate: (inout Article) throws -> Void) throws -> Article {
        try loadIfNeeded()
        guard let idx = snapshot.articles.firstIndex(where: { $0.id == id }) else {
            throw ArticleStoreError.articleNotFound(id)
        }
        let previousSnapshot = snapshot
        do {
            try mutate(&snapshot.articles[idx])
            snapshot.articles[idx].updatedAt = Date()
            let updated = snapshot.articles[idx]
            try persist()
            return updated
        } catch {
            snapshot = previousSnapshot
            throw error
        }
    }

    private func findDuplicate(of candidate: Article) -> Article? {
        let candidateGUID = candidate.externalGUID?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let candidateURLKey = candidate.effectiveURL.map { FeedEntry.canonicalURLKey($0) }

        for existing in snapshot.articles {
            if let candidateGUID, !candidateGUID.isEmpty,
               let existingGUID = existing.externalGUID?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
               existingGUID == candidateGUID {
                return existing
            }
            if let candidateURLKey,
               let existingURL = existing.effectiveURL,
               FeedEntry.canonicalURLKey(existingURL) == candidateURLKey {
                return existing
            }
        }
        return nil
    }

    // MARK: - Feed Subscriptions & Ingestion

    public func allSubscriptions() throws -> [FeedSubscription] {
        try loadIfNeeded()
        return snapshot.subscriptions.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    @discardableResult
    public func saveSubscription(_ subscription: FeedSubscription) throws -> FeedSubscription {
        try loadIfNeeded()
        let previousSnapshot = snapshot
        if let idx = snapshot.subscriptions.firstIndex(where: { $0.id == subscription.id }) {
            snapshot.subscriptions[idx] = subscription
            try persistOrRollback(previousSnapshot: previousSnapshot)
            return subscription
        }
        let candidateKey = FeedEntry.canonicalURLKey(subscription.feedURL)
        if let existing = snapshot.subscriptions.first(where: { FeedEntry.canonicalURLKey($0.feedURL) == candidateKey }) {
            return existing
        }
        snapshot.subscriptions.append(subscription)
        try persistOrRollback(previousSnapshot: previousSnapshot)
        return subscription
    }

    public func deleteSubscription(id: UUID) throws {
        try loadIfNeeded()
        guard let idx = snapshot.subscriptions.firstIndex(where: { $0.id == id }) else {
            throw ArticleStoreError.feedNotFound(id)
        }
        let previousSnapshot = snapshot
        snapshot.subscriptions.remove(at: idx)
        try persistOrRollback(previousSnapshot: previousSnapshot)
    }

    @discardableResult
    public func ingest(
        feed: ParsedFeed,
        subscriptionID: UUID? = nil,
        defaultTags: [String] = []
    ) throws -> FeedIngestionSummary {
        try loadIfNeeded()
        let previousSnapshot = snapshot
        let extractor = ArticleExtractor()
        var inserted: [Article] = []
        var skipped = 0

        // Pre-index existing GUIDs and canonical URLs for O(N + M) deduplication
        var existingGUIDs = Set<String>()
        var existingURLKeys = Set<String>()
        existingGUIDs.reserveCapacity(snapshot.articles.count)
        existingURLKeys.reserveCapacity(snapshot.articles.count)
        for existing in snapshot.articles {
            if let g = existing.externalGUID?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !g.isEmpty {
                existingGUIDs.insert(g)
            }
            if let u = existing.effectiveURL {
                existingURLKeys.insert(FeedEntry.canonicalURLKey(u))
            }
        }

        for entry in feed.entries {
            let htmlPayload = entry.contentHTML ?? entry.summary ?? ""
            let extracted = extractor.extract(html: htmlPayload, baseURL: entry.link ?? feed.siteURL)
            let mergedMarkdown = extracted.markdown.isEmpty ? (entry.summary ?? "") : extracted.markdown
            let (wordCount, readingTime) = ArticleExtractor.estimateReadingMetrics(from: mergedMarkdown)
            let combinedTags = Article.normalizeTags(defaultTags + entry.categories)

            let candidate = Article(
                title: entry.title.isEmpty ? extracted.title : entry.title,
                author: entry.author ?? extracted.author,
                sourceURL: entry.link ?? feed.siteURL,
                canonicalURL: entry.link ?? extracted.canonicalURL,
                feedID: subscriptionID,
                externalGUID: entry.guid ?? entry.deduplicationKey,
                excerpt: extracted.excerpt.isEmpty ? (entry.summary ?? "") : extracted.excerpt,
                markdownBody: mergedMarkdown,
                codeBlocks: extracted.codeBlocks,
                wordCount: wordCount,
                readingTimeMinutes: readingTime,
                publishedAt: entry.effectiveDate ?? extracted.publishedAt,
                tags: combinedTags
            )

            let guidKey = candidate.externalGUID?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let urlKey = candidate.effectiveURL.map { FeedEntry.canonicalURLKey($0) }
            let isDuplicate = (guidKey.map { !$0.isEmpty && existingGUIDs.contains($0) } ?? false)
                || (urlKey.map { existingURLKeys.contains($0) } ?? false)

            if isDuplicate {
                skipped += 1
                continue
            }

            if let guidKey, !guidKey.isEmpty { existingGUIDs.insert(guidKey) }
            if let urlKey { existingURLKeys.insert(urlKey) }
            snapshot.articles.append(candidate)
            inserted.append(candidate)
        }

        if let subscriptionID,
           let idx = snapshot.subscriptions.firstIndex(where: { $0.id == subscriptionID }) {
            snapshot.subscriptions[idx].lastSyncedAt = Date()
            snapshot.subscriptions[idx].lastError = nil
            if snapshot.subscriptions[idx].title.isEmpty {
                snapshot.subscriptions[idx].title = feed.title
            }
        }

        if !inserted.isEmpty || subscriptionID != nil {
            try persistOrRollback(previousSnapshot: previousSnapshot)
        }

        return FeedIngestionSummary(
            insertedCount: inserted.count,
            skippedDuplicateCount: skipped,
            insertedArticles: inserted
        )
    }

    // MARK: - Full-Text Search

    public func search(
        query: String,
        status: ReadingStatus? = nil,
        favoritesOnly: Bool = false
    ) throws -> [ArticleSearchResult] {
        try loadIfNeeded()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let fullPhrase = Self.normalizeSearchText(trimmed)
        let terms = Self.tokenizeSearchQuery(trimmed)
        guard !terms.isEmpty else { return [] }

        var results: [ArticleSearchResult] = []

        for article in snapshot.articles {
            if let status, article.status != status { continue }
            if favoritesOnly && !article.isFavorite { continue }

            let titleNorm = Self.normalizeSearchText(article.title)
            let authorNorm = Self.normalizeSearchText(article.author ?? "")
            let bodyNorm = Self.normalizeSearchText(article.markdownBody)
            let tagsNorm = article.tags.map(Self.normalizeSearchText)
            let codePairs: [(original: String, normalized: String)] = article.codeBlocks.map {
                ($0.code, Self.normalizeSearchText("\($0.language ?? "") \($0.code)"))
            }
            let quotePairs: [(original: String, normalized: String)] = article.highlights.map {
                ($0.quote, Self.normalizeSearchText($0.quote))
            }
            let notePairs: [(original: String, normalized: String)] = article.highlights.compactMap { h in
                guard let note = h.note, !note.isEmpty else { return nil }
                return (note, Self.normalizeSearchText(note))
            }

            // Every search term must match at least one searchable field (AND semantics) without huge blob allocs
            let allMatched = terms.allSatisfy { term in
                titleNorm.contains(term)
                    || (!authorNorm.isEmpty && authorNorm.contains(term))
                    || bodyNorm.contains(term)
                    || tagsNorm.contains(where: { $0.contains(term) })
                    || codePairs.contains(where: { $0.normalized.contains(term) })
                    || quotePairs.contains(where: { $0.normalized.contains(term) })
                    || notePairs.contains(where: { $0.normalized.contains(term) })
            }
            guard allMatched else { continue }

            var score = 0
            var matchedFields: [SearchMatchField] = []
            var snippet: String?

            func record(_ field: SearchMatchField, points: Int) {
                score += points
                if !matchedFields.contains(field) {
                    matchedFields.append(field)
                }
            }

            for term in terms {
                if titleNorm.contains(term) {
                    record(.title, points: 40)
                }
                if !authorNorm.isEmpty && authorNorm.contains(term) {
                    record(.author, points: 20)
                }
                if tagsNorm.contains(where: { $0.contains(term) }) {
                    record(.tag, points: 30)
                }
                if let matchedQuote = quotePairs.first(where: { $0.normalized.contains(term) }) {
                    record(.highlight, points: 28)
                    if snippet == nil {
                        snippet = Self.makeSnippet(in: matchedQuote.original, term: term)
                    }
                }
                if let matchedNote = notePairs.first(where: { $0.normalized.contains(term) }) {
                    record(.note, points: 26)
                    if snippet == nil {
                        snippet = Self.makeSnippet(in: matchedNote.original, term: term)
                    }
                }
                if let matchedCode = codePairs.first(where: { $0.normalized.contains(term) }) {
                    record(.codeBlock, points: 24)
                    if snippet == nil {
                        snippet = Self.makeSnippet(in: matchedCode.original, term: term)
                    }
                }
                if bodyNorm.contains(term) {
                    record(.body, points: 15)
                    if snippet == nil {
                        snippet = Self.makeSnippet(in: article.markdownBody, term: term)
                    }
                }
            }

            // Phrase bonus
            if !fullPhrase.isEmpty {
                if titleNorm.contains(fullPhrase) { score += 25 }
                if bodyNorm.contains(fullPhrase) { score += 10 }
            }

            results.append(ArticleSearchResult(
                article: article,
                score: score,
                matchedFields: matchedFields,
                snippet: snippet ?? article.excerpt.nonEmptyOrNil
            ))
        }

        return results.sorted { lhs, rhs in
            if lhs.score != rhs.score {
                return lhs.score > rhs.score
            }
            return lhs.article.savedAt > rhs.article.savedAt
        }
    }

    private static func normalizeSearchText(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }

    /// Splits query on whitespace and on CJK <-> non-CJK script boundaries so mixed queries like "Swift并发"
    /// match articles containing "Swift 并发" as well as "Swift并发".
    private static func tokenizeSearchQuery(_ raw: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var currentIsCJK: Bool?

        func flush() {
            let norm = normalizeSearchText(current).trimmingCharacters(in: .whitespacesAndNewlines)
            if !norm.isEmpty && !tokens.contains(norm) {
                tokens.append(norm)
            }
            current = ""
            currentIsCJK = nil
        }

        for scalar in raw.unicodeScalars {
            if CharacterSet.whitespacesAndNewlines.contains(scalar) {
                flush()
                continue
            }
            let isCJK = isCJKScalar(scalar)
            if let prev = currentIsCJK, prev != isCJK {
                flush()
            }
            current.unicodeScalars.append(scalar)
            currentIsCJK = isCJK
        }
        flush()
        return tokens
    }

    private static func isCJKScalar(_ scalar: UnicodeScalar) -> Bool {
        switch scalar.value {
        case 0x4E00...0x9FFF, 0x3400...0x4DBF, 0x3040...0x30FF, 0xAC00...0xD7AF, 0xF900...0xFAFF:
            return true
        default:
            return false
        }
    }

    private static func makeSnippet(in text: String, term: String, radius: Int = 70) -> String {
        guard let range = text.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) else {
            return String(text.prefix(140))
        }
        let startIndex = text.index(range.lowerBound, offsetBy: -radius, limitedBy: text.startIndex) ?? text.startIndex
        let endIndex = text.index(range.upperBound, offsetBy: radius, limitedBy: text.endIndex) ?? text.endIndex
        var slice = String(text[startIndex..<endIndex])
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if startIndex > text.startIndex { slice = "…" + slice }
        if endIndex < text.endIndex { slice += "…" }
        return slice
    }
}
