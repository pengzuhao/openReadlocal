import Foundation
import Testing
@testable import ReadLocalCore

@Suite("OPMLCodec Tests")
struct OPMLCodecTests {

    @Test("Round-trips subscriptions through OPML 2.0 export and import with XML entity escaping")
    func roundTripExportAndImport() throws {
        let subscriptions = [
            FeedSubscription(
                title: "Swift & Concurrency <Weekly>",
                feedURL: URL(string: "https://swift.example.com/atom.xml?format=full&v=2")!,
                siteURL: URL(string: "https://swift.example.com/")!
            ),
            FeedSubscription(
                title: "Systems \"Craft\" 'Journal'",
                feedURL: URL(string: "https://systems.example.org/rss.xml")!,
                siteURL: nil
            )
        ]

        let codec = OPMLCodec()
        let xml = codec.export(subscriptions: subscriptions, title: "My Feeds & Blogs")

        #expect(xml.contains(#"<opml version="2.0">"#))
        #expect(xml.contains("<title>My Feeds &amp; Blogs</title>"))
        #expect(xml.contains("Swift &amp; Concurrency &lt;Weekly&gt;"))
        #expect(xml.contains("Systems &quot;Craft&quot; &apos;Journal&apos;"))
        #expect(xml.contains(#"xmlUrl="https://swift.example.com/atom.xml?format=full&amp;v=2""#))
        #expect(xml.contains(#"htmlUrl="https://swift.example.com/""#))

        let parsed = try codec.parse(xmlString: xml)
        #expect(parsed.title == "My Feeds & Blogs")
        #expect(parsed.dateCreated != nil)
        #expect(parsed.outlines.count == 2)

        let swiftOutline = try #require(parsed.outlines.first { $0.xmlURL.host() == "swift.example.com" })
        #expect(swiftOutline.title == "Swift & Concurrency <Weekly>")
        #expect(swiftOutline.xmlURL.absoluteString == "https://swift.example.com/atom.xml?format=full&v=2")
        #expect(swiftOutline.htmlURL?.absoluteString == "https://swift.example.com/")

        let systemsOutline = try #require(parsed.outlines.first { $0.xmlURL.host() == "systems.example.org" })
        #expect(systemsOutline.title == "Systems \"Craft\" 'Journal'")
        #expect(systemsOutline.htmlURL == nil)
    }

    @Test("Parses nested folder outlines, skips malformed/missing xmlUrl, and deduplicates by canonical URL")
    func parsesNestedOutlinesSkipsMalformedAndDeduplicates() throws {
        let opml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <opml version="2.0">
          <head>
            <title>Engineering Reader</title>
          </head>
          <body>
            <outline text="Programming" title="Programming">
              <outline text="Swift" title="Swift">
                <outline type="rss" text="Swift Blog" title="Official Swift Blog" xmlUrl="https://swift.org/atom.xml/" htmlUrl="https://swift.org/"/>
                <outline type="rss" text="Swift Blog Duplicate" xmlUrl="https://SWIFT.ORG/atom.xml"/>
              </outline>
              <outline type="rss" text="Broken Relative" xmlUrl="/relative/feed.xml"/>
              <outline type="rss" text="Unsafe Scheme" xmlUrl="javascript:alert(1)"/>
              <outline type="rss" text="Missing URL"/>
            </outline>
            <outline type="rss" text="Top Level Feed" xmlUrl="https://blog.example.com/rss.xml" htmlUrl="https://blog.example.com"/>
          </body>
        </opml>
        """

        let doc = try OPMLCodec().parse(xmlString: opml)
        #expect(doc.title == "Engineering Reader")
        #expect(doc.outlines.count == 2)

        #expect(doc.outlines[0].title == "Official Swift Blog")
        #expect(doc.outlines[0].xmlURL.absoluteString == "https://swift.org/atom.xml/")
        #expect(doc.outlines[0].htmlURL?.absoluteString == "https://swift.org/")
        #expect(doc.outlines[0].category == "Swift")

        #expect(doc.outlines[1].title == "Top Level Feed")
        #expect(doc.outlines[1].xmlURL.absoluteString == "https://blog.example.com/rss.xml")
        #expect(doc.outlines[1].category == nil)
    }

    @Test("Rejects empty data and non-OPML XML documents")
    func rejectsInvalidDocuments() {
        let codec = OPMLCodec()
        #expect(throws: OPMLCodecError.emptyData) {
            _ = try codec.parse(data: Data())
        }
        #expect(throws: OPMLCodecError.notOPML) {
            _ = try codec.parse(xmlString: "<?xml version=\"1.0\"?><rss version=\"2.0\"><channel/></rss>")
        }
    }
}
