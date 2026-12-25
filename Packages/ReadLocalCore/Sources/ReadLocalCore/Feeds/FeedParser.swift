import Foundation

public enum FeedParserError: Error, LocalizedError, Sendable, Equatable {
    case emptyData
    case invalidXML(String)
    case unsupportedFormat

    public var errorDescription: String? {
        switch self {
        case .emptyData:
            return "Feed data is empty."
        case .invalidXML(let detail):
            return "Invalid XML feed: \(detail)"
        case .unsupportedFormat:
            return "Unsupported feed format. Expected RSS 2.0 or Atom 1.0."
        }
    }
}

public struct FeedParser: Sendable {
    public static let defaultMaxXMLBytes = 15 * 1024 * 1024 // 15 MB

    private let maxXMLBytes: Int

    public init(maxXMLBytes: Int = FeedParser.defaultMaxXMLBytes) {
        self.maxXMLBytes = max(1024, maxXMLBytes)
    }

    public func parse(xmlString: String, feedURL: URL? = nil) throws -> ParsedFeed {
        guard let data = xmlString.data(using: .utf8), !data.isEmpty else {
            throw FeedParserError.emptyData
        }
        return try parse(data: data, feedURL: feedURL)
    }

    public func parse(data: Data, feedURL: URL? = nil) throws -> ParsedFeed {
        guard !data.isEmpty else {
            throw FeedParserError.emptyData
        }
        guard data.count <= maxXMLBytes else {
            throw FeedParserError.invalidXML("Feed XML exceeds maximum allowed size (\(maxXMLBytes) bytes).")
        }
        if XMLSecurityUtilities.containsPrologEntityDeclaration(in: data) {
            throw FeedParserError.invalidXML("XML DTD entity declarations are not permitted.")
        }

        let delegate = FeedXMLParserDelegate(feedURL: feedURL)
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = false
        parser.shouldReportNamespacePrefixes = false
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        parser.delegate = delegate

        let succeeded = parser.parse()
        if let securityError = delegate.securityRejectionReason {
            throw FeedParserError.invalidXML(securityError)
        }
        if !succeeded {
            let reason = parser.parserError?.localizedDescription ?? "Unknown XML error"
            throw FeedParserError.invalidXML(reason)
        }

        guard let feed = delegate.buildFeed() else {
            throw FeedParserError.unsupportedFormat
        }
        return feed
    }
}

private final class FeedXMLParserDelegate: NSObject, XMLParserDelegate {
    private static let maxEntries = 2_000
    private static let maxElementTextCharacters = 2 * 1024 * 1024

    private let feedURL: URL?
    private var format: FeedFormat?
    private(set) var securityRejectionReason: String?

    // Feed metadata
    private var feedTitle: String = ""
    private var feedSubtitle: String?
    private var feedSiteURL: URL?
    private var feedUpdatedAt: Date?

    // Parser stack
    private var elementPath: [String] = []
    private var currentText: String = ""

    // Current entry accumulator
    private var inEntry = false
    private var entryGUID: String?
    private var entryTitle: String = ""
    private var entryLink: URL?
    private var entryAlternateLink: URL?
    private var entryAlternateIsHTML = false
    private var entryAuthor: String?
    private var entryPublishedAt: Date?
    private var entryUpdatedAt: Date?
    private var entrySummary: String?
    private var entryContentHTML: String?
    private var entryCategories: [String] = []

    private var entries: [FeedEntry] = []

    init(feedURL: URL?) {
        self.feedURL = feedURL
    }

    // Block DTD internal/external entity declarations (prevents XXE and Billion Laughs expansion DoS)
    func parser(_ parser: XMLParser, foundInternalEntityDeclarationWithName name: String, value: String?) {
        securityRejectionReason = "XML internal entity declarations (<!ENTITY \(name)>) are not permitted."
        parser.abortParsing()
    }

    func parser(_ parser: XMLParser, foundExternalEntityDeclarationWithName name: String, publicID: String?, systemID: String?) {
        securityRejectionReason = "XML external entity declarations (<!ENTITY \(name)>) are not permitted."
        parser.abortParsing()
    }

    func parser(_ parser: XMLParser, foundUnparsedEntityDeclarationWithName name: String, publicID: String?, systemID: String?, notationName: String?) {
        securityRejectionReason = "XML unparsed entity declarations (<!ENTITY \(name)>) are not permitted."
        parser.abortParsing()
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String]
    ) {
        let lowerName = elementName.lowercased()
        let localName = Self.stripNamespacePrefix(lowerName)
        elementPath.append(lowerName)
        currentText = ""

        if format == nil {
            if localName == "rss" || localName == "rdf" {
                format = .rss2
            } else if localName == "feed" {
                format = .atom1
            }
        }

        if format == .rss2 && localName == "item" {
            beginEntry()
        } else if format == .atom1 && localName == "entry" {
            beginEntry()
        } else if format == .atom1 && localName == "link" {
            handleAtomLink(attributes: attributeDict)
        } else if format == .atom1 && inEntry && localName == "category" {
            if let term = attributeDict["term"] ?? attributeDict["label"],
               !term.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                entryCategories.append(term)
            }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if currentText.count + string.count <= Self.maxElementTextCharacters {
            currentText.append(string)
        }
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if let str = String(data: CDATABlock, encoding: .utf8) ?? String(data: CDATABlock, encoding: .isoLatin1),
           currentText.count + str.count <= Self.maxElementTextCharacters {
            currentText.append(str)
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let lowerName = elementName.lowercased()
        let localName = Self.stripNamespacePrefix(lowerName)
        let text = currentText.trimmingCharacters(in: .whitespacesAndNewlines)

        defer {
            if !elementPath.isEmpty {
                elementPath.removeLast()
            }
            currentText = ""
        }

        guard let format else { return }

        switch format {
        case .rss2:
            handleRSSEndElement(lowerName: lowerName, localName: localName, text: text)
        case .atom1:
            handleAtomEndElement(lowerName: lowerName, localName: localName, text: text)
        }
    }

    func buildFeed() -> ParsedFeed? {
        guard let format else { return nil }
        let deduped = Self.deduplicate(entries)
        let resolvedTitle = feedTitle.isEmpty ? (feedURL?.host() ?? "Untitled Feed") : feedTitle
        return ParsedFeed(
            format: format,
            title: resolvedTitle,
            subtitle: feedSubtitle,
            siteURL: feedSiteURL,
            feedURL: feedURL,
            updatedAt: feedUpdatedAt,
            entries: deduped
        )
    }

    // MARK: - RSS 2.0

    private func handleRSSEndElement(lowerName: String, localName: String, text: String) {
        if inEntry {
            switch lowerName {
            case "item":
                finishEntry()
            case "title":
                if !text.isEmpty { entryTitle = HTMLEntityDecoder.decode(text) }
            case "link":
                if !text.isEmpty, let url = resolveURL(text) { entryLink = url }
            case "guid":
                if !text.isEmpty { entryGUID = text }
            case "author", "dc:creator", "creator":
                if !text.isEmpty && entryAuthor == nil {
                    entryAuthor = cleanRSSAuthor(text)
                }
            case "pubdate", "dc:date":
                if let date = FeedDateParser.parse(text) {
                    entryPublishedAt = date
                }
            case "description":
                if !text.isEmpty {
                    entrySummary = text
                }
            case "content:encoded", "encoded":
                if !text.isEmpty {
                    entryContentHTML = text
                }
            case "category":
                if !text.isEmpty {
                    entryCategories.append(text)
                }
            default:
                if localName == "encoded" && !text.isEmpty {
                    entryContentHTML = text
                }
            }
        } else {
            // Channel-level metadata (depth <= 3: rss > channel > tag)
            let insideImage = elementPath.contains("image")
            guard !insideImage else { return }

            switch lowerName {
            case "title":
                if feedTitle.isEmpty && !text.isEmpty {
                    feedTitle = HTMLEntityDecoder.decode(text)
                }
            case "description":
                if feedSubtitle == nil && !text.isEmpty {
                    feedSubtitle = HTMLEntityDecoder.decode(text)
                }
            case "link":
                if feedSiteURL == nil && !text.isEmpty {
                    feedSiteURL = resolveURL(text)
                }
            case "lastbuilddate", "pubdate":
                if feedUpdatedAt == nil {
                    feedUpdatedAt = FeedDateParser.parse(text)
                }
            default:
                break
            }
        }
    }

    // MARK: - Atom 1.0

    private func handleAtomLink(attributes: [String: String]) {
        guard !elementPath.dropLast().contains(where: { Self.stripNamespacePrefix($0) == "source" }) else {
            return
        }
        guard let href = attributes["href"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !href.isEmpty,
              let url = resolveURL(href) else {
            return
        }
        let rel = attributes["rel"]?.lowercased() ?? "alternate"
        let mediaType = attributes["type"]?.lowercased()

        if inEntry {
            if rel == "alternate" {
                let isHTML = mediaType == nil || mediaType == "text/html" || mediaType == "application/xhtml+xml"
                if entryAlternateLink == nil || (!entryAlternateIsHTML && isHTML) {
                    entryAlternateLink = url
                    entryAlternateIsHTML = isHTML
                }
            } else if entryLink == nil && rel != "self" && rel != "enclosure" {
                entryLink = url
            }
        } else {
            if rel == "alternate" && feedSiteURL == nil {
                feedSiteURL = url
            }
        }
    }

    private func handleAtomEndElement(lowerName: String, localName: String, text: String) {
        if inEntry {
            if localName == "entry" {
                finishEntry()
                return
            }
            // RFC 4287 §4.2.11: ignore metadata inside nested <source> element
            let insideSource = elementPath.dropLast().contains { Self.stripNamespacePrefix($0) == "source" }
            guard !insideSource else { return }

            let insideAuthor = elementPath.contains { Self.stripNamespacePrefix($0) == "author" }
            switch localName {
            case "id":
                if !text.isEmpty { entryGUID = text }
            case "title":
                if !text.isEmpty { entryTitle = HTMLEntityDecoder.decode(text) }
            case "name":
                if insideAuthor && !text.isEmpty { entryAuthor = text }
            case "published":
                if let date = FeedDateParser.parse(text) { entryPublishedAt = date }
            case "updated":
                if let date = FeedDateParser.parse(text) { entryUpdatedAt = date }
            case "summary":
                if !text.isEmpty { entrySummary = text }
            case "content":
                if !text.isEmpty { entryContentHTML = text }
            default:
                break
            }
        } else {
            let insideAuthor = elementPath.contains { Self.stripNamespacePrefix($0) == "author" }
            guard !insideAuthor else { return }

            switch localName {
            case "title":
                if feedTitle.isEmpty && !text.isEmpty {
                    feedTitle = HTMLEntityDecoder.decode(text)
                }
            case "subtitle":
                if feedSubtitle == nil && !text.isEmpty {
                    feedSubtitle = HTMLEntityDecoder.decode(text)
                }
            case "updated":
                if feedUpdatedAt == nil {
                    feedUpdatedAt = FeedDateParser.parse(text)
                }
            default:
                break
            }
        }
    }

    // MARK: - Entry Lifecycle & Deduplication

    private func beginEntry() {
        inEntry = true
        entryGUID = nil
        entryTitle = ""
        entryLink = nil
        entryAlternateLink = nil
        entryAlternateIsHTML = false
        entryAuthor = nil
        entryPublishedAt = nil
        entryUpdatedAt = nil
        entrySummary = nil
        entryContentHTML = nil
        entryCategories = []
    }

    private func finishEntry() {
        inEntry = false
        guard entries.count < Self.maxEntries else { return }
        let resolvedLink = entryAlternateLink ?? entryLink
        let resolvedTitle = entryTitle.isEmpty ? (resolvedLink?.lastPathComponent ?? "Untitled Entry") : entryTitle
        let entry = FeedEntry(
            guid: entryGUID,
            title: resolvedTitle,
            link: resolvedLink,
            author: entryAuthor,
            publishedAt: entryPublishedAt,
            updatedAt: entryUpdatedAt,
            summary: entrySummary,
            contentHTML: entryContentHTML ?? entrySummary,
            categories: entryCategories
        )
        entries.append(entry)
    }

    private static func deduplicate(_ rawEntries: [FeedEntry]) -> [FeedEntry] {
        var seenGUIDs = Set<String>()
        var seenLinks = Set<String>()
        var result: [FeedEntry] = []

        for entry in rawEntries {
            let guidKey = entry.guid?.lowercased()
            let linkKey = entry.link.map { FeedEntry.canonicalURLKey($0) }

            if let guidKey, seenGUIDs.contains(guidKey) {
                continue
            }
            if let linkKey, seenLinks.contains(linkKey) {
                continue
            }

            if let guidKey { seenGUIDs.insert(guidKey) }
            if let linkKey { seenLinks.insert(linkKey) }
            result.append(entry)
        }
        return result
    }

    private func resolveURL(_ raw: String) -> URL? {
        guard let url = URL(string: raw, relativeTo: feedSiteURL ?? feedURL)?.absoluteURL ?? URL(string: raw),
              URLSecurityValidator.isSafeHTTPURL(url) else {
            return nil
        }
        return url
    }

    private func cleanRSSAuthor(_ raw: String) -> String {
        // Handle "email@example.com (Jane Doe)" format
        if let openParen = raw.firstIndex(of: "("),
           let closeParen = raw.lastIndex(of: ")"),
           openParen < closeParen {
            let inside = raw[raw.index(after: openParen)..<closeParen].trimmingCharacters(in: .whitespacesAndNewlines)
            if !inside.isEmpty {
                return inside
            }
        }
        return raw
    }

    private static func stripNamespacePrefix(_ name: String) -> String {
        if let colon = name.firstIndex(of: ":") {
            return String(name[name.index(after: colon)...])
        }
        return name
    }
}
