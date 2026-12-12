# Contributing to ParqLens

Thanks for helping improve ParqLens. The project is a native macOS app built with
Swift, AppKit, SwiftUI, and embedded DuckDB.

## Before you start

- Read the architecture guardrails below and the product documentation in
  `docs/`.
- Open an issue for user-visible behavior changes or new dependencies.
- Keep changes focused. Do not add third-party dependencies without approval.

## Development setup

Requirements:

- macOS 14.0+
- Xcode 15.4+ (the release build was verified with a current Xcode toolchain)
- [XcodeGen](https://github.com/yonaskolb/XcodeGen): `brew install xcodegen`

Generate the Xcode project from `project.yml`:

```bash
xcodegen generate
```

Never edit `ParqLens.xcodeproj/project.pbxproj` manually.

## Build and test

```bash
# Build the app, core framework, Quick Look extension, and embedded CLI
xcodebuild -project ParqLens.xcodeproj \
  -scheme ParqLensApp \
  -configuration Debug \
  -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO \
  build

# Generate fixtures, then run the test suite
xcodebuild -project ParqLens.xcodeproj \
  -scheme ParqLensFixtures \
  -configuration Debug \
  -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO \
  build
./build/Build/Products/Debug/ParqLensFixtures Tests/Fixtures

xcodebuild -project ParqLens.xcodeproj \
  -scheme ParqLensCoreTests \
  -configuration Debug \
  -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO \
  test
```

Generated fixture data is not committed. The generator source is tracked under
`Tests/Fixtures/Generator/`.

## Architecture guardrails

- The data grid must remain an AppKit `NSTableView` inside `NSScrollView`.
- Never load an entire CSV, Parquet, JSONL, SQLite, or DuckDB file into Swift
  memory. Reads, filters, sorts, and pagination belong in DuckDB or SQLite.
- All DuckDB calls stay off the main actor. Cross-actor models must be Sendable.
- Escape every SQL identifier and literal through `QueryBuilder`.
- Keep the Quick Look extension scoped to formats macOS cannot preview natively:
  Parquet, JSONL/NDJSON, DuckDB, and SQLite. Do not reclaim CSV/TSV.
- Do not enable Hardened Runtime for the ad-hoc release signing path; it prevents
  the sandboxed Quick Look extension from loading the shared framework.

## Pull requests

Please include:

- A short problem statement and the chosen approach.
- Tests for behavior changes, especially SQL escaping, pagination, and Quick Look.
- The exact build/test commands you ran and their results.
- Notes about user-visible or release-impacting changes.

All public repository content, commit messages, documentation, workflows, and
release notes must be in English.

## License

By contributing, you agree that your contributions are licensed under the
project's MIT License. See `LICENSE`.
