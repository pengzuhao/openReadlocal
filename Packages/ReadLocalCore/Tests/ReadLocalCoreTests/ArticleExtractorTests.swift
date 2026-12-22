import Foundation
import Testing
@testable import ReadLocalCore

@Suite("ArticleExtractor & MarkdownBlockParser Tests")
struct ArticleExtractorTests {

    @Test("Extracts clean metadata and strips nav, footer, scripts, styles, and ad chrome")
    func extractsCleanArticleFromNoisyHTML() {
        let html = """
        <!DOCTYPE html>
        <html lang="en">
        <head>
            <meta charset="utf-8" />
            <title>Structured Concurrency in Swift 6 | DevEngineering Blog</title>
            <meta name="author" content="Elena Vance" />
            <meta property="article:published_time" content="2025-02-14T09:30:00Z" />
            <meta name="description" content="A practical deep dive into Swift 6 actors, Sendable, and zero-data-race design." />
            <link rel="canonical" href="/posts/swift-6-concurrency" />
            <style>body { color: #111; } .ad-banner { display: block; }</style>
            <script>window.analytics = { track: function() { return "tracker-noise"; } };</script>
        </head>
        <body>
            <header class="site-header">
                <nav class="navbar">
                    <a href="/">Home</a>
                    <a href="/pricing">Pricing</a>
                    <a href="/login">Sign In</a>
                </nav>
            </header>

            <div class="cookie-consent">Accept all cookies now!</div>
            <div class="ad-banner">BUY CLOUD HOSTING 90% OFF</div>

            <main>
                <article class="post-content">
                    <h1>Structured Concurrency in Swift 6</h1>
                    <p>Swift 6 enables <strong>compile-time data-race safety</strong> using <code>Sendable</code> and isolated actors.</p>

                    <div class="newsletter-signup">Subscribe to our weekly spam newsletter!</div>

                    <h2>Core Principles</h2>
                    <ul>
                        <li>Isolate mutable state inside an <code>actor</code></li>
                        <li>Prefer value types for cross-task messages
                            <ul>
                                <li>Use immutable structs</li>
                                <li>Avoid shared reference graphs</li>
                            </ul>
                        </li>
                    </ul>

                    <blockquote>
                        <p>Concurrency is not parallelism, and isolation is not locking.</p>
                    </blockquote>

                    <h2>Swift Example</h2>
                    <pre><code class="hljs language-swift">actor Counter {
            private var value = 0

            func increment() -> Int {
                value += 1
                return value
            }
        }</code></pre>

                    <h2>Go Comparison</h2>
                    <pre data-lang="golang"><code>func worker(ch &lt;-chan int) {
            for v := range ch {
                fmt.Println(v)
            }
        }</code></pre>

                    <h2>Runtime Tradeoffs</h2>
                    <table>
                        <thead>
                            <tr><th>Mechanism</th><th>Safety</th><th>Overhead</th></tr>
                        </thead>
                        <tbody>
                            <tr><td>Actor</td><td>Compile-time</td><td>Low</td></tr>
                            <tr><td>Mutex</td><td>Runtime</td><td>Minimal</td></tr>
                        </tbody>
                    </table>
                </article>

                <aside class="sidebar">
                    <div class="related-posts">You might also like 10 clickbait articles</div>
                </aside>
            </main>

            <footer class="site-footer">
                <p>Copyright 2025 DevEngineering Inc. All rights reserved.</p>
            </footer>
        </body>
        </html>
        """

        let baseURL = URL(string: "https://dev.example.com/posts/swift-6-concurrency?utm_source=rss")!
        let extracted = ArticleExtractor().extract(html: html, baseURL: baseURL)

        #expect(extracted.title == "Structured Concurrency in Swift 6")
        #expect(extracted.author == "Elena Vance")
        #expect(extracted.canonicalURL?.absoluteString == "https://dev.example.com/posts/swift-6-concurrency")
        #expect(extracted.publishedAt != nil)
        #expect(extracted.excerpt.contains("Swift 6 actors"))
        #expect(extracted.wordCount > 30)
        #expect(extracted.readingTimeMinutes >= 1)

        // Noise must be stripped
        #expect(!extracted.markdown.contains("tracker-noise"))
        #expect(!extracted.markdown.contains("BUY CLOUD HOSTING"))
        #expect(!extracted.markdown.contains("Accept all cookies"))
        #expect(!extracted.markdown.contains("weekly spam newsletter"))
        #expect(!extracted.markdown.contains("clickbait articles"))
        #expect(!extracted.markdown.contains("Copyright 2025"))
        #expect(!extracted.markdown.contains("Pricing"))

        // Structure must be preserved
        #expect(extracted.markdown.contains("# Structured Concurrency in Swift 6"))
        #expect(extracted.markdown.contains("## Core Principles"))
        #expect(extracted.markdown.contains("**compile-time data-race safety**"))
        #expect(extracted.markdown.contains("- Isolate mutable state inside an `actor`"))
        #expect(extracted.markdown.contains("  - Use immutable structs"))
        #expect(extracted.markdown.contains("> Concurrency is not parallelism, and isolation is not locking."))

        // Code blocks + language detection + HTML entity decoding
        #expect(extracted.codeBlocks.count == 2)
        #expect(extracted.codeBlocks[0].language == "swift")
        #expect(extracted.codeBlocks[0].code.contains("actor Counter"))
        #expect(extracted.codeBlocks[1].language == "go")
        #expect(extracted.codeBlocks[1].code.contains("<-chan int"))
        #expect(extracted.markdown.contains("```swift\nactor Counter"))
        #expect(extracted.markdown.contains("```go\nfunc worker(ch <-chan int)"))

        // Markdown table
        #expect(extracted.markdown.contains("| Mechanism | Safety | Overhead |"))
        #expect(extracted.markdown.contains("| --- | --- | --- |"))
        #expect(extracted.markdown.contains("| Actor | Compile-time | Low |"))
    }

    @Test("Detects multiple language class conventions and parses blocks cleanly")
    func detectsLanguageClassConventionsAndParsesBlocks() {
        let html = """
        <article>
            <h1>Code Samples</h1>
            <pre><code class="lang-py">def greet(name: str) -&gt; str:\n    return f"hi {name}"</code></pre>
            <pre class="highlight-source-rust"><code>fn main() { println!("ok"); }</code></pre>
            <pre class="brush: ts; toolbar: false;"><code>const x: number = 42;</code></pre>
            <ol>
                <li>First step</li>
                <li>Second step</li>
            </ol>
            <hr />
        </article>
        """

        let extracted = ArticleExtractor().extract(html: html)
        #expect(extracted.codeBlocks.count == 3)
        #expect(extracted.codeBlocks[0].language == "python")
        #expect(extracted.codeBlocks[0].code.contains("-> str:"))
        #expect(extracted.codeBlocks[1].language == "rust")
        #expect(extracted.codeBlocks[2].language == "typescript")

        let blocks = MarkdownBlockParser.parse(extracted.markdown)
        let codeBlocks = blocks.compactMap { block -> (String?, String)? in
            if case .codeBlock(_, let lang, let code) = block { return (lang, code) }
            return nil
        }
        #expect(codeBlocks.count == 3)
        #expect(codeBlocks[0].0 == "python")
        #expect(codeBlocks[1].0 == "rust")
        #expect(codeBlocks[2].0 == "typescript")

        let hasOrderedList = blocks.contains { block in
            if case .orderedList(_, let items) = block {
                return items == ["First step", "Second step"]
            }
            return false
        }
        #expect(hasOrderedList)

        let hasDivider = blocks.contains { block in
            if case .divider = block { return true }
            return false
        }
        #expect(hasDivider)
    }
}
