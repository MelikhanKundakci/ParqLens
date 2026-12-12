# Releasing ParqLens

ParqLens 1.0.0 uses a simple local-tag release process. The project does not
currently use an Apple Developer account, Developer ID certificate, or
notarization.

## Version source

`MARKETING_VERSION` in `project.yml` is the single source of truth:

- App `CFBundleShortVersionString`
- `ParqLensCore.framework` version
- Quick Look extension version
- Embedded `parqlens` Info.plist section

Do not hardcode release versions in Swift source. The convenience readers use
bundle values, and tests inject a bundle where necessary.

## Before tagging

```bash
xcodegen generate

# Build the app and run the full test suite
xcodebuild -project ParqLens.xcodeproj \
  -scheme ParqLensCoreTests \
  -configuration Debug \
  -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO \
  test

# Build a universal, ad-hoc-signed release and generate dist/
UNIVERSAL=1 VERSION=1.0.0 ./scripts/package-release.sh
```

The packaging script:

- builds `arm64` + `x86_64`;
- signs `ParqLensCore.framework`, the embedded CLI, the Quick Look extension, and
  the app inside-out;
- does not enable Hardened Runtime;
- verifies versions, bundle hygiene, and the standalone CLI;
- writes `dist/ParqLens-<version>.zip`, `.dmg`, and `checksums.txt`.

## Tag and release

After the repository is created and CI is green:

```bash
git tag v1.0.0
git push origin v1.0.0
```

The `Release` GitHub Actions workflow runs on `v*` tags. It rebuilds and tests the
project, runs the packaging script with `UNIVERSAL=1`, and uploads:

- `ParqLens-1.0.0.zip`
- `ParqLens-1.0.0.dmg`
- `checksums.txt`

No notarization or stapling step exists, because the build has no Developer ID.

## Update the Homebrew tap

After the GitHub release assets exist, update the separate
`MelikhanKundakci/homebrew-tap` repository:

```bash
./scripts/update-cask.sh 1.0.0
```

This reads `dist/checksums.txt` and writes the staged local tap at
`homebrew-tap/Casks/parqlens.rb` (ignored by the main repository). Copy that file
to the tap repository and commit it there. The cask:

- points at the GitHub release ZIP;
- installs the app;
- links `ParqLens.app/Contents/Helpers/parqlens` as a Homebrew binary;
- includes `zap trash:` cleanup and explicit Gatekeeper caveats;
- does not impose an architecture dependency, because the build is universal;
- is documented as a personal tap, not an official Homebrew cask.

## Post-release verification

1. Download the ZIP fresh.
2. Verify `checksums.txt`.
3. Launch once and complete the macOS 15+ **Open Anyway** flow.
4. Confirm `parqlens --version` reports the tag version.
5. Confirm Quick Look works for Parquet, JSONL/NDJSON, SQLite, and DuckDB.
6. Confirm CSV/TSV still use native macOS previews.
7. Run `brew install --cask melikhankundakci/tap/parqlens` from a machine with the
   tap available, then verify `brew uninstall --cask parqlens` removes the binary
   link.
