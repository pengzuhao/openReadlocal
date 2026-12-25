# ReadLocal

Offline-first native iOS 17+ read-it-later app, RSS/Atom reader, developer-grade code-block renderer, and Obsidian Markdown highlight exporter with zero subscriptions and zero third-party dependencies.

English | [简体中文](README.zh-CN.md)

![iOS 17+](https://img.shields.io/badge/iOS-17%2B-0A84FF?style=flat-square&logo=apple&logoColor=white)
![Swift 6](https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white)
![Dependencies](https://img.shields.io/badge/Dependencies-Zero-2EA043?style=flat-square)
![License](https://img.shields.io/badge/License-MIT-blue?style=flat-square)

## Why ReadLocal?

Modern read-it-later apps lock your saved articles and reading highlights behind cloud accounts, monthly subscriptions, and line-wrapped code blocks that ruin technical posts. **ReadLocal** keeps every saved article, RSS feed, cached image, and highlight on your device in open JSON and Markdown so you own your reading library permanently.

- **Zero subscriptions, zero cloud lock-in**: All articles, feeds, highlights, and reading progress stay on-device in atomic JSON (`readlocal_vault.json`), with instant export to plain `.md` files.
- **Built for technical & developer reading**: Preserves fenced `<pre><code>` language tags, renders syntax-colored code blocks with optional line numbers, horizontal scrolling (no line-wrapping), and one-tap copy.
- **Native Swift 6, zero third-party dependencies**: All parsing, extraction, storage, and export logic lives in `Packages/ReadLocalCore` using Apple system frameworks (`Foundation`, `XMLParser`, `CryptoKit`, `SwiftUI`).
- **Safari & iOS Share Extension included**: Share links from Safari or any app directly into the local App Group queue (`group.dev.mymacs.readlocal`) with optional quick tags and notes—even while offline.
- **RSS 2.0, Atom 1.0 & OPML 2.0**: Subscribe to feeds or migrate your entire reader via OPML import/export, parsed with XXE-safe `Foundation.XMLParser`.
- **Obsidian-ready highlight export**: Export full articles or highlight digests with YAML frontmatter, color-grouped or chronological highlights, and native Obsidian callouts (`> [!quote]`, `> [!tip]`, etc.).

## System Architecture

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/architecture/readlocal-architecture.dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/architecture/readlocal-architecture.light.png">
  <img alt="ReadLocal System Architecture" src="docs/architecture/readlocal-architecture.light.png">
</picture>

Interactive & vector views: [Interactive HTML](docs/architecture/readlocal-architecture.html) · [Light SVG](docs/architecture/readlocal-architecture.light.svg) · [Dark SVG](docs/architecture/readlocal-architecture.dark.svg)

**At a Glance:**
- **Pure-Swift Domain Core (`ReadLocalCore`)**: Supports both iOS 17+ and macOS 14+ so extraction, feed parsing, OPML, vault search, image caching, and Markdown export run fast headless unit tests via `swift test`.
- **Actor-Isolated Offline Storage**: `ArticleStore`, `ShareQueueStore`, and `OfflineImageCache` are Swift 6 `actor`s backed by atomic file writes, canonical URL/GUID deduplication, and bounded disk LRU caching.
- **Zero-Cloud App Group Handoff**: `ReadLocalShareExtension` enqueues shared links into `share_queue.json` inside `group.dev.mymacs.readlocal`, and `ReadLocalViewModel` drains them into `ArticleStore` on app open.

## Core Workflow

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/architecture/readlocal-workflow.dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/architecture/readlocal-workflow.light.png">
  <img alt="ReadLocal Core Workflow" src="docs/architecture/readlocal-workflow.light.png">
</picture>

Interactive & vector views: [Interactive HTML](docs/architecture/readlocal-workflow.html) · [Light SVG](docs/architecture/readlocal-workflow.light.svg) · [Dark SVG](docs/architecture/readlocal-workflow.dark.svg)

1. **Capture from Anywhere**: Save a URL from `ReadLocalShareExtension` (Safari / iOS Share Sheet with quick tags and notes), paste raw HTML/URL in `AddArticleSheetView`, subscribe to an RSS/Atom feed, or import an OPML 2.0 file in `FeedsView`.
2. **Queue & Direct Fetch**: Shared links persist immediately to `ShareQueueStore` (`share_queue.json`). When draining the queue or syncing feeds, `FeedFetcher` validates `http`/`https` URLs and downloads responses with a 25-second timeout and 15 MB cap.
3. **Resilient Offline Fallback**: If the device is offline or a shared URL fails to fetch during queue drain, `ReadLocalViewModel` saves a local bookmark stub to `ArticleStore` so no shared link is ever lost.
4. **Extract, Deduplicate & Persist**: `ArticleExtractor` strips navigation/ads/popups and converts the main article into clean Markdown (preserving tables and language-tagged code blocks), while `FeedParser` parses RSS 2.0 / Atom 1.0 XML with external entity resolution disabled. `ArticleStore` deduplicates by GUID and canonical URL and persists atomically; `OfflineImageCache` caches remote images on disk under SHA-256 filenames (10 MB/image, 100 MB LRU cap).
5. **Read, Highlight & Export**: `ReaderView` parses Markdown into typed `ReaderBlock` views with customizable typography/themes, horizontally scrolling `CodeBlockView`, five highlight colors with notes, weighted offline full-text search, and one-tap Markdown/Obsidian export via `MarkdownExporter`.

## Key Capabilities

### Core Engine Modules (`ReadLocalCore`)

| Module | Components | Key Capabilities |
| --- | --- | --- |
| **Extraction** | `ArticleExtractor`, `HTMLEntityDecoder`, `MarkdownBlockParser` | Fault-tolerant HTML tree builder (`HTMLMiniParser`), metadata resolution (OG/Twitter/`<h1>`/author/date/canonical URL), Latin (220 WPM) + CJK (450 CPM) reading metrics, noise/ad/cookie-banner pruning, Markdown tables, and fenced code-block language detection (`language-*`, `lang-*`, `highlight-source-*`, `data-lang`). |
| **Feeds & OPML** | `FeedParser`, `FeedDateParser`, `FeedFetcher`, `OPMLCodec` | Zero-dependency `Foundation.XMLParser` for RSS 2.0, Atom 1.0, and OPML 2.0 (with nested folder categories), RFC 822/2822 & ISO 8601/RFC 3339 date normalization, XXE disabled, canonical URL + GUID deduplication. |
| **Offline Storage** | `ArticleStore`, `ShareQueueStore`, `OfflineImageCache` | Swift 6 `actor` atomic JSON vault (`readlocal_vault.json`), Inbox/Archive/Favorites, normalized tags, reading progress tracking, App Group share queue (`share_queue.json`), and SHA-256 LRU disk image cache (10 MB/image, 100 MB total). |
| **Full-Text Search** | `ArticleStore.search` | Offline multi-term AND search ranked by field weights: Title (+40), Tag (+30), Highlight Quote (+28), Highlight Note (+26), Code Block (+24), Author (+20), Markdown Body (+15), plus exact phrase bonuses and snippets. |
| **Markdown Export** | `MarkdownExporter` | Escaped YAML frontmatter (`title`, `author`, `source`, `published`, `saved`, `status`, `favorite`, `reading_time_minutes`, `word_count`, `highlights_count`, `tags`), single or batch `.md` export, clipboard copy or iOS Share Sheet. |

### Highlight Colors & Obsidian Callout Mapping

| Color | Display Name | Obsidian Callout |
| --- | --- | --- |
| `yellow` | Yellow | `> [!quote]` |
| `green` | Green | `> [!tip]` |
| `blue` | Blue | `> [!info]` |
| `pink` | Pink | `> [!important]` |
| `purple` | Purple | `> [!note]` |

### Developer Reader Preferences (`ReadLocalApp`)

- **Typography**: `Serif`, `Sans`, and `Mono` designs with adjustable font size and line spacing (`ReaderPreferences`).
- **Themes**: `System`, `Paper` (warm sepia), and `Midnight` (low-glare dark).
- **Code Blocks (`CodeBlockView` + `SyntaxHighlighter`)**: Language badge header, optional line numbers, lightweight keyword/type/string/comment/number highlighting across Swift/Go/Rust/Python/SQL/Shell/TypeScript and more, horizontal scrolling with zero line wrapping, text selection, and one-tap clipboard copy.

## Quick Start

### Prerequisites

- **macOS** with **Xcode 16+** (Swift 6.0 toolchain and iOS 17+ SDK)
- An **iOS 17+ Simulator** runtime installed in Xcode

### Build & Test Commands

The `Makefile` automatically detects `/Applications/Xcode.app/Contents/Developer` when `xcode-select` points to Command Line Tools.

```bash
# Run all 8 ReadLocalCore Swift 6 unit test suites with warnings-as-errors
make test

# Build ReadLocal.app for iOS Simulator (unsigned, warnings-as-errors enabled)
make build-sim

# Clean local build and DerivedData artifacts
make clean
```

To run interactively in Simulator or on a physical iPhone/iPad:

1. Open `ReadLocal.xcodeproj` in Xcode 16+.
2. Select the `ReadLocal` scheme and an iOS 17+ Simulator (or your device).
3. Press `Cmd+R` to build and run. On first launch, ReadLocal seeds a starter offline guide article so you can test the code-block renderer, highlights, and Markdown export immediately.

### iOS Entitlements & Permissions Notes

- **App Group (`group.dev.mymacs.readlocal`)**: Configured in both `ReadLocalApp/ReadLocal.entitlements` and `ReadLocalShareExtension/ReadLocalShareExtension.entitlements` to share `share_queue.json`. When building for a physical device with your own Apple Developer team, update the bundle identifiers and App Group identifier (and pass your identifier to `ShareQueueStore`) to match your signing team. In unsigned Simulator builds or unit tests, `ShareQueueStore` automatically falls back to the app's Application Support directory.
- **Zero Sensitive Privacy Permissions**: ReadLocal does **not** request Camera, Face ID, Location, Photos, Contacts, Microphone, or Tracking permissions.
- **Network Access**: Strictly on-demand outbound `http`/`https` requests via `URLSession` only when you fetch a URL, refresh an RSS/Atom feed, or load a remote article image into `OfflineImageCache`. No telemetry, analytics, or backend servers exist.

## Project Structure

```text
openReadlocal/
├── Packages/
│   └── ReadLocalCore/                      # Pure Swift 6.0 package (iOS 17+ / macOS 14+)
│       ├── Package.swift
│       ├── Sources/ReadLocalCore/
│       │   ├── Models/                     # Article, Highlight, FeedModels, ReaderBlock, ShareQueueItem
│       │   ├── Extraction/                 # ArticleExtractor, HTMLEntityDecoder, MarkdownBlockParser
│       │   ├── Feeds/                      # FeedParser, FeedDateParser, FeedFetcher, OPMLCodec
│       │   ├── Storage/                    # ArticleStore, ShareQueueStore, OfflineImageCache
│       │   └── Export/                     # MarkdownExporter
│       └── Tests/ReadLocalCoreTests/       # 8 Swift 6 unit test suites
├── ReadLocalApp/                           # SwiftUI iOS 17+ main application
│   ├── ReadLocalApp.swift
│   ├── Info.plist
│   ├── ReadLocal.entitlements              # App Group: group.dev.mymacs.readlocal
│   ├── Utilities/                          # ReaderPreferences, SyntaxHighlighter
│   ├── ViewModels/                         # ReadLocalViewModel (@Observable @MainActor)
│   └── Views/                              # MainTabView, ArticleListView, ReaderView, CodeBlockView,
│                                           # HighlightSheetView, ExportMarkdownSheetView, FeedsView,
│                                           # SearchView, AddArticleSheetView, ShareSheetView
├── ReadLocalShareExtension/                # iOS Share Extension (Safari & Share Sheet)
│   ├── ShareViewController.swift           # SwiftUI confirmation sheet + App Group enqueue
│   ├── Info.plist
│   └── ReadLocalShareExtension.entitlements
├── ReadLocal.xcodeproj/
├── docs/
│   ├── SPEC.md                             # Detailed technical specification
│   └── architecture/                       # Archify interactive HTML, SVG & PNG diagrams
├── .github/
│   ├── ISSUE_TEMPLATE/                     # Bug report, feature request & issue config
│   └── PULL_REQUEST_TEMPLATE.md
├── CONTRIBUTING.md
├── SECURITY.md
├── Makefile
└── LICENSE
```

## Documentation, Contributing & Security

- **Technical Specification**: [docs/SPEC.md](docs/SPEC.md)
- **Contributing Guide**: [CONTRIBUTING.md](CONTRIBUTING.md)
- **Security & Privacy Model**: [SECURITY.md](SECURITY.md)
- **License**: MIT License — see [LICENSE](LICENSE)
