# Installing ParqLens

ParqLens 1.0.0 is a universal macOS app for Apple Silicon and Intel Macs. It
requires macOS 14.0 or later.

## Download the release

Download these files from the GitHub release:

- `ParqLens-1.0.0.zip` — recommended app-only download.
- `ParqLens-1.0.0.dmg` — optional disk image.
- `checksums.txt` — SHA256 checksums.

Verify the download before opening it:

```bash
shasum -a 256 -c checksums.txt
```

## First launch on macOS 15 or later

ParqLens 1.0.0 is ad-hoc signed and not notarized. Gatekeeper will block the
first launch until you approve it. This is expected for an unsigned build.

1. Move `ParqLens.app` to `/Applications` (or `~/Applications`).
2. Open ParqLens once. macOS will show a security message.
3. Open **System Settings → Privacy & Security**.
4. Find the ParqLens message and choose **Open Anyway**.
5. Confirm the prompt and launch ParqLens again.

If you prefer an explicit command, remove the quarantine attribute yourself:

```bash
xattr -dr com.apple.quarantine /Applications/ParqLens.app
open /Applications/ParqLens.app
```

Do not disable Gatekeeper system-wide. Only run a build you downloaded from the
official release and verified against `checksums.txt`.

## Homebrew personal tap

ParqLens is available through a personal tap, not the official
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

Trust only this cask, not the whole tap, unless you intend to use other casks
from it.

The cask installs the app and links the embedded CLI as
`/opt/homebrew/bin/parqlens` (or the equivalent prefix on Intel Homebrew).

Homebrew downloads are quarantined. If the linked `parqlens` command is killed
by Gatekeeper, apply the documented quarantine removal to the app, or install
the CLI from **ParqLens → Install 'parqlens' Command Line Tool…** after opening
the app:

```bash
xattr -dr com.apple.quarantine /Applications/ParqLens.app
```

Uninstall:

```bash
brew uninstall --cask parqlens
```

The release is ad-hoc signed; the cask shows the Gatekeeper and Quick Look
caveats. Do not expect it to pass the official Homebrew notarization policy.

## Quick Look

Quick Look is scoped to formats macOS cannot preview natively:

- `.parquet`
- `.jsonl` / `.ndjson`
- `.duckdb`
- `.sqlite` / `.sqlite3` / `.db`

macOS continues to use its native plain-text/CSV preview for `.csv` and `.tsv`.
Under ad-hoc signing, macOS may show a one-time “unverified extension” prompt the
first time the ParqLens extension is used. Approve it once; subsequent previews
work normally. The extension runs sandboxed and is capped at 64 MB DuckDB memory
and one thread.

## Command line tool

The release app contains a standalone helper at:

```text
ParqLens.app/Contents/Helpers/parqlens
```

The app menu includes **Install 'parqlens' Command Line Tool…** and an uninstall
action. The Homebrew cask also links `parqlens` into the Homebrew prefix.

```bash
parqlens path/to/data.parquet
cat data.jsonl | parqlens
parqlens --help
parqlens --version
```

## Uninstall

If you installed with Homebrew:

```bash
brew uninstall --cask parqlens
```

If you installed manually, remove the app and any CLI link:

```bash
rm -rf /Applications/ParqLens.app
rm -f /opt/homebrew/bin/parqlens /usr/local/bin/parqlens
```

## Troubleshooting

### “ParqLens is damaged” or cannot be opened

Verify the checksum, then use the macOS 15+ **Open Anyway** flow above. If the
release is still blocked, explicitly remove quarantine from the installed app.

### Quick Look does not appear

- Confirm ParqLens is in `/Applications` or `~/Applications`.
- Open ParqLens once.
- Verify `pluginkit -m -v -p com.apple.quicklook.preview | grep parqlens` shows
  a `+` entry.
- Approve the one-time unverified-extension prompt.
- CSV and TSV intentionally use macOS's native preview.

### CLI is not found

Reinstall it from the ParqLens application menu, or use the cask. If Homebrew is
installed in a nonstandard prefix, the cask links into that prefix.
