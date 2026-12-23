# ReadLocal

**ReadLocal** is an open-source (MIT), offline-first native iOS 17+ read-it-later app, RSS/Atom reader, developer-friendly code-block renderer, and highlight-to-Markdown exporter — built as a zero-subscription replacement for Readwise Reader and Matter.

## Features

- **Heuristic HTML Readability & Markdown Extractor (`ArticleExtractor`)**
  - Strips navigation bars, footers, sidebars, scripts, styles, cookie banners, newsletter popups, and ad chrome.
  - Extracts title, author, published date, canonical URL, excerpt, word count, and reading time (including CJK character support).
  - Preserves headings, nested lists, blockquotes, Markdown pipe tables, and fenced `<pre><code>` blocks with automatic language detection (`language-swift`, `lang-go`, `highlight-source-rust`, `data-lang`, etc.).
- **RSS 2.0 & Atom 1.0 Feed Reader (`FeedParser`)**
  - Built on `Foundation.XMLParser` with zero third-party dependencies.
  - Normalizes RFC 822 / RFC 2822 and ISO 8601 / RFC 3339 timestamps.
  - Deduplicates entries automatically by GUID/ID and canonical link.
- **Offline Article & Highlight Vault (`ArticleStore`)**
  - Swift 6 `actor` backed by atomic JSON persistence on disk.
  - Inbox, Archive, Favorites, normalized tags, reading progress tracking, and colored highlights with attached notes.
  - Instant offline full-text search across titles, authors, Markdown bodies, code blocks, tags, highlights, and notes.
- **Obsidian & Markdown Exporter (`MarkdownExporter`)**
  - Generates clean YAML frontmatter (`title`, `author`, `source`, `published`, `saved`, `status`, `favorite`, `tags`, `highlights_count`).
  - Groups highlights by color or chronological order with optional Obsidian callouts (`> [!quote]`, `> [!tip]`, etc.) and attached notes.
  - Supports full-article export or highlights-only digest export via Copy or iOS Share Sheet (`.md` file).
- **App Group Share Queue (`ShareQueueStore`)**
  - Atomic JSON queue designed for receiving shared URLs from an iOS Share Extension with canonical URL deduplication.
- **Developer-Friendly SwiftUI Reader (`ReadLocalApp`)**
  - Customizable typography (Serif / Sans / Mono, font size, line spacing, System / Paper / Midnight themes).
  - Horizontal-scrolling syntax-colored code blocks with language badges, optional line numbers, and one-tap copy.

## Project Structure

```text
openIos/openReadlocal/
├── Packages/
│   └── ReadLocalCore/           # Swift 6.0 package (iOS 17+ / macOS 14+)
│       ├── Sources/ReadLocalCore/
│       │   ├── Models/          # Article, Highlight, FeedModels, ReaderBlock, ShareQueueItem
│       │   ├── Extraction/      # ArticleExtractor, HTMLEntityDecoder, MarkdownBlockParser
│       │   ├── Feeds/           # FeedParser, FeedDateParser, FeedFetcher
│       │   ├── Storage/         # ArticleStore, ShareQueueStore
│       │   └── Export/          # MarkdownExporter
│       └── Tests/ReadLocalCoreTests/
├── ReadLocalApp/                # SwiftUI iOS 17+ application
│   ├── Utilities/               # ReaderPreferences, SyntaxHighlighter
│   ├── ViewModels/              # ReadLocalViewModel
│   └── Views/                   # Inbox/Archive, Reader, CodeBlock, Highlights, Export, Feeds, Search
├── ReadLocal.xcodeproj/
├── docs/SPEC.md
└── Makefile
```

## Build & Test

Requires Xcode 16+ (Swift 6.0, iOS 17+ SDK). The `Makefile` automatically detects `/Applications/Xcode.app/Contents/Developer`.

```bash
# Run ReadLocalCore unit tests with Swift 6 warnings-as-errors
make test

# Build ReadLocal.app for iOS Simulator (unsigned)
make build-sim

# Clean build artifacts
make clean
```

## License

MIT License — see [LICENSE](LICENSE).
