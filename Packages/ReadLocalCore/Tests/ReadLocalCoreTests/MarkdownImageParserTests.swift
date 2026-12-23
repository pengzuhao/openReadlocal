import Foundation
import Testing
@testable import ReadLocalCore

@Suite("MarkdownBlockParser Image Block Tests")
struct MarkdownImageParserTests {

    @Test("Parses standalone Markdown images with alt text, empty alt, and optional title")
    func parsesStandaloneImages() {
        let markdown = """
        # Architecture Overview

        ![System Diagram](https://cdn.example.com/images/system-diagram.png)

        ![](https://cdn.example.com/images/no-alt.jpg)

        ![Quoted Title](https://cdn.example.com/images/chart.webp "Quarterly Chart")
        """

        let blocks = MarkdownBlockParser.parse(markdown)
        #expect(blocks.count == 4)

        if case .heading(_, let level, let text) = blocks[0] {
            #expect(level == 1)
            #expect(text == "Architecture Overview")
        } else {
            Issue.record("Expected heading as block 0")
        }

        if case .image(_, let url, let alt) = blocks[1] {
            #expect(url == "https://cdn.example.com/images/system-diagram.png")
            #expect(alt == "System Diagram")
            #expect(blocks[1].plainText == "System Diagram")
        } else {
            Issue.record("Expected image as block 1")
        }

        if case .image(_, let url, let alt) = blocks[2] {
            #expect(url == "https://cdn.example.com/images/no-alt.jpg")
            #expect(alt == "")
        } else {
            Issue.record("Expected image with empty alt as block 2")
        }

        if case .image(_, let url, let alt) = blocks[3] {
            #expect(url == "https://cdn.example.com/images/chart.webp")
            #expect(alt == "Quoted Title")
        } else {
            Issue.record("Expected image with stripped title as block 3")
        }
    }

    @Test("Extracts inline images while preserving surrounding paragraphs, code blocks, and tables")
    func extractsInlineImagesMixedWithOtherBlocks() {
        let markdown = """
        Intro text before ![Inline Diagram](https://example.com/inline.png) and trailing explanation.

        ```markdown
        ![Not An Image Inside Code](https://example.com/code.png)
        ```

        | Col A | Col B |
        | --- | --- |
        | Val 1 | Val 2 |

        ![Wiki Logo](https://en.wikipedia.org/wiki/Swift_(programming_language).png)
        """

        let blocks = MarkdownBlockParser.parse(markdown)
        #expect(blocks.count == 6)

        if case .paragraph(_, let text) = blocks[0] {
            #expect(text == "Intro text before")
        } else {
            Issue.record("Expected leading paragraph")
        }

        if case .image(_, let url, let alt) = blocks[1] {
            #expect(url == "https://example.com/inline.png")
            #expect(alt == "Inline Diagram")
        } else {
            Issue.record("Expected extracted inline image")
        }

        if case .paragraph(_, let text) = blocks[2] {
            #expect(text == "and trailing explanation.")
        } else {
            Issue.record("Expected trailing paragraph")
        }

        if case .codeBlock(_, let lang, let code) = blocks[3] {
            #expect(lang == "markdown")
            #expect(code.contains("![Not An Image Inside Code]"))
        } else {
            Issue.record("Expected code block untouched")
        }

        if case .table(_, let table) = blocks[4] {
            #expect(table.headers == ["Col A", "Col B"])
            #expect(table.rows == [["Val 1", "Val 2"]])
        } else {
            Issue.record("Expected table block")
        }

        if case .image(_, let url, let alt) = blocks[5] {
            #expect(url == "https://en.wikipedia.org/wiki/Swift_(programming_language).png")
            #expect(alt == "Wiki Logo")
        } else {
            Issue.record("Expected image with balanced parentheses in URL")
        }
    }

    @Test("Leaves non-image Markdown links unchanged inside paragraphs")
    func preservesNonImageLinks() {
        let markdown = """
        Check out [Swift Documentation](https://swift.org/documentation/)! Also visit [Apple](https://apple.com).
        """

        let blocks = MarkdownBlockParser.parse(markdown)
        #expect(blocks.count == 1)
        if case .paragraph(_, let text) = blocks[0] {
            #expect(text == "Check out [Swift Documentation](https://swift.org/documentation/)! Also visit [Apple](https://apple.com).")
        } else {
            Issue.record("Expected single paragraph block with links intact")
        }
    }
}
