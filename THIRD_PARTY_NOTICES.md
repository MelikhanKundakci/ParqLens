# Third-Party Notices

ParqLens is distributed under the MIT License. It uses the following open-source
components and platform frameworks.

## DuckDB

- Project: https://github.com/duckdb/duckdb
- License: MIT
- Use: embedded analytical query engine for CSV, TSV, JSONL/NDJSON, Parquet,
  and DuckDB database reads, plus the SQL Scratchpad and export paths.

## duckdb-swift

- Project: https://github.com/duckdb/duckdb-swift
- Version: 1.1.3
- License: MIT
- Use: Swift bindings to DuckDB. The resolved package is linked into the single
  shared `ParqLensCore.framework`.

## Apple platform frameworks

ParqLens uses Apple system frameworks including AppKit, SwiftUI, Swift Charts,
Foundation, UniformTypeIdentifiers, Quick Look, and SQLite3. These frameworks
are provided by macOS and are not redistributed with ParqLens.

## App icon and documentation assets

The ParqLens app icon and documentation artwork are original project assets,
generated from the repository's reproducible CoreGraphics scripts and fixture
data. They are covered by the project's MIT License.

---

If you believe a notice is missing, please open an issue before distributing a
modified build.
