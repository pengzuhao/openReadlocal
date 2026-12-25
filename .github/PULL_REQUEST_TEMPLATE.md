## Summary

<!-- Explain what this PR changes and why. Link related issues (e.g., Closes #12). -->

## Scope of Changes

- [ ] `Packages/ReadLocalCore` (Models / Extraction / Feeds / Storage / Export)
- [ ] `ReadLocalApp` (SwiftUI Views / ViewModel / Reader Utilities)
- [ ] `ReadLocalShareExtension` (iOS Share Sheet / App Group Queue)
- [ ] Documentation / Tests / Tooling

## Verification

<!-- Describe how you verified the change locally. -->

- [ ] `make test` passes cleanly (Swift 6 strict concurrency, `-warnings-as-errors`)
- [ ] `make build-sim` builds cleanly for iOS Simulator (`SWIFT_TREAT_WARNINGS_AS_ERRORS=YES`)
- [ ] Added or updated unit tests in `Packages/ReadLocalCore/Tests/ReadLocalCoreTests/` (including edge/error cases)
- [ ] Tested manually in iOS Simulator (if UI or Share Extension changed)

## Checklist

- [ ] Zero third-party dependencies introduced
- [ ] Offline-first & zero-telemetry principles preserved
- [ ] URL validation (`http`/`https`) and XML XXE protections intact where applicable
- [ ] Updated `docs/SPEC.md` and `README.md` / `README.zh-CN.md` if public behavior changed
