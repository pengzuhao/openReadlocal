import Foundation
import os
import Testing
@testable import ReadLocalCore

// MARK: - Mock URLProtocol for deterministic FeedFetcher SSRF / Redirect / Streaming tests

private final class MockFetchURLProtocol: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest) throws -> (HTTPURLResponse, Data)

    private static let handlerLock = OSAllocatedUnfairLock<[String: Handler]>(initialState: [:])

    static func register(host: String, handler: @escaping Handler) {
        handlerLock.withLock { $0[host.lowercased()] = handler }
    }

    static func unregister(host: String) {
        _ = handlerLock.withLock { $0.removeValue(forKey: host.lowercased()) }
    }

    override class func canInit(with request: URLRequest) -> Bool {
        guard let host = request.url?.host()?.lowercased() else { return false }
        return handlerLock.withLock { $0[host] != nil }
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let host = request.url?.host()?.lowercased(),
              let handler = Self.handlerLock.withLock({ $0[host] }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
            return
        }
        do {
            let (response, data) = try handler(request)
            if (300...399).contains(response.statusCode),
               let location = response.value(forHTTPHeaderField: "Location"),
               let targetURL = URL(string: location, relativeTo: request.url)?.absoluteURL {
                let redirectRequest = URLRequest(url: targetURL)
                client?.urlProtocol(self, wasRedirectedTo: redirectRequest, redirectResponse: response)
                return
            }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if !data.isEmpty {
                client?.urlProtocol(self, didLoad: data)
            }
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

@Suite("Security, Concurrency & Regression Tests")
struct SecurityAndRegressionTests {

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ReadLocalSecurityTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makeMockSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockFetchURLProtocol.self]
        return URLSession(configuration: config)
    }

    // MARK: - 1. XML Entity Expansion (XXE & Billion Laughs) + Atom/OPML Edge Cases

    @Test("FeedParser and OPMLCodec reject Billion Laughs internal entity expansion and oversized XML")
    func xmlParsersRejectEntityExpansionAndOversizedPayloads() {
        let billionLaughsRSS = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE rss [
          <!ENTITY lol "lol">
          <!ENTITY lol2 "&lol;&lol;&lol;&lol;&lol;&lol;&lol;&lol;&lol;&lol;">
          <!ENTITY lol3 "&lol2;&lol2;&lol2;&lol2;&lol2;&lol2;&lol2;&lol2;">
        ]>
        <rss version="2.0"><channel><title>&lol3;</title></channel></rss>
        """
        #expect {
            _ = try FeedParser().parse(xmlString: billionLaughsRSS)
        } throws: { error in
            if case FeedParserError.invalidXML = error { return true }
            return false
        }

        let xxeOPML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE opml [
          <!ENTITY ext SYSTEM "file:///etc/passwd">
        ]>
        <opml version="2.0"><head><title>&ext;</title></head><body></body></opml>
        """
        #expect {
            _ = try OPMLCodec().parse(xmlString: xxeOPML)
        } throws: { error in
            if case OPMLCodecError.invalidXML = error { return true }
            return false
        }

        let oversizedOPML = "<opml version=\"2.0\"><body>" + String(repeating: " ", count: 2048) + "</body></opml>"
        #expect {
            _ = try OPMLCodec(maxXMLBytes: 1024).parse(xmlString: oversizedOPML)
        } throws: { error in
            if case OPMLCodecError.invalidXML = error { return true }
            return false
        }
    }

    @Test("FeedParser isolates Atom <source> metadata, prefers HTML alternate link, and OPML handles CDATA + XML 1.0 control chars")
    func atomSourceIsolationAndOPMLControlCharSanitization() throws {
        let atom = """
        <?xml version="1.0" encoding="utf-8"?>
        <feed xmlns="http://www.w3.org/2005/Atom">
          <title>Aggregator</title>
          <entry>
            <id>entry-real-id</id>
            <title>Real Entry Title</title>
            <link href="https://example.org/entry.pdf" rel="alternate" type="application/pdf" />
            <link href="https://example.org/entry.html" rel="alternate" type="text/html" />
            <source>
              <id>source-other-id</id>
              <title>Original Feed Title Should Not Overwrite Entry</title>
              <link href="https://other.example.org/wrong" rel="alternate" />
            </source>
            <summary>Summary text</summary>
          </entry>
        </feed>
        """
        let feed = try FeedParser().parse(xmlString: atom)
        #expect(feed.entries.count == 1)
        #expect(feed.entries[0].guid == "entry-real-id")
        #expect(feed.entries[0].title == "Real Entry Title")
        #expect(feed.entries[0].link?.absoluteString == "https://example.org/entry.html")

        // OPML export strips illegal XML 1.0 control chars (\u{0000}, \u{000B}) and parses CDATA head title
        let sub = FeedSubscription(
            title: "Clean\u{0000}\u{000B}Feed",
            feedURL: URL(string: "https://clean.example.com/rss.xml")!
        )
        let exported = OPMLCodec().export(subscriptions: [sub], title: "My\u{0007}Feeds")
        let roundTripped = try OPMLCodec().parse(xmlString: exported)
        #expect(roundTripped.title == "MyFeeds")
        #expect(roundTripped.outlines.first?.title == "CleanFeed")

        let cdataOPML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <opml version="2.0">
          <head><title><![CDATA[CDATA Subscriptions]]></title></head>
          <body><outline type="rss" text="Swift" xmlUrl="https://swift.org/atom.xml"/></body>
        </opml>
        """
        let parsedCDATA = try OPMLCodec().parse(xmlString: cdataOPML)
        #expect(parsedCDATA.title == "CDATA Subscriptions")
        #expect(parsedCDATA.outlines.count == 1)

        // Ensure an RSS entry discussing <!ENTITY inside CDATA content is NOT falsely blocked
        let xmlSecurityBlogRSS = """
        <?xml version="1.0" encoding="UTF-8"?>
        <rss version="2.0">
          <channel>
            <title>Security Blog</title>
            <item>
              <guid>blog-xxe-1</guid>
              <title>Understanding XXE</title>
              <description><![CDATA[Never trust <!ENTITY xxe SYSTEM "file:///etc/passwd"> in untrusted XML.]]></description>
            </item>
          </channel>
        </rss>
        """
        let blogFeed = try FeedParser().parse(xmlString: xmlSecurityBlogRSS)
        #expect(blogFeed.entries.count == 1)
        #expect(blogFeed.entries[0].summary?.contains("<!ENTITY") == true)
    }

    // MARK: - 2. ArticleExtractor XSS, Scheme Validation & Markdown Injection

    @Test("ArticleExtractor strips unsafe link/image/canonical schemes and neutralizes Markdown injection")
    func articleExtractorSanitizesSchemesAndMarkdownInjection() {
        let html = """
        <html>
        <head>
          <link rel="canonical" href="javascript:alert(1)" />
        </head>
        <body>
          <article>
            <h1>Security Audit</h1>
            <p>
              <a href="vbscript:msgbox(1)">BadVB</a>
              <a href="data:text/html,&lt;script&gt;alert(1)&lt;/script&gt;">BadData</a>
              <a href="file:///etc/passwd">BadFile</a>
              <a href="java&#x0a;script:alert(1)">ObfuscatedJS</a>
              <a href="https://example.com/ok?x=(1)&amp;y=2">Safe [Bracket] Link</a>
            </p>
            <p>
              <img src="data:image/svg+xml,&lt;svg onload=alert(1)&gt;" alt="bad-svg" />
              <img src="file:///etc/passwd" alt="bad-file" />
              <img src="https://cdn.example.com/pic_(1).png" alt="Evil](https://evil.com) ![img" />
            </p>
            <pre><code data-lang="swift&#10;# Injected">````\nlet x = 1\n````</code></pre>
          </article>
        </body>
        </html>
        """

        let extracted = ArticleExtractor().extract(html: html, baseURL: URL(string: "https://safe.example.com/post"))

        // Canonical javascript: rejected; falls back to baseURL
        #expect(extracted.canonicalURL?.absoluteString == "https://safe.example.com/post")

        // Unsafe schemes must never appear in Markdown
        #expect(!extracted.markdown.contains("vbscript:"))
        #expect(!extracted.markdown.contains("data:text/html"))
        #expect(!extracted.markdown.contains("data:image/svg+xml"))
        #expect(!extracted.markdown.contains("file:///etc/passwd"))
        #expect(!extracted.markdown.contains("javascript:"))

        // Link text kept for stripped links; safe link brackets & parens escaped
        #expect(extracted.markdown.contains("BadVB"))
        #expect(extracted.markdown.contains(#"[Safe \[Bracket\] Link](https://example.com/ok?x=%281%29&y=2)"#))

        // Image alt brackets escaped and parens percent-encoded so Markdown injection fails
        #expect(extracted.markdown.contains(#"![Evil\](https://evil.com) !\[img](https://cdn.example.com/pic_%281%29.png)"#))

        // Code block containing 4 backticks uses a 5-backtick fence and drops injected language tag
        #expect(extracted.markdown.contains("`````\n````\nlet x = 1\n````\n`````"))
        #expect(!extracted.markdown.contains("# Injected"))

        // Verify round-trip through MarkdownBlockParser keeps code block intact
        let blocks = MarkdownBlockParser.parse(extracted.markdown)
        let codeBlock = blocks.compactMap { block -> String? in
            if case .codeBlock(_, _, let code) = block { return code }
            return nil
        }.first
        #expect(codeBlock?.contains("````") == true)
    }

    @Test("ArticleExtractor preserves safe https/mailto links and resolves relative image URLs")
    func articleExtractorPreservesSafeLinksAndRelativeImages() {
        let html = """
        <article>
          <h1>Valid Content</h1>
          <p>Contact <a href="mailto:team@example.com">Team</a> or read <a href="/docs/guide">Guide</a>.</p>
          <p><img src="/assets/diagram.png" alt="Architecture Diagram" /></p>
        </article>
        """
        let extracted = ArticleExtractor().extract(html: html, baseURL: URL(string: "https://docs.example.com/posts/1"))
        #expect(extracted.markdown.contains("[Team](mailto:team@example.com)"))
        #expect(extracted.markdown.contains("[Guide](https://docs.example.com/docs/guide)"))
        #expect(extracted.markdown.contains("![Architecture Diagram](https://docs.example.com/assets/diagram.png)"))
    }

    // MARK: - 3. MarkdownExporter Injection & Safe Filename Regression

    @Test("MarkdownExporter blocks YAML CR/control injection, Markdown heading breakout, unsafe URLs, and reserved filenames")
    func markdownExporterHardening() {
        let malicious = Article(
            title: "Hello\r\n---\ninjected: true",
            author: "Alice\n**Evil**",
            sourceURL: URL(string: "javascript:alert(1)"),
            markdownBody: "Body text.",
            tags: ["tag1\r\nevil: true"],
            highlights: [
                Highlight(
                    quote: "Quoted line",
                    note: "First note line\nSecond note line",
                    color: .yellow,
                    sectionHeading: "Sec\n> Injected"
                )
            ]
        )

        let exporter = MarkdownExporter()
        let md = exporter.export(article: malicious)

        // YAML frontmatter must escape CR/LF so no extra YAML keys are injected
        #expect(md.contains(#"title: "Hello\r\n---\ninjected: true""#))
        #expect(md.contains(#"  - "tag1\r\nevil: true""#))
        // Heading line is single-line
        #expect(md.contains("# Hello --- injected: true"))
        // Unsafe javascript: source URL omitted from Markdown subtitle link
        #expect(!md.contains("](javascript:"))
        // Section heading newline flattened inside Obsidian callout
        #expect(md.contains("> [!quote] Yellow Highlight — Sec > Injected"))
        // Multiline note continues indented cleanly
        #expect(md.contains("- **Note:** First note line\n  Second note line"))

        // Reserved cross-platform filenames & path traversal titles map safely
        let reserved = Article(title: "CON", markdownBody: "x")
        let traversal = Article(title: "../../../etc/passwd", markdownBody: "x")
        #expect(exporter.suggestedFilename(for: reserved) == "readlocal-article.md")
        let traversalName = exporter.suggestedFilename(for: traversal)
        #expect(!traversalName.contains("/"))
        #expect(!traversalName.contains(".."))
        #expect(traversalName.hasSuffix(".md"))
    }

    // MARK: - 4. SSRF, Redirect Validation & Streaming Cap in FeedFetcher & OfflineImageCache

    @Test("FeedFetcher and OfflineImageCache block loopback, RFC1918, metadata, obfuscated IPv4, and IPv4-mapped IPv6 hosts")
    func ssrfBlocksPrivateAndObfuscatedHosts() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let blockedURLs = [
            "http://localhost/admin",
            "http://127.0.0.1/secret",
            "http://127.1/secret",
            "http://0x7f000001/secret",
            "http://169.254.169.254/latest/meta-data/",
            "http://10.0.0.5/internal",
            "http://192.168.1.1/router",
            "http://172.16.0.1/internal",
            "http://[::1]/loopback",
            "http://[::ffff:127.0.0.1]/mapped",
            "http://metadata.google.internal/computeMetadata/v1/",
            "http://printer.local/status"
        ]

        let fetcher = FeedFetcher(session: makeMockSession())
        let cache = OfflineImageCache(cacheDirectory: dir) { _ in
            Issue.record("Fetcher must never be invoked for blocked SSRF hosts")
            return Data([0x01])
        }

        for raw in blockedURLs {
            let url = try #require(URL(string: raw))
            await #expect {
                _ = try await fetcher.fetchData(from: url)
            } throws: { error in
                if case NetworkFetchError.blockedHost = error { return true }
                return false
            }

            await #expect {
                _ = try await cache.imageData(for: url)
            } throws: { error in
                if case OfflineImageCacheError.blockedHost = error { return true }
                return false
            }
        }
    }

    @Test("FeedFetcher blocks redirect to metadata IP, enforces streaming byte cap, and allows valid public fetch")
    func feedFetcherRedirectBlockingStreamingCapAndValidFetch() async throws {
        let publicHost = "public-\(UUID().uuidString.prefix(8).lowercased()).example.com"
        defer { MockFetchURLProtocol.unregister(host: publicHost) }

        MockFetchURLProtocol.register(host: publicHost) { request in
            let path = request.url?.path ?? "/"
            if path == "/redirect-ssrf" {
                let resp = HTTPURLResponse(
                    url: request.url!,
                    statusCode: 302,
                    httpVersion: nil,
                    headerFields: ["Location": "http://169.254.169.254/latest/meta-data/"]
                )!
                return (resp, Data())
            }
            if path == "/redirect-file" {
                let resp = HTTPURLResponse(
                    url: request.url!,
                    statusCode: 302,
                    httpVersion: nil,
                    headerFields: ["Location": "file:///etc/passwd"]
                )!
                return (resp, Data())
            }
            if path == "/huge" {
                let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (resp, Data(repeating: 0x41, count: 2048))
            }
            let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (resp, Data("<article><h1>OK</h1><p>Hello world</p></article>".utf8))
        }

        let fetcher = FeedFetcher(session: makeMockSession(), maxResponseBytes: 1024)

        // Negative: redirect to AWS metadata IP blocked
        await #expect {
            _ = try await fetcher.fetchData(from: URL(string: "https://\(publicHost)/redirect-ssrf")!)
        } throws: { error in
            if case NetworkFetchError.blockedHost = error { return true }
            return false
        }

        // Negative: redirect to file:// scheme blocked
        await #expect {
            _ = try await fetcher.fetchData(from: URL(string: "https://\(publicHost)/redirect-file")!)
        } throws: { error in
            if case NetworkFetchError.unsupportedURLScheme("file") = error { return true }
            return false
        }

        // Negative: streaming byte cap enforced
        await #expect {
            _ = try await fetcher.fetchData(from: URL(string: "https://\(publicHost)/huge")!)
        } throws: { error in
            if case NetworkFetchError.responseTooLarge = error { return true }
            return false
        }

        // Positive: valid public HTML fetch succeeds
        let article = try await fetcher.fetchArticle(from: URL(string: "https://\(publicHost)/ok")!)
        #expect(article.title == "OK")
        #expect(article.markdownBody.contains("Hello world"))
    }

    // MARK: - 5. Symlink Rejection, Path Traversal & Corrupt JSON Recovery

    @Test("OfflineImageCache, ArticleStore, and ShareQueueStore reject symlinks, sanitize paths, and recover from corrupt JSON")
    func storageSymlinkProtectionPathTraversalAndCorruptionRecovery() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let outsideSecret = dir.appendingPathComponent("outside-secret.txt")
        try Data("TOP-SECRET".utf8).write(to: outsideSecret)

        // 1. OfflineImageCache symlink rejection
        let imgDir = dir.appendingPathComponent("imgs", isDirectory: true)
        try FileManager.default.createDirectory(at: imgDir, withIntermediateDirectories: true)
        let cache = OfflineImageCache(cacheDirectory: imgDir)
        let imgURL = URL(string: "https://cdn.example.com/logo.png")!
        let expectedCacheFile = try await cache.cacheFileURL(for: imgURL)
        try FileManager.default.createSymbolicLink(at: expectedCacheFile, withDestinationURL: outsideSecret)

        await #expect {
            _ = try await cache.cachedData(for: imgURL)
        } throws: { error in
            if case OfflineImageCacheError.unsafeFilePath = error { return true }
            return false
        }
        await #expect {
            _ = try await cache.store(Data([0x01, 0x02]), for: imgURL)
        } throws: { error in
            if case OfflineImageCacheError.unsafeFilePath = error { return true }
            return false
        }

        // 2. ArticleStore symlink rejection & corrupt JSON quarantine recovery
        let symlinkVaultDir = dir.appendingPathComponent("symvault", isDirectory: true)
        try FileManager.default.createDirectory(at: symlinkVaultDir, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: symlinkVaultDir.appendingPathComponent("readlocal_vault.json"),
            withDestinationURL: outsideSecret
        )
        let symStore = ArticleStore(storageDirectory: symlinkVaultDir)
        await #expect {
            _ = try await symStore.allArticles()
        } throws: { error in
            if case ArticleStoreError.unsafeStoragePath = error { return true }
            return false
        }

        let corruptDir = dir.appendingPathComponent("corruptvault", isDirectory: true)
        try FileManager.default.createDirectory(at: corruptDir, withIntermediateDirectories: true)
        let corruptVault = corruptDir.appendingPathComponent("readlocal_vault.json")
        try Data("{corrupted json".utf8).write(to: corruptVault)

        let recoveredStore = ArticleStore(storageDirectory: corruptDir)
        #expect(try await recoveredStore.allArticles().isEmpty)
        let backupURL = try #require(await recoveredStore.lastCorruptedVaultBackupURL)
        #expect(FileManager.default.fileExists(atPath: backupURL.path))
        // Store remains fully usable after quarantine
        _ = try await recoveredStore.saveArticle(Article(title: "Fresh After Recovery", markdownBody: "Works!"))
        #expect(try await recoveredStore.allArticles().count == 1)

        // 3. ShareQueueStore path traversal, scheme rejection, corrupt JSON recovery, and upsert
        let queueDir = dir.appendingPathComponent("queue", isDirectory: true)
        let traversalQueue = ShareQueueStore(directoryURL: queueDir, filename: "../../escaped.json")
        let queueFileURL = await traversalQueue.queueFileURL
        #expect(queueFileURL.deletingLastPathComponent().standardizedFileURL == queueDir.standardizedFileURL)
        #expect(queueFileURL.lastPathComponent == ShareQueueStore.defaultQueueFilename)

        await #expect(throws: ShareQueueError.unsupportedURLScheme("file")) {
            _ = try await traversalQueue.enqueue(url: URL(string: "file:///etc/passwd")!)
        }

        try FileManager.default.createDirectory(at: queueDir, withIntermediateDirectories: true)
        try Data("not-valid-json".utf8).write(to: queueFileURL)
        #expect(try await traversalQueue.pendingItems().isEmpty)

        // Positive: upsert updates metadata in-place preserving original id & sharedAt
        let first = try await traversalQueue.enqueue(url: URL(string: "https://example.com/shared")!, title: "Initial")
        let updated = try await traversalQueue.upsert(
            id: first.id,
            url: URL(string: "https://example.com/shared")!,
            title: "Updated Title",
            note: "Important note",
            tags: ["swift"]
        )
        #expect(updated.id == first.id)
        #expect(abs(updated.sharedAt.timeIntervalSince(first.sharedAt)) < 1.0)
        #expect(updated.title == "Updated Title")
        #expect(updated.tags == ["swift"])
    }

    // MARK: - 6. CJK/Diacritic Search, Escaped Table Pipes, FeedDateParser & Linear-Time Pathological Inputs

    @Test("ArticleStore search supports mixed CJK+Latin boundary queries and diacritic-insensitive matching")
    func cjkAndDiacriticSearch() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = ArticleStore(storageDirectory: dir)
        _ = try await store.saveArticle(
            Article(
                title: "Swift 并发与 Café 架构笔记",
                markdownBody: "深入理解 Swift 并发模型与 résumé 解析。"
            )
        )

        // Mixed Latin+CJK without space matches space-separated article text
        let cjkHits = try await store.search(query: "Swift并发")
        #expect(cjkHits.count == 1)

        // Diacritic-insensitive matching
        let diacriticHits = try await store.search(query: "cafe resume")
        #expect(diacriticHits.count == 1)
    }

    @Test("MarkdownBlockParser handles escaped pipes in table cells and stays linear on pathological inputs")
    func markdownTableEscapedPipesAndLinearPathologicalInputs() {
        let tableMD = """
        | Expression | Meaning |
        | --- | --- |
        | a \\| b | bitwise OR |
        | #hashtag | not a heading |
        """
        let blocks = MarkdownBlockParser.parse(tableMD)
        #expect(blocks.count == 1)
        if case .table(_, let table) = blocks[0] {
            #expect(table.headers == ["Expression", "Meaning"])
            #expect(table.rows.count == 2)
            #expect(table.rows[0] == ["a | b", "bitwise OR"])
            #expect(table.rows[1] == ["#hashtag", "not a heading"])
        } else {
            Issue.record("Expected table block")
        }

        // Paragraph followed by `#hashtag` (no space) stays inside paragraph
        let paraBlocks = MarkdownBlockParser.parse("First line\n#hashtag continuation")
        #expect(paraBlocks.count == 1)
        if case .paragraph(_, let text) = paraBlocks[0] {
            #expect(text == "First line #hashtag continuation")
        } else {
            Issue.record("Expected single paragraph")
        }

        // Pathological inputs must finish rapidly (O(n), not O(n²))
        let start = Date()
        let entityBomb = String(repeating: "&", count: 30_000)
        #expect(HTMLEntityDecoder.decode(entityBomb).count == 30_000)
        #expect(HTMLEntityDecoder.decode("&#0;&#x00;ok") == "\u{FFFD}\u{FFFD}ok")

        let imageBomb = String(repeating: "![", count: 8_000) + "]("
        let imageBombBlocks = MarkdownBlockParser.parse(imageBomb)
        #expect(imageBombBlocks.count == 1)

        let unclosedTagBomb = String(repeating: "<div attr='x' ", count: 8_000)
        _ = ArticleExtractor().extract(html: unclosedTagBomb)

        #expect(Date().timeIntervalSince(start) < 2.0)

        // FeedDateParser handles lowercase TZ & 2-digit year single-digit day
        #expect(FeedDateParser.parse("Mon, 5 Mar 25 12:00:00 gmt") != nil)
        #expect(FeedDateParser.parse("2025-03-10T12:00:00Z") != nil)
    }
}
