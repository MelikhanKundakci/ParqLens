## Summary

<!-- What problem does this PR solve? Keep it focused. -->

## Changes

- Describe the focused change.

## Verification

- [ ] `xcodegen generate`
- [ ] `ParqLensFixtures` generated fixtures
- [ ] `ParqLensCoreTests` passes
- [ ] Release bundle hygiene checked for user-visible packaging changes
- [ ] Quick Look scope remains Parquet, JSONL/NDJSON, DuckDB, and SQLite

## Screenshots or recordings

<!-- Remove private data, personal paths, and notifications. -->

## Checklist

- [ ] No generated fixtures, `dist/`, `build/`, or internal agent documents are committed.
- [ ] SQL identifiers and literals continue to go through QueryBuilder.
- [ ] DuckDB work remains off the main actor.
- [ ] Public content is in English.
- [ ] I ran the relevant tests and included the result.
