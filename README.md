<p align="center">
  <img src="docs/icon.png" width="112" height="112" alt="ParqLens app icon">
</p>

<h1 align="center">ParqLens</h1>

<p align="center">
  <strong>Fast, native macOS exploration for local tabular data.</strong><br>
  Parquet, CSV, TSV, JSONL/NDJSON, SQLite, and DuckDB — without uploading anything.
</p>

<p align="center">
  <a href="https://github.com/MelikhanKundakci/ParqLens/actions/workflows/ci.yml"><img src="https://github.com/MelikhanKundakci/ParqLens/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <a href="https://github.com/MelikhanKundakci/ParqLens/actions/workflows/release.yml"><img src="https://github.com/MelikhanKundakci/ParqLens/actions/workflows/release.yml/badge.svg" alt="Release"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue.svg" alt="MIT License"></a>
  <img src="https://img.shields.io/badge/macOS-14.0%2B-black" alt="macOS 14.0+">
  <img src="https://img.shields.io/badge/Universal-arm64%20%2B%20x86__64-black" alt="Universal binary">
</p>

![ParqLens 15-second demo](docs/demo.gif)

> **Demo video:** [docs/demo.mp4](docs/demo.mp4) · **GitHub user-attachments placeholder:** `TBD — upload docs/demo.mp4 to a GitHub issue or release and replace this line with the resulting user-attachments URL.`

## Screenshots

| Grid | Frequency table | Column Inspector |
|---|---|---|
| ![Nested Parquet grid](docs/screenshots/grid.png) | ![Frequency table](docs/screenshots/frequency.png) | ![Column Inspector](docs/screenshots/inspector.png) |

| Command Palette | SQL Scratchpad | Quick Look |
|---|---|---|
| ![Command Palette](docs/screenshots/command-palette.png) | ![SQL Scratchpad](docs/screenshots/sql-scratchpad.png) | ![Quick Look preview](docs/screenshots/quicklook.png) |

The welcome screen with fixture-only Recent Files is captured at
[docs/screenshots/welcome.png](docs/screenshots/welcome.png).

## Why ParqLens

ParqLens is a native macOS data viewer built around three rules:

- **No full-file loads in Swift.** CSV, TSV, JSONL, Parquet, SQLite, and DuckDB reads are pushed into DuckDB or SQLite with bounded pagination.
- **A real native grid.** The main grid is AppKit `NSTableView` inside `NSScrollView`, with recycled cells, a latest-wins row cache, and fast Parquet row-number paging.
- **Local by default.** Files stay on the Mac. There is no account, telemetry, or upload path.

Use it to inspect a 5-million-row Parquet file, profile a column, filter a frequency table, join open files in SQL, or preview a database in Finder without opening a heavyweight BI tool.

## Highlights

- **Native grid** with keyboard navigation, active-cell detail, copy, and dark/light appearance.
- **Frequency tables** with explicit NULL buckets, counts, percentages, and one-click filtering.
- **Column Inspector** with SUMMARIZE statistics, 20-bin distributions, and top values.
- **Command Palette** (`⌘K`) for columns, visibility, frequency, inspector, scratchpad, and export.
- **Read-only SQL Scratchpad** (`⌘J`) with cross-file joins and an AppKit result grid.
- **SQLite and DuckDB browsing** with tables, views, and per-database table switching.
- **Export** of the current filtered/sorted view as CSV, JSONL, Parquet Snappy, or Parquet Zstd.
- **Quick Look** for formats macOS cannot preview natively.
- **Embedded `parqlens` CLI** with stdin streaming and temporary-file cleanup.
- **Universal release** for Apple Silicon and Intel Macs.

## Supported formats

| Format | Explore | SQL Scratchpad | Quick Look |
|---|:---:|:---:|:---:|
| Parquet | Yes | Yes | Yes |
| CSV / TSV | Yes | Yes | Native macOS preview |
| JSONL / NDJSON | Yes | Yes | Yes |
| SQLite | Yes | Yes | Yes |
| DuckDB | Yes | Yes | Yes |

## Install

### GitHub release

1. Download `ParqLens-1.0.0.zip` (about 29 MB) and `checksums.txt`.
2. Verify the ZIP:

   ```bash
   shasum -a 256 -c checksums.txt
   ```

3. Move `ParqLens.app` to `/Applications` (or `~/Applications`).
4. Launch it once and approve it under **System Settings → Privacy & Security →
   Open Anyway**. On macOS 15+, this is the supported first-launch flow for an
   unsigned/unnotarized app.

If you prefer an explicit command instead of the Settings flow:

```bash
xattr -dr com.apple.quarantine /Applications/ParqLens.app
open /Applications/ParqLens.app
```

ParqLens 1.0.0 is **ad-hoc signed and not notarized**. Do not disable Gatekeeper
globally, and only run a build you downloaded from the official release and
verified against `checksums.txt`.

### Homebrew personal tap

ParqLens is available through a **personal tap**, not the official
`Homebrew/homebrew-cask` tap. Official cask support requires Developer ID signing
and notarization.

Homebrew 7 requires explicit trust for third-party taps:

```bash
brew tap melikhankundakci/tap
brew trust --cask melikhankundakci/tap/parqlens
brew install --cask parqlens
```

Once the tap is installed and the cask trusted, the qualified form also works:

```bash
brew install --cask melikhankundakci/tap/parqlens
```

The cask installs the universal app and links the embedded
`Contents/Helpers/parqlens` binary. It includes explicit Gatekeeper caveats and a
`zap trash:` cleanup stanza. Homebrew downloads are quarantined; if the CLI is
blocked, apply the documented quarantine removal or install the CLI from the app
menu. See [docs/INSTALL.md](docs/INSTALL.md) for details.

## Quick Look

ParqLens Quick Look is intentionally scoped to formats macOS cannot preview
natively:

- `.parquet`
- `.jsonl` / `.ndjson`
- `.duckdb`
- `.sqlite` / `.sqlite3` / `.db`

macOS keeps its native preview for `.csv` and `.tsv`, so ParqLens does not
compete with the built-in text preview.

Under ad-hoc signing, macOS may show a **one-time “unverified extension” prompt**
the first time the ParqLens Quick Look extension runs. Approve it once; fresh
previews then render normally. The extension is sandboxed, reads a user-selected
file read-only, and runs with:

```sql
SET memory_limit='64MB';
SET threads=1;
```

Previews use a hard 50-row limit, cap HTML tables at 40 columns, and fall back
gracefully on timeout or error. On the included fixtures, the extension's peak
physical footprint stays under 15 MiB; the 64 MB cap applies to DuckDB's working
memory.

## Command line

The release app includes a standalone `parqlens` helper:

```text
ParqLens.app/Contents/Helpers/parqlens
```

Install it from **ParqLens → Install 'parqlens' Command Line Tool…**, or use the
Homebrew cask. The helper does not link ParqLensCore or DuckDB.

```bash
parqlens path/to/data.parquet
parqlens path/to/sample.sqlite
cat events.jsonl | parqlens
cat data.tsv | parqlens --format tsv
parqlens --help
parqlens --version
```

Stdin is streamed to `$TMPDIR/ParqLensCLI/stdin-<uuid>.<ext>` and removed when
the tab closes or the app terminates. `PARQLENS_APP` can override app discovery.

## Requirements

- macOS 14.0 or later
- Universal build: `arm64` + `x86_64`
- For building: Xcode 15.4+ and [XcodeGen](https://github.com/yonaskolb/XcodeGen)
- Only one third-party package: `duckdb-swift` 1.1.3

## Build and test

```bash
brew install xcodegen
xcodegen generate

# Build the app, core, Quick Look extension, and embedded CLI
xcodebuild -project ParqLens.xcodeproj \
  -scheme ParqLensApp \
  -configuration Debug \
  -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO \
  build

# Generate the fixtures used by tests and screenshots
xcodebuild -project ParqLens.xcodeproj \
  -scheme ParqLensFixtures \
  -configuration Debug \
  -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO \
  build
./build/Build/Products/Debug/ParqLensFixtures Tests/Fixtures

# Run the test suite
xcodebuild -project ParqLens.xcodeproj \
  -scheme ParqLensCoreTests \
  -configuration Debug \
  -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO \
  test
```

Build a universal, ad-hoc-signed release:

```bash
UNIVERSAL=1 VERSION=1.0.0 ./scripts/package-release.sh
```

This produces `dist/ParqLens-1.0.0.zip`, `dist/ParqLens-1.0.0.dmg`, and
`dist/checksums.txt`. The script signs the framework, helper, Quick Look
extension, and app inside-out; it does not enable Hardened Runtime.

## Benchmark snapshot

Measured on an Apple Silicon Mac with the Release build:

| Scenario | Result |
|---|---:|
| Parquet cold open (5M rows) | 31.1 ms |
| Parquet far jump, `OFFSET 4,500,000` | 20.1 ms |
| Frequency table, 5,000 values | 16.0 ms |
| Column profile, DOUBLE + 20 bins | 128.4 ms |
| CSV cold open (391 MB) | 165.1 ms |
| CSV near-end page | 1,138 ms (I/O-bound scan) |
| App launch → window | 795 ms |
| Release app bundle | 55 MB |
| Universal release ZIP | 29 MB |

Quick Look fixtures complete well inside the DuckDB memory cap; Parquet, JSONL,
SQLite, and DuckDB previews render through the scoped extension.

## Architecture

```text
ParqLens.app
├── Contents/MacOS/ParqLens            SwiftUI shell + AppKit grid
├── Contents/Frameworks/
│   └── ParqLensCore.framework        DuckDB engine, query builders, services
├── Contents/Helpers/parqlens          standalone CLI helper
└── Contents/PlugIns/
    └── ParqLensQuickLook.appex        sandboxed Quick Look extension
```

- One shared `ParqLensCore.framework` is embedded and linked by the app and
  Quick Look extension. The extension does not embed a second DuckDB.
- All SQL identifiers and literals pass through `QueryBuilder`.
- DuckDB work runs off the main actor with generation tokens and latest-wins
  paging.
- The main grid remains AppKit `NSTableView`; no SwiftUI `Table`, `List`, or
  `LazyVStack` is used for the data grid.

## Documentation

- [Install and troubleshoot](docs/INSTALL.md)
- [Release process](docs/RELEASING.md)
- [Contributing](CONTRIBUTING.md)
- [Security policy](SECURITY.md)
- [Third-party notices](THIRD_PARTY_NOTICES.md)
- [Changelog](CHANGELOG.md)

## Limitations

- The public build is ad-hoc signed and not notarized.
- Ad-hoc Quick Look may require one macOS approval prompt.
- Official Homebrew cask support requires Developer ID signing + notarization.
- CSV near-end pagination remains a full scan in DuckDB 1.1.3.
- Engine-level query interruption is unavailable in `duckdb-swift` 1.1.3.

## License

MIT. See [LICENSE](LICENSE).
