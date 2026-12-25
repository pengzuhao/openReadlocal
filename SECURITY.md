# Security Policy

## Security & Privacy Model

**ReadLocal** is designed as an **offline-first, zero-telemetry, zero-backend** iOS application. All reading state, subscriptions, cached media, and highlights remain strictly on the user's device.

### Data Storage & Sandbox Boundaries

| Store | File / Location | Isolation & Controls |
| --- | --- | --- |
| **Article & Feed Vault** | `Application Support/ReadLocal/readlocal_vault.json` | Swift 6 `actor` (`ArticleStore`) with atomic file writes (`Data.write(to:options: .atomic)`). Protected by standard iOS app sandbox and OS Data Protection. |
| **App Group Share Queue** | `group.dev.mymacs.readlocal/share_queue.json` | Swift 6 `actor` (`ShareQueueStore`) shared strictly between `ReadLocalApp` and `ReadLocalShareExtension` via Apple's App Group entitlement. Falls back to Application Support in unsigned Simulator/test environments. |
| **Offline Image Cache** | `Caches/ReadLocal/OfflineImageCache/<sha256>.img` | Swift 6 `actor` (`OfflineImageCache`) keyed by SHA-256 of canonical URL (avoiding path-traversal characters). Enforces a **10 MB per-image cap** and **100 MB total LRU disk cap**. |
| **Reader Preferences** | `UserDefaults.standard` | Stores only non-sensitive UI preferences (font family, font size, line spacing, reader theme, code line-number toggle, and starter seed flag). |

### Network & Parser Hardening

- **No Telemetry or Backend**: ReadLocal never contacts third-party analytics, crash reporters, or cloud sync servers. Outbound network calls happen only when explicitly initiated by the user (saving a URL, subscribing/refreshing RSS/Atom feeds, or loading remote article images).
- **Strict URL Scheme Validation**: `FeedFetcher`, `OfflineImageCache`, `OPMLCodec`, `ReadLocalViewModel`, and `ShareViewController` reject any non-`http`/`https` URL schemes (preventing `file://`, `javascript:`, or custom scheme abuse).
- **XXE Protection in XML Parsing**: Both `FeedParser` (RSS 2.0 / Atom 1.0) and `OPMLCodec` (OPML 2.0) configure `Foundation.XMLParser` with:
  - `shouldResolveExternalEntities = false`
  - `externalEntityResolvingPolicy = .never`
- **Bounded Network Payloads**: `FeedFetcher` enforces a 25-second request timeout and a **15 MB maximum response size** (`defaultMaxResponseBytes`), while `OfflineImageCache` enforces a 20-second timeout and **10 MB per-image limit**.
- **No WebView Script Execution in Reader**: `ArticleExtractor` converts fetched HTML into plain Markdown while stripping `<script>`, `<style>`, `<iframe>`, `<form>`, and `<noscript>` tags; `ReaderView` renders native SwiftUI views via `MarkdownBlockParser` rather than executing untrusted page JavaScript in a `WKWebView`.

### Known Caveats & Scope Limitations

- **Unencrypted Local JSON at Rest (App-Layer)**: `readlocal_vault.json` and `share_queue.json` are stored as plaintext JSON inside the iOS sandbox and rely on iOS device passcode encryption (Data Protection) rather than a separate app-layer passphrase or Keychain encryption key. Avoid storing highly sensitive secrets inside saved notes or highlights on unlocked/shared devices.
- **Direct HTTP/HTTPS Fetching**: Fetching arbitrary user-supplied URLs or RSS feeds connects directly from the device (`URLSession.shared`) to the remote origin, which exposes the device's IP address and the `ReadLocal/1.0` User-Agent header to that remote publisher.
- **Cleartext `http://` URLs**: ReadLocal accepts `http://` URLs when explicitly provided by the user or present in legacy RSS/OPML feeds, subject to iOS App Transport Security (ATS) policies.
- **Temporary Export Files**: Exporting `.md` or `.opml` files via the iOS Share Sheet writes a temporary file to `FileManager.default.temporaryDirectory` before handing it to `UIActivityViewController`.

## Supported Versions

Security fixes are applied to the latest commit on the default branch (`main`).

| Version | Supported |
| --- | --- |
| `main` (latest) | Yes |
| Older commits | No |

## Reporting a Vulnerability

If you discover a security vulnerability (such as an XML/HTML parser crash or DoS, path traversal in cache/export filenames, unintended URL scheme handling, or App Group data exposure):

1. **Please do not open a public GitHub issue** for unpatched security vulnerabilities.
2. Use **GitHub Private Vulnerability Reporting** (under the repository's **Security -> Advisories -> Report a vulnerability** tab) if enabled, or contact the repository maintainer privately via their GitHub profile.
3. Include a clear description of the issue, affected file(s) (e.g., `ArticleExtractor.swift`, `FeedParser.swift`, `OfflineImageCache.swift`), minimal reproduction input (HTML/XML/OPML snippet or URL), and expected vs. actual behavior.

We aim to acknowledge reports within **5 business days** and coordinate a fix and disclosure timeline with the reporter.
