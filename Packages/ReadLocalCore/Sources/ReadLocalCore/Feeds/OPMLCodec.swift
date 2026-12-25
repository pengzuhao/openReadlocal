import Foundation

public struct OPMLOutline: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String { FeedEntry.canonicalURLKey(xmlURL) }
    public let title: String
    public let xmlURL: URL
    public let htmlURL: URL?
    public let category: String?

    public init(
        title: String,
        xmlURL: URL,
        htmlURL: URL? = nil,
        category: String? = nil
    ) {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.title = trimmedTitle.isEmpty ? (xmlURL.host() ?? xmlURL.absoluteString) : trimmedTitle
        self.xmlURL = xmlURL
        self.htmlURL = htmlURL
        let trimmedCategory = category?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.category = (trimmedCategory?.isEmpty == false) ? trimmedCategory : nil
    }
}

public struct OPMLDocument: Sendable, Equatable {
    public let title: String
    public let dateCreated: Date?
    public let outlines: [OPMLOutline]

    public init(
        title: String,
        dateCreated: Date? = nil,
        outlines: [OPMLOutline]
    ) {
        self.title = title
        self.dateCreated = dateCreated
        self.outlines = outlines
    }
}

public enum OPMLCodecError: Error, LocalizedError, Sendable, Equatable {
    case emptyData
    case invalidXML(String)
    case notOPML

    public var errorDescription: String? {
        switch self {
        case .emptyData:
            return "OPML data is empty."
        case .invalidXML(let detail):
            return "Invalid OPML XML: \(detail)"
        case .notOPML:
            return "Document is not a valid OPML 2.0 file."
        }
    }
}

public struct OPMLCodec: Sendable {
    public static let defaultMaxXMLBytes = 10 * 1024 * 1024 // 10 MB

    private let maxXMLBytes: Int

    public init(maxXMLBytes: Int = OPMLCodec.defaultMaxXMLBytes) {
        self.maxXMLBytes = max(1024, maxXMLBytes)
    }

    // MARK: - Export (OPML 2.0)

    public func export(
        subscriptions: [FeedSubscription],
        title: String = "ReadLocal Subscriptions",
        dateCreated: Date = Date()
    ) -> String {
        let sorted = subscriptions.sorted {
            $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
        }

        let dateString = Self.rfc822DateString(from: dateCreated)

        var lines: [String] = []
        lines.append(#"<?xml version="1.0" encoding="UTF-8"?>"#)
        lines.append(#"<opml version="2.0">"#)
        lines.append("  <head>")
        lines.append("    <title>\(Self.escapeXML(title))</title>")
        lines.append("    <dateCreated>\(Self.escapeXML(dateString))</dateCreated>")
        lines.append("  </head>")
        lines.append("  <body>")

        for sub in sorted {
            let escapedTitle = Self.escapeXML(sub.title)
            let escapedXMLURL = Self.escapeXML(sub.feedURL.absoluteString)
            var attributes = [
                #"type="rss""#,
                #"text="\#(escapedTitle)""#,
                #"title="\#(escapedTitle)""#,
                #"xmlUrl="\#(escapedXMLURL)""#
            ]
            if let siteURL = sub.siteURL {
                attributes.append(#"htmlUrl="\#(Self.escapeXML(siteURL.absoluteString))""#)
            }
            lines.append("    <outline \(attributes.joined(separator: " "))/>")
        }

        lines.append("  </body>")
        lines.append("</opml>")
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: - Import (OPML 2.0)

    public func parse(xmlString: String) throws -> OPMLDocument {
        guard let data = xmlString.data(using: .utf8), !data.isEmpty else {
            throw OPMLCodecError.emptyData
        }
        return try parse(data: data)
    }

    public func parse(data: Data) throws -> OPMLDocument {
        guard !data.isEmpty else {
            throw OPMLCodecError.emptyData
        }
        guard data.count <= maxXMLBytes else {
            throw OPMLCodecError.invalidXML("OPML XML exceeds maximum allowed size (\(maxXMLBytes) bytes).")
        }
        if XMLSecurityUtilities.containsPrologEntityDeclaration(in: data) {
            throw OPMLCodecError.invalidXML("XML DTD entity declarations are not permitted.")
        }

        let delegate = OPMLXMLParserDelegate()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = false
        parser.shouldReportNamespacePrefixes = false
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        parser.delegate = delegate

        let ok = parser.parse()
        if let securityError = delegate.securityRejectionReason {
            throw OPMLCodecError.invalidXML(securityError)
        }
        if !ok {
            let reason = parser.parserError?.localizedDescription ?? "Unknown XML parse error"
            throw OPMLCodecError.invalidXML(reason)
        }

        guard let document = delegate.buildDocument() else {
            throw OPMLCodecError.notOPML
        }
        return document
    }

    // MARK: - XML Utilities

    public static func escapeXML(_ raw: String) -> String {
        var escaped = ""
        escaped.reserveCapacity(raw.count)
        for scalar in raw.unicodeScalars {
            // Strip illegal XML 1.0 C0 control characters (only TAB, LF, CR are valid < 0x20)
            if scalar.value < 0x20 && scalar.value != 0x09 && scalar.value != 0x0A && scalar.value != 0x0D {
                continue
            }
            switch scalar.value {
            case 0x26: escaped.append("&amp;")
            case 0x3C: escaped.append("&lt;")
            case 0x3E: escaped.append("&gt;")
            case 0x22: escaped.append("&quot;")
            case 0x27: escaped.append("&apos;")
            default: escaped.unicodeScalars.append(scalar)
            }
        }
        return escaped
    }

    private static func rfc822DateString(from date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        return formatter.string(from: date)
    }
}

private final class OPMLXMLParserDelegate: NSObject, XMLParserDelegate {
    private static let maxOutlines = 10_000
    private static let maxTextLength = 64 * 1024

    private var sawOPMLRoot = false
    private var inHead = false
    private var currentElement = ""
    private var currentText = ""
    private(set) var securityRejectionReason: String?

    private var documentTitle = "Imported Subscriptions"
    private var documentDateCreated: Date?

    // Tracks nested folder names for <outline> groups without xmlUrl
    private var outlineStack: [String?] = []
    private var outlines: [OPMLOutline] = []
    private var seenFeedKeys = Set<String>()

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
        let lower = elementName.lowercased()
        currentElement = lower
        currentText = ""

        if lower == "opml" {
            sawOPMLRoot = true
            return
        }

        if lower == "head" {
            inHead = true
            return
        }

        if lower == "outline" {
            let attrs = Dictionary(uniqueKeysWithValues: attributeDict.map { ($0.key.lowercased(), $0.value) })
            let rawXMLURL = attrs["xmlurl"]?.trimmingCharacters(in: .whitespacesAndNewlines)
            let rawTitle = (attrs["title"] ?? attrs["text"])?.trimmingCharacters(in: .whitespacesAndNewlines)
            let rawHTMLURL = attrs["htmlurl"]?.trimmingCharacters(in: .whitespacesAndNewlines)

            if let rawXMLURL, !rawXMLURL.isEmpty {
                // Feed outline leaf
                if outlines.count < Self.maxOutlines, let xmlURL = Self.parseHTTPURL(rawXMLURL) {
                    let key = FeedEntry.canonicalURLKey(xmlURL)
                    if !seenFeedKeys.contains(key) {
                        seenFeedKeys.insert(key)
                        let htmlURL = rawHTMLURL.flatMap(Self.parseHTTPURL)
                        let folderCategory = outlineStack.compactMap { $0 }.last
                        let resolvedTitle = (rawTitle?.isEmpty == false)
                            ? rawTitle!
                            : (xmlURL.host() ?? xmlURL.absoluteString)
                        outlines.append(OPMLOutline(
                            title: resolvedTitle,
                            xmlURL: xmlURL,
                            htmlURL: htmlURL,
                            category: folderCategory
                        ))
                    }
                }
                outlineStack.append(nil)
            } else {
                // Folder / group outline
                let folderName = (rawTitle?.isEmpty == false) ? rawTitle : nil
                outlineStack.append(folderName)
            }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if currentText.count + string.count <= Self.maxTextLength {
            currentText.append(string)
        }
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if let str = String(data: CDATABlock, encoding: .utf8) ?? String(data: CDATABlock, encoding: .isoLatin1),
           currentText.count + str.count <= Self.maxTextLength {
            currentText.append(str)
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let lower = elementName.lowercased()
        let trimmed = currentText.trimmingCharacters(in: .whitespacesAndNewlines)

        if inHead {
            if lower == "title", !trimmed.isEmpty {
                documentTitle = trimmed
            } else if lower == "datecreated", !trimmed.isEmpty {
                documentDateCreated = FeedDateParser.parse(trimmed)
            } else if lower == "head" {
                inHead = false
            }
        } else if lower == "outline" {
            if !outlineStack.isEmpty {
                outlineStack.removeLast()
            }
        }

        currentElement = ""
        currentText = ""
    }

    func buildDocument() -> OPMLDocument? {
        guard sawOPMLRoot else { return nil }
        return OPMLDocument(
            title: documentTitle,
            dateCreated: documentDateCreated,
            outlines: outlines
        )
    }

    private static func parseHTTPURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              URLSecurityValidator.isSafeHTTPURL(url) else {
            return nil
        }
        return url
    }
}
