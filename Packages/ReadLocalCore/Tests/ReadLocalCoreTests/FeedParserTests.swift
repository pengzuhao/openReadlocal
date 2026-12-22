import Foundation
import Testing
@testable import ReadLocalCore

@Suite("FeedParser Tests")
struct FeedParserTests {

    @Test("Parses RSS 2.0 feed, normalizes RFC 822 dates, and deduplicates by GUID and link")
    func parsesRSS2WithDeduplication() throws {
        let rss = """
        <?xml version="1.0" encoding="UTF-8"?>
        <rss version="2.0" xmlns:content="http://purl.org/rss/1.0/modules/content/" xmlns:dc="http://purl.org/dc/elements/1.1/">
          <channel>
            <title>Systems Craft Weekly</title>
            <link>https://systems.example.com/</link>
            <description>Deep dives into compilers, kernels, and Swift.</description>
            <lastBuildDate>Mon, 10 Mar 2025 14:00:00 GMT</lastBuildDate>
            <item>
              <title>Zero-Copy Parsing in Swift</title>
              <link>https://systems.example.com/posts/zero-copy/</link>
              <guid isPermaLink="false">post-101</guid>
              <dc:creator>Marcus Lin</dc:creator>
              <pubDate>Mon, 10 Mar 2025 12:30:00 -0500</pubDate>
              <category>Swift</category>
              <category>Performance</category>
              <description>Short summary of zero-copy parsing.</description>
              <content:encoded><![CDATA[<p>Full HTML content with <pre><code class="language-swift">let slice = bytes[0..<8]</code></pre></p>]]></content:encoded>
            </item>
            <item>
              <title>Zero-Copy Parsing in Swift (Duplicate GUID)</title>
              <link>https://systems.example.com/posts/zero-copy-mirror</link>
              <guid isPermaLink="false">post-101</guid>
              <pubDate>Mon, 10 Mar 2025 12:30:00 -0500</pubDate>
              <description>Duplicate by GUID should be skipped.</description>
            </item>
            <item>
              <title>Zero-Copy Parsing in Swift (Duplicate Link)</title>
              <link>https://systems.example.com/posts/zero-copy</link>
              <guid isPermaLink="false">post-101-other</guid>
              <pubDate>Mon, 10 Mar 2025 13:00:00 GMT</pubDate>
              <description>Duplicate by canonical link should be skipped.</description>
            </item>
            <item>
              <title>SQLite WAL Internals</title>
              <link>https://systems.example.com/posts/sqlite-wal</link>
              <guid>post-102</guid>
              <author>ada@example.com (Ada Lovelace)</author>
              <pubDate>Tue, 11 Mar 2025 09:00:00 +0900</pubDate>
              <description>Understanding write-ahead logging.</description>
            </item>
          </channel>
        </rss>
        """

        let feed = try FeedParser().parse(xmlString: rss, feedURL: URL(string: "https://systems.example.com/feed.xml"))
        #expect(feed.format == .rss2)
        #expect(feed.title == "Systems Craft Weekly")
        #expect(feed.siteURL?.absoluteString == "https://systems.example.com/")
        #expect(feed.entries.count == 2)

        let first = feed.entries[0]
        #expect(first.title == "Zero-Copy Parsing in Swift")
        #expect(first.guid == "post-101")
        #expect(first.author == "Marcus Lin")
        #expect(first.categories == ["swift", "performance"])
        #expect(first.contentHTML?.contains("let slice = bytes[0..<8]") == true)

        // Verify RFC 822 -0500 normalized to UTC (12:30 -0500 == 17:30 UTC)
        let cal = Calendar(identifier: .gregorian)
        let utc = TimeZone(secondsFromGMT: 0)!
        let comps = cal.dateComponents(in: utc, from: try #require(first.publishedAt))
        #expect(comps.year == 2025)
        #expect(comps.month == 3)
        #expect(comps.day == 10)
        #expect(comps.hour == 17)
        #expect(comps.minute == 30)

        let second = feed.entries[1]
        #expect(second.author == "Ada Lovelace")
        let comps2 = cal.dateComponents(in: utc, from: try #require(second.publishedAt))
        #expect(comps2.day == 11)
        #expect(comps2.hour == 0)
    }

    @Test("Parses Atom 1.0 feed with ISO 8601 dates and deduplicates by ID")
    func parsesAtom1Feed() throws {
        let atom = """
        <?xml version="1.0" encoding="utf-8"?>
        <feed xmlns="http://www.w3.org/2005/Atom">
          <title>Kernel Notes</title>
          <subtitle>Low-level engineering journal</subtitle>
          <link href="https://kernel.example.org/" rel="alternate" />
          <link href="https://kernel.example.org/atom.xml" rel="self" />
          <updated>2025-04-01T18:45:12.500Z</updated>
          <entry>
            <id>urn:uuid:entry-alpha</id>
            <title>Memory Ordering Explained</title>
            <link href="https://kernel.example.org/memory-ordering" rel="alternate" />
            <author><name>Kira Sato</name></author>
            <published>2025-03-30T08:15:00Z</published>
            <updated>2025-04-01T10:00:00.250Z</updated>
            <category term="Concurrency" />
            <category term="Rust" />
            <summary>Acquire-release semantics made simple.</summary>
            <content type="html">&lt;p&gt;Memory barriers keep caches coherent.&lt;/p&gt;</content>
          </entry>
          <entry>
            <id>urn:uuid:entry-alpha</id>
            <title>Memory Ordering Explained (Dup)</title>
            <link href="https://kernel.example.org/memory-ordering-dup" rel="alternate" />
            <updated>2025-04-01T10:00:00Z</updated>
            <summary>Duplicate entry.</summary>
          </entry>
        </feed>
        """

        let feed = try FeedParser().parse(xmlString: atom)
        #expect(feed.format == .atom1)
        #expect(feed.title == "Kernel Notes")
        #expect(feed.subtitle == "Low-level engineering journal")
        #expect(feed.siteURL?.absoluteString == "https://kernel.example.org/")
        #expect(feed.updatedAt != nil)
        #expect(feed.entries.count == 1)

        let entry = feed.entries[0]
        #expect(entry.guid == "urn:uuid:entry-alpha")
        #expect(entry.author == "Kira Sato")
        #expect(entry.link?.absoluteString == "https://kernel.example.org/memory-ordering")
        #expect(entry.categories == ["concurrency", "rust"])
        #expect(entry.publishedAt != nil)
        #expect(entry.updatedAt != nil)
        #expect(entry.contentHTML?.contains("Memory barriers") == true)
    }

    @Test("Rejects empty and malformed XML cleanly")
    func rejectsInvalidFeeds() {
        #expect(throws: FeedParserError.emptyData) {
            _ = try FeedParser().parse(data: Data())
        }
        #expect(throws: FeedParserError.unsupportedFormat) {
            _ = try FeedParser().parse(xmlString: "<html><body>Not a feed</body></html>")
        }
    }

    @Test("Blocks XXE external entity expansion and strips unsafe javascript/file links")
    func blocksXXEAndUnsafeURLSchemes() throws {
        let xxeFeed = """
        <?xml version="1.0" encoding="utf-8"?>
        <!DOCTYPE rss [
          <!ENTITY secret SYSTEM "file:///etc/passwd">
        ]>
        <rss version="2.0">
          <channel>
            <title>Security Feed</title>
            <link>javascript:alert(1)</link>
            <item>
              <guid>sec-1</guid>
              <title>Safe &amp; Sound &secret;</title>
              <link>javascript:alert(2)</link>
              <description>Body &secret;</description>
            </item>
          </channel>
        </rss>
        """

        // Parser either rejects DTD entity or leaves external entity unresolved (never leaks /etc/passwd)
        if let parsed = try? FeedParser().parse(xmlString: xxeFeed) {
            #expect(parsed.siteURL == nil)
            #expect(parsed.entries.first?.link == nil)
            #expect(parsed.entries.first?.title.contains("root:") != true)
            #expect(parsed.entries.first?.summary?.contains("root:") != true)
        }
    }
}
