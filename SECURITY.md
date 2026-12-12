# Security Policy

## Supported versions

ParqLens 1.0.x is the supported release line. Older development snapshots are
not maintained.

## Reporting a vulnerability

Please do not open a public issue for a suspected vulnerability. Report it
privately through GitHub's security advisory flow once the repository is public,
or contact the maintainer through the public GitHub profile.

Include:

- A description of the issue and its impact.
- The exact ParqLens version and macOS version.
- Reproduction steps or a minimal fixture, if safe to share.
- Any relevant logs or crash reports with secrets removed.

## Unsigned build notice

ParqLens 1.0.0 is ad-hoc signed and not notarized. macOS Gatekeeper will warn on
first launch. The documented installation flow is:

1. Open ParqLens once.
2. Open **System Settings → Privacy & Security** and choose **Open Anyway** for
   ParqLens.
3. Alternatively, explicitly remove quarantine for the installed app:

   ```bash
   xattr -dr com.apple.quarantine /Applications/ParqLens.app
   ```

Do not disable Gatekeeper globally. Verify release checksums from the GitHub
release before launching.

## Secrets and data

- ParqLens reads local files and does not upload data by default.
- SQL Scratchpad and export operations are local.
- Do not include private datasets, credentials, or personal file paths in issues,
  pull requests, screenshots, or fixtures.
- CI runs without secrets and uses generated fixtures only.
