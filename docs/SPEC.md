# ReadLocal Technical Specification

## 1. Overview

ReadLocal is an offline-first iOS 17+ read-it-later, RSS/Atom reader, and personal highlight vault written in Swift 6 with zero third-party dependencies. All domain logic lives in the pure-Swift `ReadLocalCore` SwiftPM package (supporting both iOS 17+ and macOS 14+ for fast headless unit testing), while `ReadLocalApp` provides the native SwiftUI interface.

## 2. Architecture Layers

| Layer | Module | Responsibility |
| --- | --- | --- |
| Domain Models | `ReadLocalCore/Models` | `Article`, `Highlight`, `HighlightColor`, `ExtractedCodeBlock`, `FeedEntry`, `ParsedFeed`, `FeedSubscription`, `ReaderBlock`, `ShareQueueItem` |
| Extraction Engine | `ReadLocalCore/Extraction` | Fault-tolerant HTML tokenizer/tree builder (`ArticleExtractor`), entity decoding (`HTMLEntityDecoder`), Markdown block parser (`MarkdownBlockParser`) |
| Feed Engine | `ReadLocalCore/Feeds` | `Foundation.XMLParser`-based RSS 2.0 & Atom 1.0 parser (`FeedParser`), RFC 822 / ISO 8601 date normalizer (`FeedDateParser`), `URLSession` client (`FeedFetcher`) |
| Local Persistence | `ReadLocalCore/Storage` | Atomic JSON actor vault (`ArticleStore`) and App Group Share Extension queue (`ShareQueueStore`) |
| Export Engine | `ReadLocalCore/Export` | Obsidian-ready YAML frontmatter + grouped highlights Markdown generator (`MarkdownExporter`) |
| Presentation | `ReadLocalApp` | SwiftUI views (`MainTabView`, `ArticleListView`, `ReaderView`, `CodeBlockView`, `HighlightSheetView`, `ExportMarkdownSheetView`, `FeedsView`, `SearchView`) and `@Observable` `ReadLocalViewModel` |

## 3. Core Component Specifications

### 3.1 Heuristic HTML Readability & Markdown Extractor (`ArticleExtractor`)

1. **Parsing**: Uses an internal fault-tolerant HTML tree builder (`HTMLMiniParser`) handling comments, doctypes, void elements (`<meta>`, `<link>`, `<br>`, `<hr>`, `<img>`), raw-text elements (`<script>`, `<style>`), implicit closing of `<p>`/`<li>`/`<tr>`/`<td>`/`<th>`, and exact whitespace preservation inside `<pre>`/`<code>`.
2. **Metadata Resolution**:
   - **Title**: `og:title` / `twitter:title` -> `<h1>` inside `<article>`/`<main>` -> `<title>` (with site-name suffix stripping) -> fallback heading/host.
   - **Author**: `meta[name="author"]` / `article:author` / `[rel="author"]` / `[itemprop="author"]` / `.author`/`.byline`.
   - **Published Date**: `article:published_time`, `pubdate`, `date`, or `<time datetime="...">` parsed through `FeedDateParser`.
   - **Canonical URL**: `link[rel="canonical"]` or `og:url`, resolved against `baseURL`.
   - **Reading Metrics**: Latin words at 220 WPM plus CJK characters at 450 CPM (minimum 1 minute).
3. **Noise Pruning**:
   - Unconditionally strips `<script>`, `<style>`, `<noscript>`, `<nav>`, `<footer>`, `<aside>`, `<form>`, `<svg>`, `<iframe>`, hidden elements (`hidden`, `aria-hidden="true"`, `display:none`), and ARIA navigation/banner/complementary roles.
   - Strips non-protected elements matching boilerplate class/id tokens (`ad-banner`, `advert`, `newsletter`, `cookie`, `sidebar`, `related-posts`, `comments`, `popup`, `modal`, etc.).
4. **Content Container Selection**:
   - Prefers `<article>`, then `<main>` / `[role="main"]`, then highest-scoring `<div>`/`<section>` scored by text length, paragraph count, code block count, table count, and penalized by link density.
5. **Markdown Rendering**:
   - Converts headings (`h1`–`h6`), nested lists (`ul`/`ol`), blockquotes, inline formatting (`strong`, `em`, `code`, `a`, `img`), pipe tables (`thead`/`tbody`/`tr`/`th`/`td`), and fenced `<pre><code>` blocks.
   - Detects programming language from `data-lang`, `data-language`, and class conventions (`language-*`, `lang-*`, `highlight-source-*`, `brush: *`), normalizing aliases (`golang` -> `go`, `py` -> `python`, `rs` -> `rust`, `ts` -> `typescript`, etc.).

### 3.2 RSS 2.0 & Atom 1.0 Parser (`FeedParser`)

- Uses `Foundation.XMLParser` synchronously inside a `Sendable` struct so Swift 6 strict concurrency checking passes cleanly.
- Extracts channel/feed metadata (`title`, `subtitle`, `siteURL`, `updatedAt`) and item/entry metadata (`guid`/`id`, `title`, `link`, `author`/`dc:creator`, `publishedAt`, `updatedAt`, `summary`, `content:encoded`/`content`, `categories`).
- Normalizes dates across RFC 822/2822 (including named timezone abbreviations `GMT`, `EST`, `PST`, `JST`, etc. and numeric offsets) and ISO 8601 (with or without fractional seconds).
- Deduplicates parsed entries in-order using normalized GUID/ID and canonicalized URL keys (lowercased scheme/host, stripped fragment and trailing slash).

### 3.3 Offline Vault & Full-Text Search (`ArticleStore`)

- Implemented as a Swift `actor` writing a versioned JSON snapshot (`readlocal_vault.json`) atomically (`Data.write(to:options: .atomic)`).
- Enforces deduplication on `saveArticle` and `ingest(feed:)` by comparing `externalGUID` and canonical `effectiveURL`.
- Full-text `search(query:status:favoritesOnly:)` applies multi-term AND matching across:
  - Title (+40 pts), Tag (+30 pts), Highlight Quote (+28 pts), Highlight Note (+26 pts), Code Block (+24 pts), Author (+20 pts), Markdown Body (+15 pts), plus exact phrase bonuses.
  - Returns ranked `ArticleSearchResult` values containing matched field badges and contextual text snippets.

### 3.4 Obsidian / Markdown Exporter (`MarkdownExporter`)

- Produces standards-compliant YAML frontmatter with safely escaped strings, ISO 8601 timestamps, reading metrics, highlight counts, and YAML sequence tags.
- Formats highlights either grouped by `HighlightColor` or chronologically, with optional Obsidian callout headers (`> [!quote]`, `> [!tip]`, `> [!info]`, `> [!important]`, `> [!note]`) and bulleted notes beneath each passage.
- Supports batch export (`exportBatch`) with deterministic slugified filenames and automatic numeric suffixing on collisions.

### 3.5 App Group Share Queue (`ShareQueueStore`)

- Stores queued `ShareQueueItem` entries in `share_queue.json` inside the configured App Group container (`group.dev.mymacs.readlocal`), falling back cleanly to the app's Application Support directory when running unsigned in Simulator or unit tests.
- Supports atomic `enqueue` (with canonical URL deduplication), `pendingItems`, `markProcessed`, `dequeueAll`, and `clear`.

## 4. Verification Strategy

- `Packages/ReadLocalCore` unit tests run via `swift test -Xswiftc -warnings-as-errors` covering:
  - `ArticleExtractorTests`: noisy HTML stripping, metadata, nested lists, blockquotes, pipe tables, language-tagged code blocks, and `MarkdownBlockParser`.
  - `FeedParserTests`: RSS 2.0 RFC 822 dates & deduplication, Atom 1.0 ISO 8601 dates & deduplication, and invalid input handling.
  - `ArticleStoreTests`: CRUD + reload persistence, inbox/archive/favorites, reading progress clamping, highlights CRUD, deduplicated feed ingestion, and full-text search across body/code/tags/highlights/notes.
  - `MarkdownExporterTests`: YAML frontmatter escaping, grouped callouts, highlights-only chronological export, and unique batch filenames.
  - `ShareQueueStoreTests`: enqueue, canonical URL deduplication, cross-instance persistence, selective processing, and queue draining.
- `ReadLocalApp` builds cleanly via `xcodebuild` targeting `generic/platform=iOS Simulator` with Swift 6 strict concurrency checking enabled.
