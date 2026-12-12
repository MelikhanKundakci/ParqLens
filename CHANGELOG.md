# Changelog

All notable changes to ParqLens are documented here.

## v1.0.0 — 2026-12-12

### Added

- Universal macOS application for Apple Silicon and Intel (`arm64` + `x86_64`).
- Native AppKit grid with virtualized row cache, latest-wins paging, and Parquet
  `file_row_number` fast paths.
- CSV, TSV, JSONL/NDJSON, Parquet, SQLite, and DuckDB exploration.
- SQLite and DuckDB multi-table browsing for tables and views.
- Frequency tables with NULL buckets and one-click filtering.
- Column Inspector with summaries, distributions, and top values.
- Command Palette and read-only SQL Scratchpad with cross-file joins.
- CSV, JSONL, Parquet Snappy, and Parquet Zstd exports.
- Embedded `parqlens` command line helper with stdin streaming.
- Quick Look previews for Parquet, JSONL/NDJSON, DuckDB, and SQLite.
- Reproducible app icon and release packaging script.
- Universal release ZIP, DMG, and SHA256 checksums.

### Changed

- Single-source versioning through `MARKETING_VERSION`; the App, Core framework,
  Quick Look extension, and embedded CLI all report `1.0.0`.
- Quick Look is scoped to formats macOS cannot preview natively. macOS keeps its
  native CSV/TSV previews.

### Known limitations

- The public build is ad-hoc signed and not notarized. Gatekeeper requires a
  first-launch approval or explicit quarantine removal.
- Ad-hoc Quick Look may show a one-time macOS unverified-extension prompt.
- Official Homebrew cask support requires Developer ID signing and notarization.
- CSV near-end pagination is an I/O-bound scan in DuckDB 1.1.3.
- Engine-level query interruption is unavailable in `duckdb-swift` 1.1.3.
