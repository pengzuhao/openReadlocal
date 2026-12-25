import Foundation

public struct ExtractedArticle: Sendable, Equatable {
    public let title: String
    public let author: String?
    public let publishedAt: Date?
    public let canonicalURL: URL?
    public let excerpt: String
    public let markdown: String
    public let codeBlocks: [ExtractedCodeBlock]
    public let wordCount: Int
    public let readingTimeMinutes: Int

    public init(
        title: String,
        author: String?,
        publishedAt: Date?,
        canonicalURL: URL?,
        excerpt: String,
        markdown: String,
        codeBlocks: [ExtractedCodeBlock],
        wordCount: Int,
        readingTimeMinutes: Int
    ) {
        self.title = title
        self.author = author
        self.publishedAt = publishedAt
        self.canonicalURL = canonicalURL
        self.excerpt = excerpt
        self.markdown = markdown
        self.codeBlocks = codeBlocks
        self.wordCount = wordCount
        self.readingTimeMinutes = readingTimeMinutes
    }

    public func toArticle(
        sourceURL: URL? = nil,
        feedID: UUID? = nil,
        externalGUID: String? = nil,
        tags: [String] = []
    ) -> Article {
        Article(
            title: title,
            author: author,
            sourceURL: sourceURL ?? canonicalURL,
            canonicalURL: canonicalURL ?? sourceURL,
            feedID: feedID,
            externalGUID: externalGUID,
            excerpt: excerpt,
            markdownBody: markdown,
            codeBlocks: codeBlocks,
            wordCount: wordCount,
            readingTimeMinutes: readingTimeMinutes,
            publishedAt: publishedAt,
            tags: tags
        )
    }
}

public struct ArticleExtractor: Sendable {
    public init() {}

    public func extract(html: String, baseURL: URL? = nil) -> ExtractedArticle {
        let document = HTMLMiniParser.parse(html)

        let canonicalURL = extractCanonicalURL(from: document, baseURL: baseURL) ?? baseURL
        let author = extractAuthor(from: document)
        let publishedAt = extractPublishedDate(from: document)
        let metaDescription = extractMetaContent(from: document, names: ["description", "og:description", "twitter:description"])
        let rawTitle = extractTitle(from: document)

        // Clone-and-prune noise from body/document
        let bodyNode = findFirst(in: document, tag: "body") ?? document
        let prunedBody = pruneNoise(from: bodyNode)

        // Pick best main content container
        let contentRoot = selectMainContainer(in: prunedBody) ?? prunedBody

        // Render Markdown + collect code blocks
        var renderer = HTMLToMarkdownRenderer(baseURL: canonicalURL ?? baseURL)
        let markdown = renderer.render(root: contentRoot)

        let finalTitle: String
        if let rawTitle, !rawTitle.isEmpty {
            finalTitle = rawTitle
        } else if let firstHeading = extractFirstHeading(in: contentRoot) {
            finalTitle = firstHeading
        } else {
            finalTitle = canonicalURL?.host() ?? "Untitled Article"
        }

        let excerpt = buildExcerpt(metaDescription: metaDescription, markdown: markdown)
        let (wordCount, readingTime) = Self.estimateReadingMetrics(from: markdown)

        return ExtractedArticle(
            title: finalTitle,
            author: author,
            publishedAt: publishedAt,
            canonicalURL: canonicalURL,
            excerpt: excerpt,
            markdown: markdown,
            codeBlocks: renderer.codeBlocks,
            wordCount: wordCount,
            readingTimeMinutes: readingTime
        )
    }

    public static func estimateReadingMetrics(from text: String) -> (wordCount: Int, readingTimeMinutes: Int) {
        var latinWords = 0
        var cjkCount = 0
        var inWord = false

        for scalar in text.unicodeScalars {
            if isCJKScalar(scalar) {
                if inWord {
                    latinWords += 1
                    inWord = false
                }
                cjkCount += 1
            } else if CharacterSet.alphanumerics.contains(scalar) {
                inWord = true
            } else {
                if inWord {
                    latinWords += 1
                    inWord = false
                }
            }
        }
        if inWord {
            latinWords += 1
        }

        let totalWords = latinWords + cjkCount
        let minutes = Double(latinWords) / 220.0 + Double(cjkCount) / 450.0
        let readingTime = max(1, Int(ceil(minutes)))
        return (totalWords, readingTime)
    }

    private static func isCJKScalar(_ scalar: UnicodeScalar) -> Bool {
        switch scalar.value {
        case 0x4E00...0x9FFF, 0x3400...0x4DBF, 0x3040...0x30FF, 0xAC00...0xD7AF:
            return true
        default:
            return false
        }
    }

    // MARK: - Metadata Extraction

    private func extractTitle(from doc: HTMLNode) -> String? {
        if let ogTitle = extractMetaContent(from: doc, names: ["og:title", "twitter:title"]),
           !ogTitle.isEmpty {
            return cleanTitle(ogTitle)
        }
        if let article = findFirst(in: doc, tag: "article") ?? findFirst(in: doc, tag: "main"),
           let h1 = findFirst(in: article, tag: "h1") {
            let text = collapseWhitespace(h1.innerText)
            if !text.isEmpty {
                return text
            }
        }
        if let titleNode = findFirst(in: doc, tag: "title") {
            let text = collapseWhitespace(titleNode.innerText)
            if !text.isEmpty {
                return cleanTitle(text)
            }
        }
        if let h1 = findFirst(in: doc, tag: "h1") {
            let text = collapseWhitespace(h1.innerText)
            if !text.isEmpty {
                return text
            }
        }
        return nil
    }

    private func cleanTitle(_ raw: String) -> String {
        let trimmed = collapseWhitespace(raw)
        let separators = [" | ", " — ", " – ", " :: ", " · "]
        for sep in separators {
            if let range = trimmed.range(of: sep, options: .backwards) {
                let candidate = String(trimmed[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                if candidate.count >= 8 {
                    return candidate
                }
            }
        }
        return trimmed
    }

    private func extractAuthor(from doc: HTMLNode) -> String? {
        if let meta = extractMetaContent(from: doc, names: ["author", "article:author", "twitter:creator", "dc.creator"]) {
            let cleaned = meta.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty, !cleaned.hasPrefix("http://"), !cleaned.hasPrefix("https://") {
                return cleaned
            }
        }

        if let relAuthor = findFirst(in: doc, where: { node in
            node.attr("rel")?.lowercased().split(separator: " ").contains("author") == true
        }) {
            let text = collapseWhitespace(relAuthor.innerText)
            if !text.isEmpty && text.count <= 80 {
                return stripByPrefix(text)
            }
        }

        if let itemPropAuthor = findFirst(in: doc, where: { node in
            node.attr("itemprop")?.lowercased() == "author"
        }) {
            let text = collapseWhitespace(itemPropAuthor.innerText)
            if !text.isEmpty && text.count <= 80 {
                return stripByPrefix(text)
            }
        }

        if let classAuthor = findFirst(in: doc, where: { node in
            guard let cls = node.attr("class")?.lowercased() else { return false }
            let tokens = cls.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "-" && $0 != "_" }).map(String.init)
            return tokens.contains("author") || tokens.contains("byline") || tokens.contains("author-name") || tokens.contains("post-author")
        }) {
            let text = collapseWhitespace(classAuthor.innerText)
            if !text.isEmpty && text.count <= 80 {
                return stripByPrefix(text)
            }
        }

        return nil
    }

    private func stripByPrefix(_ text: String) -> String {
        if text.lowercased().hasPrefix("by ") {
            return String(text.dropFirst(3)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return text
    }

    private func extractPublishedDate(from doc: HTMLNode) -> Date? {
        let metaKeys = [
            "article:published_time",
            "og:article:published_time",
            "pubdate",
            "publishdate",
            "date",
            "dc.date",
            "dc.date.issued",
            "parsely-pub-date"
        ]
        if let raw = extractMetaContent(from: doc, names: metaKeys),
           let date = FeedDateParser.parse(raw) {
            return date
        }

        if let timeNode = findFirst(in: doc, where: { $0.tag == "time" && $0.attr("datetime") != nil }),
           let date = FeedDateParser.parse(timeNode.attr("datetime")) {
            return date
        }

        return nil
    }

    private func extractCanonicalURL(from doc: HTMLNode, baseURL: URL?) -> URL? {
        if let linkNode = findFirst(in: doc, where: { node in
            node.tag == "link" && (node.attr("rel")?.lowercased().split(separator: " ").contains("canonical") == true)
        }), let href = linkNode.attr("href")?.trimmingCharacters(in: .whitespacesAndNewlines), !href.isEmpty,
           let resolved = URL(string: href, relativeTo: baseURL)?.absoluteURL,
           URLSecurityValidator.isSafeHTTPURL(resolved) {
            return resolved
        }

        if let ogURL = extractMetaContent(from: doc, names: ["og:url"]), !ogURL.isEmpty,
           let resolved = URL(string: ogURL, relativeTo: baseURL)?.absoluteURL,
           URLSecurityValidator.isSafeHTTPURL(resolved) {
            return resolved
        }

        return nil
    }

    private func extractMetaContent(from doc: HTMLNode, names: [String]) -> String? {
        let targetSet = Set(names.map { $0.lowercased() })
        var matches: [String: String] = [:]
        walk(doc) { node in
            guard node.tag == "meta" else { return }
            let key = (node.attr("property") ?? node.attr("name") ?? node.attr("itemprop"))?.lowercased()
            if let key, targetSet.contains(key), let content = node.attr("content")?.trimmingCharacters(in: .whitespacesAndNewlines), !content.isEmpty {
                if matches[key] == nil {
                    matches[key] = content
                }
            }
        }
        for name in names {
            if let found = matches[name.lowercased()] {
                return found
            }
        }
        return nil
    }

    private func extractFirstHeading(in node: HTMLNode) -> String? {
        for tag in ["h1", "h2"] {
            if let h = findFirst(in: node, tag: tag) {
                let text = collapseWhitespace(h.innerText)
                if !text.isEmpty {
                    return text
                }
            }
        }
        return nil
    }

    private func buildExcerpt(metaDescription: String?, markdown: String) -> String {
        if let metaDescription, !metaDescription.isEmpty {
            return String(collapseWhitespace(metaDescription).prefix(260))
        }
        let lines = markdown.components(separatedBy: .newlines)
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty,
                  !trimmed.hasPrefix("#"),
                  !trimmed.hasPrefix("```"),
                  !trimmed.hasPrefix("|"),
                  !trimmed.hasPrefix("---") else { continue }
            let clean = trimmed
                .replacingOccurrences(of: "**", with: "")
                .replacingOccurrences(of: "*", with: "")
                .replacingOccurrences(of: "`", with: "")
            if clean.count >= 20 {
                return String(clean.prefix(260))
            }
        }
        return String(collapseWhitespace(markdown).prefix(260))
    }

    // MARK: - Boilerplate Pruning & Content Scoring

    private static let alwaysStripTags: Set<String> = [
        "script", "style", "noscript", "template", "iframe", "svg", "canvas",
        "nav", "footer", "aside", "form", "button", "input", "select", "textarea",
        "dialog", "object", "embed", "audio", "video"
    ]

    private static let noiseTokens: [String] = [
        "ad", "ads", "ad-slot", "ad-banner", "ad-box", "ad-container", "ad-wrapper",
        "advert", "advertisement", "sponsored", "sponsor", "promo", "promotion",
        "newsletter", "subscribe", "signup", "sign-up", "cookie", "consent", "gdpr",
        "sidebar", "side-bar", "widget", "social", "share", "sharing",
        "related", "related-posts", "recommended", "comments", "comment-section",
        "breadcrumb", "breadcrumbs", "pagination", "pager", "popup", "modal",
        "banner", "navbar", "nav-bar", "site-nav", "site-header", "site-footer",
        "toolbar", "toc-sidebar", "footer", "menu", "paywall", "cta"
    ]

    private static let contentProtectTokens: [String] = [
        "article", "post-content", "entry-content", "markdown-body", "prose",
        "article-body", "story-body", "main-content", "blog-post", "post-body"
    ]

    private func pruneNoise(from node: HTMLNode, insideArticle: Bool = false) -> HTMLNode {
        if case .text = node.kind {
            return node
        }

        let isArticleNow = insideArticle || node.tag == "article" || node.tag == "main"
        var keptChildren: [HTMLNode] = []
        keptChildren.reserveCapacity(node.children.count)

        for child in node.children {
            if shouldStrip(child, insideArticle: isArticleNow) {
                continue
            }
            keptChildren.append(pruneNoise(from: child, insideArticle: isArticleNow))
        }

        return HTMLNode(kind: node.kind, children: keptChildren)
    }

    private func shouldStrip(_ node: HTMLNode, insideArticle: Bool) -> Bool {
        guard case .element(let tag, let attrs) = node.kind else {
            return false
        }

        if Self.alwaysStripTags.contains(tag) {
            return true
        }

        if attrs["hidden"] != nil || attrs["aria-hidden"]?.lowercased() == "true" {
            return true
        }

        if let style = attrs["style"]?.lowercased().replacingOccurrences(of: " ", with: ""),
           style.contains("display:none") || style.contains("visibility:hidden") {
            return true
        }

        if let role = attrs["role"]?.lowercased(),
           ["navigation", "banner", "contentinfo", "complementary", "search", "dialog"].contains(role) {
            return true
        }

        // Strip <header> outside <article>/<main> if it does not itself contain <article>/<main>
        if tag == "header" && !insideArticle {
            if !node.containsPrimaryContainer {
                return true
            }
        }

        // Don't strip root structural tags or core content tags
        if ["html", "body", "article", "main", "pre", "code", "table", "thead", "tbody", "tr", "th", "td"].contains(tag) {
            return false
        }

        let identifier = "\(attrs["class"] ?? "") \(attrs["id"] ?? "")".lowercased()
        if !identifier.trimmingCharacters(in: .whitespaces).isEmpty {
            let tokens = tokenizeIdentifier(identifier)
            let isProtected = Self.contentProtectTokens.contains { protect in
                identifier.contains(protect)
            }

            if !isProtected {
                for noise in Self.noiseTokens {
                    if tokens.contains(noise) || hasPrefixedNoiseToken(tokens, noise: noise) {
                        // Safety check: don't accidentally drop a huge wrapper containing <article> or <main>
                        if !node.containsPrimaryContainer {
                            return true
                        }
                    }
                }
            }
        }

        return false
    }

    private func tokenizeIdentifier(_ raw: String) -> Set<String> {
        var result = Set<String>()
        for piece in raw.split(whereSeparator: { $0.isWhitespace }) {
            let token = String(piece)
            result.insert(token)
            for sub in token.split(whereSeparator: { $0 == "-" || $0 == "_" }) {
                if sub.count >= 2 {
                    result.insert(String(sub))
                }
            }
        }
        return result
    }

    private func hasPrefixedNoiseToken(_ tokens: Set<String>, noise: String) -> Bool {
        guard noise.count >= 4 else { return false }
        return tokens.contains { $0.hasPrefix(noise) || $0.hasSuffix(noise) }
    }

    private struct ContentMetrics {
        var paragraphCount = 0
        var codeBlockCount = 0
        var headingCount = 0
        var tableCount = 0
        var totalTextLength = 0
        var linkTextLength = 0

        mutating func add(_ other: ContentMetrics) {
            paragraphCount += other.paragraphCount
            codeBlockCount += other.codeBlockCount
            headingCount += other.headingCount
            tableCount += other.tableCount
            totalTextLength += other.totalTextLength
            linkTextLength += other.linkTextLength
        }

        var score: Double {
            let linkDensity = totalTextLength > 0 ? Double(linkTextLength) / Double(totalTextLength) : 0
            let rawScore = Double(totalTextLength)
                + Double(paragraphCount) * 80.0
                + Double(codeBlockCount) * 180.0
                + Double(headingCount) * 40.0
                + Double(tableCount) * 120.0
            return rawScore * (1.0 - min(linkDensity, 0.85))
        }
    }

    private func selectMainContainer(in root: HTMLNode) -> HTMLNode? {
        var bestArticle: (node: HTMLNode, score: Double)?
        var bestMain: (node: HTMLNode, score: Double)?
        var bestDiv: (node: HTMLNode, score: Double)?

        @discardableResult
        func compute(_ node: HTMLNode, insideLink: Bool) -> ContentMetrics {
            var metrics = ContentMetrics()
            switch node.kind {
            case .text(let str):
                let len = str.trimmingCharacters(in: .whitespacesAndNewlines).count
                metrics.totalTextLength = len
                if insideLink {
                    metrics.linkTextLength = len
                }
                return metrics
            case .element(let tag, _):
                if tag == "p" { metrics.paragraphCount += 1 }
                if tag == "pre" { metrics.codeBlockCount += 1 }
                if ["h1", "h2", "h3", "h4"].contains(tag) { metrics.headingCount += 1 }
                if tag == "table" { metrics.tableCount += 1 }
                let nowInLink = insideLink || tag == "a"
                for child in node.children {
                    metrics.add(compute(child, insideLink: nowInLink))
                }
                let score = metrics.score
                if tag == "article" {
                    if bestArticle == nil || score > bestArticle!.score {
                        bestArticle = (node, score)
                    }
                } else if tag == "main" || node.attr("role")?.lowercased() == "main" {
                    if bestMain == nil || score > bestMain!.score {
                        bestMain = (node, score)
                    }
                } else if tag == "div" || tag == "section" {
                    if bestDiv == nil || score > bestDiv!.score {
                        bestDiv = (node, score)
                    }
                }
                return metrics
            case .document:
                for child in node.children {
                    metrics.add(compute(child, insideLink: insideLink))
                }
                return metrics
            }
        }

        _ = compute(root, insideLink: false)

        if let bestArticle {
            return bestArticle.node
        }
        if let bestMain {
            return bestMain.node
        }
        if let bestDiv, bestDiv.score >= 120 {
            return bestDiv.node
        }
        return root
    }

    // MARK: - Tree Helpers

    private func findFirst(in node: HTMLNode, tag: String) -> HTMLNode? {
        findFirst(in: node, where: { $0.tag == tag })
    }

    private func findFirst(in node: HTMLNode, where predicate: (HTMLNode) -> Bool) -> HTMLNode? {
        if predicate(node) {
            return node
        }
        for child in node.children {
            if let found = findFirst(in: child, where: predicate) {
                return found
            }
        }
        return nil
    }

    private func walk(_ node: HTMLNode, visit: (HTMLNode) -> Void) {
        visit(node)
        for child in node.children {
            walk(child, visit: visit)
        }
    }

    private func collapseWhitespace(_ text: String) -> String {
        text.components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}

// MARK: - Lightweight HTML Tree & Parser

private struct HTMLNode {
    private static let blockElementTags: Set<String> = [
        "p", "div", "section", "article", "main", "header", "figure", "figcaption",
        "h1", "h2", "h3", "h4", "h5", "h6", "pre", "blockquote",
        "ul", "ol", "li", "table", "hr", "dl", "dt", "dd"
    ]

    enum Kind {
        case document
        case element(tag: String, attributes: [String: String])
        case text(String)
    }

    let kind: Kind
    var children: [HTMLNode]
    var containsPrimaryContainer: Bool
    var containsBlockDescendant: Bool

    init(kind: Kind, children: [HTMLNode]) {
        self.kind = kind
        self.children = children
        let selfIsPrimary: Bool
        if case .element(let tag, _) = kind {
            selfIsPrimary = (tag == "article" || tag == "main")
        } else {
            selfIsPrimary = false
        }
        self.containsPrimaryContainer = selfIsPrimary || children.contains(where: \.containsPrimaryContainer)
        self.containsBlockDescendant = children.contains(where: { $0.isBlockSelf || $0.containsBlockDescendant })
    }

    mutating func appendChild(_ child: HTMLNode) {
        if child.containsPrimaryContainer {
            containsPrimaryContainer = true
        }
        if child.isBlockSelf || child.containsBlockDescendant {
            containsBlockDescendant = true
        }
        children.append(child)
    }

    var isBlockSelf: Bool {
        guard let tag else { return false }
        return Self.blockElementTags.contains(tag)
    }

    var tag: String? {
        if case .element(let tag, _) = kind {
            return tag
        }
        return nil
    }

    func attr(_ name: String) -> String? {
        if case .element(_, let attrs) = kind {
            return attrs[name.lowercased()]
        }
        return nil
    }

    var innerText: String {
        switch kind {
        case .text(let value):
            return value
        case .document, .element:
            return children.map(\.innerText).joined()
        }
    }
}

private enum HTMLMiniParser {
    private static let voidTags: Set<String> = [
        "area", "base", "br", "col", "embed", "hr", "img", "input",
        "link", "meta", "param", "source", "track", "wbr"
    ]

    private static let rawTextTags: Set<String> = ["script", "style"]
    private static let maxContainerDepth = 128
    private static let maxHardDepth = 160
    private static let flattenableWrapperTags: Set<String> = ["div", "span", "section", "font"]

    static func parse(_ html: String) -> HTMLNode {
        var stack: [HTMLNode] = [HTMLNode(kind: .document, children: [])]
        var index = html.startIndex
        var noClosingAngleAhead = false

        while index < html.endIndex {
            if html[index] == "<" && !noClosingAngleAhead {
                // Comment
                if html[index...].hasPrefix("<!--") {
                    if let endComment = html.range(of: "-->", range: html.index(index, offsetBy: 4, limitedBy: html.endIndex).map { $0..<html.endIndex } ?? index..<html.endIndex) {
                        index = endComment.upperBound
                    } else {
                        break
                    }
                    continue
                }
                // DOCTYPE or processing instruction
                if html[index...].hasPrefix("<!") || html[index...].hasPrefix("<?") {
                    if let close = html[index...].firstIndex(of: ">") {
                        index = html.index(after: close)
                    } else {
                        break
                    }
                    continue
                }

                // Closing tag
                if html[index...].hasPrefix("</") {
                    let nameStart = html.index(index, offsetBy: 2, limitedBy: html.endIndex) ?? html.endIndex
                    if let close = html[nameStart...].firstIndex(of: ">") {
                        let rawName = html[nameStart..<close]
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                            .lowercased()
                        closeTag(rawName, in: &stack)
                        index = html.index(after: close)
                        continue
                    } else {
                        noClosingAngleAhead = true
                    }
                }

                // Opening tag
                if !noClosingAngleAhead {
                    switch parseOpeningTag(in: html, from: index) {
                    case .parsed(let parsed):
                        let tag = parsed.tag
                        handleImplicitClosing(forOpening: tag, in: &stack)

                        let element = HTMLNode(kind: .element(tag: tag, attributes: parsed.attributes), children: [])
                        index = parsed.nextIndex

                        if parsed.selfClosing || voidTags.contains(tag) {
                            stack[stack.count - 1].appendChild(element)
                        } else if rawTextTags.contains(tag) {
                            // Consume until matching closing tag
                            let closingNeedle = "</\(tag)"
                            if let closeRange = html.range(of: closingNeedle, options: .caseInsensitive, range: index..<html.endIndex),
                               let closeGT = html[closeRange.upperBound...].firstIndex(of: ">") {
                                index = html.index(after: closeGT)
                            } else {
                                index = html.endIndex
                            }
                            stack[stack.count - 1].appendChild(element)
                        } else if stack.count >= maxHardDepth
                            || (stack.count >= maxContainerDepth && flattenableWrapperTags.contains(tag)) {
                            // Flatten excessively deep malformed HTML without dropping inner content
                            // or risking recursive stack overflow.
                        } else {
                            stack.append(element)
                        }
                        continue
                    case .unterminatedAtEOF:
                        noClosingAngleAhead = true
                    case .notATag:
                        break
                    }
                }
            }

            // Text node
            let nextTagStart: String.Index
            if noClosingAngleAhead {
                nextTagStart = html.endIndex
            } else {
                nextTagStart = html[html.index(after: index)...].firstIndex(of: "<") ?? html.endIndex
            }
            let rawText = String(html[index..<nextTagStart])
            let decoded = HTMLEntityDecoder.decode(rawText)
            if !decoded.isEmpty {
                stack[stack.count - 1].appendChild(HTMLNode(kind: .text(decoded), children: []))
            }
            index = nextTagStart
        }

        while stack.count > 1 {
            let finished = stack.removeLast()
            stack[stack.count - 1].appendChild(finished)
        }
        return stack[0]
    }

    private static func closeTag(_ tag: String, in stack: inout [HTMLNode]) {
        guard let matchIdx = stack.lastIndex(where: { $0.tag == tag }), matchIdx > 0 else {
            return
        }
        while stack.count > matchIdx {
            let finished = stack.removeLast()
            stack[stack.count - 1].appendChild(finished)
        }
    }

    private static func handleImplicitClosing(forOpening tag: String, in stack: inout [HTMLNode]) {
        guard let currentTag = stack.last?.tag else { return }
        if tag == "li" && currentTag == "li" {
            closeTag("li", in: &stack)
        } else if tag == "p" && currentTag == "p" {
            closeTag("p", in: &stack)
        } else if (tag == "td" || tag == "th") && (currentTag == "td" || currentTag == "th") {
            closeTag(currentTag, in: &stack)
        } else if tag == "tr" && (currentTag == "tr" || currentTag == "td" || currentTag == "th") {
            closeTag("tr", in: &stack)
        }
    }

    private struct ParsedTag {
        let tag: String
        let attributes: [String: String]
        let selfClosing: Bool
        let nextIndex: String.Index
    }

    private enum ParseOpeningTagResult {
        case parsed(ParsedTag)
        case notATag
        case unterminatedAtEOF
    }

    private static func parseOpeningTag(in html: String, from start: String.Index) -> ParseOpeningTagResult {
        var idx = html.index(after: start)
        guard idx < html.endIndex else { return .unterminatedAtEOF }

        // Read tag name
        let nameStart = idx
        while idx < html.endIndex {
            let ch = html[idx]
            if ch.isLetter || ch.isNumber || ch == "-" || ch == ":" || ch == "_" {
                idx = html.index(after: idx)
            } else {
                break
            }
        }
        guard idx > nameStart else { return .notATag }
        let tagName = html[nameStart..<idx].lowercased()

        var attributes: [String: String] = [:]
        var selfClosing = false

        while idx < html.endIndex {
            skipWhitespace(in: html, index: &idx)
            guard idx < html.endIndex else { break }

            if html[idx] == ">" {
                return .parsed(ParsedTag(tag: tagName, attributes: attributes, selfClosing: selfClosing, nextIndex: html.index(after: idx)))
            }
            if html[idx] == "/" {
                selfClosing = true
                idx = html.index(after: idx)
                continue
            }

            // Attribute name
            let attrStart = idx
            while idx < html.endIndex {
                let ch = html[idx]
                if ch == "=" || ch == ">" || ch == "/" || ch.isWhitespace {
                    break
                }
                idx = html.index(after: idx)
            }
            guard idx > attrStart else {
                idx = html.index(after: idx)
                continue
            }
            let attrName = html[attrStart..<idx].lowercased()

            skipWhitespace(in: html, index: &idx)
            var attrValue = ""
            if idx < html.endIndex && html[idx] == "=" {
                idx = html.index(after: idx)
                skipWhitespace(in: html, index: &idx)
                if idx < html.endIndex {
                    let quote = html[idx]
                    if quote == "\"" || quote == "'" {
                        idx = html.index(after: idx)
                        let valStart = idx
                        while idx < html.endIndex && html[idx] != quote {
                            idx = html.index(after: idx)
                        }
                        attrValue = HTMLEntityDecoder.decode(String(html[valStart..<idx]))
                        if idx < html.endIndex && html[idx] == quote {
                            idx = html.index(after: idx)
                        }
                    } else {
                        let valStart = idx
                        while idx < html.endIndex && !html[idx].isWhitespace && html[idx] != ">" {
                            idx = html.index(after: idx)
                        }
                        attrValue = HTMLEntityDecoder.decode(String(html[valStart..<idx]))
                    }
                }
            }
            attributes[attrName] = attrValue
        }

        return .unterminatedAtEOF
    }

    private static func skipWhitespace(in html: String, index: inout String.Index) {
        while index < html.endIndex && html[index].isWhitespace {
            index = html.index(after: index)
        }
    }
}

// MARK: - HTML to Markdown Renderer

private struct HTMLToMarkdownRenderer {
    let baseURL: URL?
    var codeBlocks: [ExtractedCodeBlock] = []

    mutating func render(root: HTMLNode) -> String {
        var blocks: [String] = []
        collectBlocks(from: root, into: &blocks, listDepth: 0)
        let joined = blocks
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
        return joined
    }

    private mutating func collectBlocks(from node: HTMLNode, into blocks: inout [String], listDepth: Int) {
        switch node.kind {
        case .text(let text):
            let cleaned = normalizeInlineWhitespace(text).trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty {
                blocks.append(cleaned)
            }
        case .document:
            for child in node.children {
                collectBlocks(from: child, into: &blocks, listDepth: listDepth)
            }
        case .element(let tag, _):
            switch tag {
            case "h1", "h2", "h3", "h4", "h5", "h6":
                let level = Int(String(tag.dropFirst())) ?? 2
                let text = renderInlineChildren(of: node).trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    blocks.append("\(String(repeating: "#", count: level)) \(text)")
                }
            case "p":
                let text = renderInlineChildren(of: node).trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    blocks.append(text)
                }
            case "pre":
                if let rendered = renderPreBlock(node) {
                    blocks.append(rendered)
                }
            case "blockquote":
                var innerBlocks: [String] = []
                for child in node.children {
                    collectBlocks(from: child, into: &innerBlocks, listDepth: listDepth)
                }
                let content = innerBlocks.joined(separator: "\n\n")
                if !content.isEmpty {
                    let quoted = content
                        .components(separatedBy: .newlines)
                        .map { $0.isEmpty ? ">" : "> \($0)" }
                        .joined(separator: "\n")
                    blocks.append(quoted)
                }
            case "ul":
                let listText = renderList(node, ordered: false, depth: listDepth)
                if !listText.isEmpty {
                    blocks.append(listText)
                }
            case "ol":
                let listText = renderList(node, ordered: true, depth: listDepth)
                if !listText.isEmpty {
                    blocks.append(listText)
                }
            case "table":
                if let tableMarkdown = renderTable(node) {
                    blocks.append(tableMarkdown)
                }
            case "hr":
                blocks.append("---")
            case "figure":
                var figBlocks: [String] = []
                for child in node.children {
                    collectBlocks(from: child, into: &figBlocks, listDepth: listDepth)
                }
                if !figBlocks.isEmpty {
                    blocks.append(figBlocks.joined(separator: "\n"))
                }
            case "figcaption":
                let text = renderInlineChildren(of: node).trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    blocks.append("*\(text)*")
                }
            case "img":
                let md = renderInline(node).trimmingCharacters(in: .whitespacesAndNewlines)
                if !md.isEmpty {
                    blocks.append(md)
                }
            default:
                if containsBlockElement(node) {
                    var inlineBuffer: [HTMLNode] = []
                    for child in node.children {
                        if isBlockElement(child) {
                            flushInlineBuffer(&inlineBuffer, into: &blocks)
                            collectBlocks(from: child, into: &blocks, listDepth: listDepth)
                        } else {
                            inlineBuffer.append(child)
                        }
                    }
                    flushInlineBuffer(&inlineBuffer, into: &blocks)
                } else {
                    let text = renderInlineChildren(of: node).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !text.isEmpty {
                        blocks.append(text)
                    }
                }
            }
        }
    }

    private func flushInlineBuffer(_ buffer: inout [HTMLNode], into blocks: inout [String]) {
        guard !buffer.isEmpty else { return }
        let rendered = buffer.map { renderInline($0) }.joined()
        let cleaned = cleanupInlineResult(rendered)
        if !cleaned.isEmpty {
            blocks.append(cleaned)
        }
        buffer.removeAll(keepingCapacity: true)
    }

    private func isBlockElement(_ node: HTMLNode) -> Bool {
        node.isBlockSelf
    }

    private func containsBlockElement(_ node: HTMLNode) -> Bool {
        node.containsBlockDescendant
    }

    private mutating func renderPreBlock(_ preNode: HTMLNode) -> String? {
        let codeChild = preNode.children.first { $0.tag == "code" }
        let language = detectLanguage(preNode: preNode, codeNode: codeChild)
        let rawCode = (codeChild ?? preNode).innerText
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        // Trim leading/trailing blank lines only, preserving internal indentation
        var lines = rawCode.components(separatedBy: "\n")
        while lines.first?.trimmingCharacters(in: .whitespaces).isEmpty == true {
            lines.removeFirst()
        }
        while lines.last?.trimmingCharacters(in: .whitespaces).isEmpty == true {
            lines.removeLast()
        }
        let code = lines.joined(separator: "\n")
        guard !code.isEmpty else { return nil }

        codeBlocks.append(ExtractedCodeBlock(language: language, code: code))

        let fenceLength = max(3, longestBacktickRun(in: code) + 1)
        let fence = String(repeating: "`", count: fenceLength)
        let langTag = sanitizeCodeFenceLanguage(language)
        return "\(fence)\(langTag)\n\(code)\n\(fence)"
    }

    private func longestBacktickRun(in text: String) -> Int {
        var maxRun = 0
        var current = 0
        for ch in text {
            if ch == "`" {
                current += 1
                if current > maxRun { maxRun = current }
            } else {
                current = 0
            }
        }
        return maxRun
    }

    private func sanitizeCodeFenceLanguage(_ language: String?) -> String {
        guard let language else { return "" }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "+#-_."))
        let scalars = language.unicodeScalars.filter { allowed.contains($0) }
        return String(String.UnicodeScalarView(scalars).prefix(32))
    }

    private func detectLanguage(preNode: HTMLNode, codeNode: HTMLNode?) -> String? {
        let candidates: [String?] = [
            codeNode?.attr("data-lang"),
            codeNode?.attr("data-language"),
            codeNode?.attr("class"),
            preNode.attr("data-lang"),
            preNode.attr("data-language"),
            preNode.attr("class")
        ]

        for raw in candidates.compactMap({ $0 }) {
            if let lang = parseLanguageToken(from: raw) {
                return lang
            }
        }
        return nil
    }

    private func parseLanguageToken(from raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return nil }

        // Direct data-lang attribute like "swift" or "go"
        if !trimmed.contains(" ") && !trimmed.contains("-") && !trimmed.contains(":") {
            return normalizeLanguageName(trimmed)
        }

        // Handle brush: python
        if let brushRange = trimmed.range(of: "brush:") {
            let after = trimmed[brushRange.upperBound...]
                .trimmingCharacters(in: .whitespaces)
                .split(whereSeparator: { $0 == ";" || $0.isWhitespace })
                .first
            if let after {
                return normalizeLanguageName(String(after))
            }
        }

        let tokens = trimmed.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let prefixes = ["language-", "lang-", "highlight-source-", "source-", "code-"]
        for token in tokens {
            for prefix in prefixes {
                if token.hasPrefix(prefix) {
                    let lang = String(token.dropFirst(prefix.count))
                    if let normalized = normalizeLanguageName(lang) {
                        return normalized
                    }
                }
            }
        }

        return nil
    }

    private func normalizeLanguageName(_ raw: String) -> String? {
        let cleaned = raw.trimmingCharacters(in: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "+#-_.")).inverted)
        guard !cleaned.isEmpty, cleaned != "none", cleaned != "plaintext", cleaned != "text" else {
            return cleaned == "plaintext" || cleaned == "text" ? "text" : nil
        }
        let aliases: [String: String] = [
            "golang": "go",
            "py": "python",
            "js": "javascript",
            "ts": "typescript",
            "rs": "rust",
            "sh": "bash",
            "shell": "bash",
            "zsh": "bash",
            "yml": "yaml",
            "objc": "objective-c",
            "c++": "cpp",
            "c#": "csharp",
            "rb": "ruby",
            "kt": "kotlin",
            "md": "markdown"
        ]
        return aliases[cleaned] ?? cleaned
    }

    private mutating func renderList(_ listNode: HTMLNode, ordered: Bool, depth: Int) -> String {
        var lines: [String] = []
        var itemNumber = 1
        let indent = String(repeating: "  ", count: depth)

        for child in listNode.children where child.tag == "li" {
            var inlineParts: [String] = []
            var nestedLists: [String] = []

            for liChild in child.children {
                if liChild.tag == "ul" {
                    let sub = renderList(liChild, ordered: false, depth: depth + 1)
                    if !sub.isEmpty { nestedLists.append(sub) }
                } else if liChild.tag == "ol" {
                    let sub = renderList(liChild, ordered: true, depth: depth + 1)
                    if !sub.isEmpty { nestedLists.append(sub) }
                } else if liChild.tag == "p" {
                    let pText = renderInlineChildren(of: liChild).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !pText.isEmpty { inlineParts.append(pText) }
                } else {
                    let part = renderInline(liChild)
                    if !part.isEmpty { inlineParts.append(part) }
                }
            }

            let bullet = ordered ? "\(itemNumber)." : "-"
            let text = cleanupInlineResult(inlineParts.joined(separator: " "))
            if !text.isEmpty {
                lines.append("\(indent)\(bullet) \(text)")
                itemNumber += 1
            }
            for sub in nestedLists {
                lines.append(sub)
            }
        }

        return lines.joined(separator: "\n")
    }

    private func renderTable(_ tableNode: HTMLNode) -> String? {
        var rows: [[String]] = []
        var hasExplicitHeaderRow = false

        func collectRows(from node: HTMLNode, inThead: Bool) {
            for child in node.children {
                guard let tag = child.tag else { continue }
                if tag == "thead" {
                    collectRows(from: child, inThead: true)
                } else if tag == "tbody" || tag == "tfoot" {
                    collectRows(from: child, inThead: false)
                } else if tag == "tr" {
                    var cells: [String] = []
                    var allTH = true
                    for cell in child.children where cell.tag == "th" || cell.tag == "td" {
                        if cell.tag != "th" { allTH = false }
                        let rawCell = renderInlineChildren(of: cell)
                            .replacingOccurrences(of: "\n", with: " ")
                            .replacingOccurrences(of: "|", with: "\\|")
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        cells.append(rawCell)
                    }
                    if !cells.isEmpty {
                        if rows.isEmpty && (inThead || allTH) {
                            hasExplicitHeaderRow = true
                        }
                        rows.append(cells)
                    }
                }
            }
        }

        collectRows(from: tableNode, inThead: false)
        guard !rows.isEmpty else { return nil }

        let columnCount = rows.map(\.count).max() ?? 0
        guard columnCount > 0 else { return nil }

        let normalizedRows = rows.map { row -> [String] in
            if row.count < columnCount {
                return row + Array(repeating: "", count: columnCount - row.count)
            }
            return row
        }

        let headerRow: [String]
        let bodyRows: [[String]]
        if hasExplicitHeaderRow || normalizedRows.count >= 1 {
            headerRow = normalizedRows[0]
            bodyRows = Array(normalizedRows.dropFirst())
        } else {
            headerRow = Array(repeating: "", count: columnCount)
            bodyRows = normalizedRows
        }

        var lines: [String] = []
        lines.append("| " + headerRow.joined(separator: " | ") + " |")
        lines.append("| " + Array(repeating: "---", count: columnCount).joined(separator: " | ") + " |")
        for row in bodyRows {
            lines.append("| " + row.joined(separator: " | ") + " |")
        }
        return lines.joined(separator: "\n")
    }

    private func renderInlineChildren(of node: HTMLNode) -> String {
        cleanupInlineResult(node.children.map { renderInline($0) }.joined())
    }

    private func renderInline(_ node: HTMLNode) -> String {
        switch node.kind {
        case .text(let value):
            return normalizeInlineWhitespace(value)
        case .document:
            return node.children.map { renderInline($0) }.joined()
        case .element(let tag, let attrs):
            switch tag {
            case "br":
                return "\n"
            case "code":
                let text = node.innerText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { return "" }
                if text.contains("`") {
                    return "`` \(text) ``"
                }
                return "`\(text)`"
            case "strong", "b":
                let inner = renderInlineChildren(of: node).trimmingCharacters(in: .whitespacesAndNewlines)
                return inner.isEmpty ? "" : "**\(inner)**"
            case "em", "i":
                let inner = renderInlineChildren(of: node).trimmingCharacters(in: .whitespacesAndNewlines)
                return inner.isEmpty ? "" : "*\(inner)*"
            case "del", "s":
                let inner = renderInlineChildren(of: node).trimmingCharacters(in: .whitespacesAndNewlines)
                return inner.isEmpty ? "" : "~~\(inner)~~"
            case "a":
                let inner = renderInlineChildren(of: node).trimmingCharacters(in: .whitespacesAndNewlines)
                guard let safeURL = sanitizeAnchorURL(attrs["href"]) else {
                    return inner
                }
                let encodedDestination = escapeMarkdownURLDestination(safeURL)
                if inner.isEmpty {
                    return encodedDestination
                }
                let safeLabel = escapeMarkdownBracketText(inner)
                return "[\(safeLabel)](\(encodedDestination))"
            case "img":
                guard let safeSrc = sanitizeImageURL(attrs["src"]) else {
                    return ""
                }
                let rawAlt = attrs["alt"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let safeAlt = escapeMarkdownBracketText(
                    normalizeInlineWhitespace(rawAlt).trimmingCharacters(in: .whitespacesAndNewlines)
                )
                let encodedDestination = escapeMarkdownURLDestination(safeSrc)
                return "![\(safeAlt)](\(encodedDestination))"
            default:
                return node.children.map { renderInline($0) }.joined()
            }
        }
    }

    private func sanitizeAnchorURL(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else {
            return nil
        }
        guard let resolved = URL(string: trimmed, relativeTo: baseURL)?.absoluteURL else {
            return nil
        }
        guard let scheme = resolved.scheme?.lowercased() else { return nil }
        if scheme == "http" || scheme == "https" {
            return URLSecurityValidator.isSafeHTTPURL(resolved) ? resolved.absoluteString : nil
        }
        if scheme == "mailto" {
            return resolved.absoluteString
        }
        return nil
    }

    private func sanitizeImageURL(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else {
            return nil
        }
        guard let resolved = URL(string: trimmed, relativeTo: baseURL)?.absoluteURL,
              URLSecurityValidator.isSafeHTTPURL(resolved) else {
            return nil
        }
        return resolved.absoluteString
    }

    private func escapeMarkdownBracketText(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.count)
        for ch in text {
            switch ch {
            case "[", "]":
                out.append("\\")
                out.append(ch)
            case "\r", "\n":
                out.append(" ")
            default:
                out.append(ch)
            }
        }
        return out
    }

    private func escapeMarkdownURLDestination(_ urlString: String) -> String {
        var out = ""
        out.reserveCapacity(urlString.count)
        for ch in urlString {
            switch ch {
            case "(": out.append("%28")
            case ")": out.append("%29")
            case " ": out.append("%20")
            case "<": out.append("%3C")
            case ">": out.append("%3E")
            case "\"": out.append("%22")
            case "'": out.append("%27")
            case "\\": out.append("%5C")
            default: out.append(ch)
            }
        }
        return out
    }

    private func normalizeInlineWhitespace(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count)
        var lastWasSpace = false
        for ch in text {
            if ch.isWhitespace {
                if !lastWasSpace {
                    result.append(" ")
                    lastWasSpace = true
                }
            } else {
                result.append(ch)
                lastWasSpace = false
            }
        }
        return result
    }

    private func cleanupInlineResult(_ raw: String) -> String {
        let lines = raw.components(separatedBy: "\n").map { line -> String in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            var collapsed = ""
            collapsed.reserveCapacity(trimmed.count)
            var lastWasSpace = false
            for ch in trimmed {
                if ch == " " || ch == "\t" {
                    if !lastWasSpace {
                        collapsed.append(" ")
                        lastWasSpace = true
                    }
                } else {
                    collapsed.append(ch)
                    lastWasSpace = false
                }
            }
            return collapsed
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
