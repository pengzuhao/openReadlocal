# Contributing to ReadLocal

Thank you for your interest in contributing to **ReadLocal**! ReadLocal is an open-source, offline-first iOS 17+ read-it-later app, RSS/Atom reader, and Obsidian Markdown highlight exporter built in **Swift 6** with **zero third-party dependencies**.

## Prerequisites

- **macOS** with **Xcode 16+** (Swift 6.0 compiler and iOS 17+ SDK)
- An **iOS 17+ Simulator** installed via Xcode
- Familiarity with Swift 6 strict concurrency (`actor`, `Sendable`, `@MainActor`) and SwiftUI (`@Observable`)

## Local Development Workflow

All domain logic lives in `Packages/ReadLocalCore` (which builds for both iOS 17+ and macOS 14+ for fast headless unit testing), while `ReadLocalApp` and `ReadLocalShareExtension` contain the iOS presentation and Share Sheet layers.

```bash
# 1. Run all ReadLocalCore Swift 6 unit tests (warnings treated as errors)
make test

# 2. Build ReadLocal.app for iOS Simulator (unsigned, warnings treated as errors)
make build-sim

# 3. Clean build caches when switching branches or toolchains
make clean
```

You can also run tests directly inside the core package:

```bash
cd Packages/ReadLocalCore && swift test -Xswiftc -warnings-as-errors
```

## Architecture & Engineering Guidelines

1. **Zero Third-Party Dependencies**: Do not add external SwiftPM packages, CocoaPods, or vendored frameworks unless approved in an issue first. Prefer Apple system frameworks (`Foundation`, `XMLParser`, `CryptoKit`, `SwiftUI`, `UniformTypeIdentifiers`).
2. **Swift 6 Strict Concurrency**:
   - `Packages/ReadLocalCore` compiles with `.swiftLanguageMode(.v6)` and `-warnings-as-errors`.
   - Keep models and stateless parsers (`ArticleExtractor`, `FeedParser`, `OPMLCodec`, `MarkdownExporter`, `FeedFetcher`) `Sendable` value types.
   - Keep stateful disk persistence (`ArticleStore`, `ShareQueueStore`, `OfflineImageCache`) isolated inside `actor`s with atomic writes (`options: [.atomic]`).
   - Keep UI state (`ReadLocalViewModel`, `ReaderPreferences`, `ShareExtensionState`) explicitly `@MainActor`.
3. **Offline-First & Privacy-First**:
   - Never introduce cloud accounts, telemetry, crash reporting SDKs, or background network calls without explicit user action.
   - Always validate remote URLs to `http` / `https` schemes before fetching (`FeedFetcher`, `OfflineImageCache`, `OPMLCodec`, `ShareViewController`).
   - Keep XML parsers (`FeedParser`, `OPMLCodec`) configured with `shouldResolveExternalEntities = false` and `externalEntityResolvingPolicy = .never`.
   - Preserve offline resilience: if a shared link cannot be fetched while offline, save a local fallback bookmark rather than dropping user data.
4. **Domain Logic Belongs in `ReadLocalCore`**:
   - Put parsing, extraction, storage, search, deduplication, and export logic in `Packages/ReadLocalCore/Sources/ReadLocalCore/` with deterministic unit tests under `Packages/ReadLocalCore/Tests/ReadLocalCoreTests/`.
   - Keep SwiftUI views focused on rendering and delegating mutations through `ReadLocalViewModel`.
5. **No Personal Paths or Secrets**:
   - Never commit personal Apple Developer Team IDs, signing certificates, provisioning profiles, or local machine paths into the repository.

## Commit Message Convention

We follow [Conventional Commits](https://www.conventionalcommits.org/):

- `feat(extraction): support nested <figure> captions in ArticleExtractor`
- `fix(feeds): handle RFC 2822 dates with single-digit days`
- `fix(storage): preserve highlights when updating article reading progress`
- `docs: update README architecture overview`
- `test(opml): add malformed XML and non-HTTP outline test cases`

## Pull Request Checklist

Before opening a pull request, please verify:

- [ ] `make test` passes cleanly with zero Swift 6 warnings.
- [ ] `make build-sim` builds cleanly for iOS Simulator with `SWIFT_TREAT_WARNINGS_AS_ERRORS=YES`.
- [ ] New or changed logic in `ReadLocalCore` includes unit tests covering both normal and edge/error cases (e.g., malformed HTML/XML, duplicate GUIDs/URLs, size limits, offline fallbacks).
- [ ] Any architectural or data-format changes update `docs/SPEC.md` and `README.md` / `README.zh-CN.md` as appropriate.
- [ ] No third-party dependencies, telemetry, or personal signing settings were introduced.
