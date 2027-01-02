---
name: public-release
description: Checklist and release gates for a PickVia public release. Use ONLY when the user explicitly asks to prepare, bump, translate, package, or publish a public release.
---

# Public Release Checklist

Run this workflow only after the user explicitly asks for a public release. Daily development leaves versions, the other 11 app locales, READMEs, website translations, release notes, screenshots, and DMG packaging untouched.

## Pause on findings

If review, testing, or release preparation reveals a new issue at any severity, pause before fixing it or starting another release step. Tell the user what was found, its impact, what has already run, and whether anything is still in flight. Ask whether to fix it, defer it, or stop. Wait for the user's decision. An earlier decision covers the same finding. After a fix, rerun the affected checks and rebuild any outdated artifacts before proceeding. Never publish with a failed required check.

## Write concise release notes

Lead with what feels easier, clearer or more reliable for the user. For a small update, aim for one or two short bullets and a one-sentence website summary. Group related changes by benefit. Leave button names, step-by-step instructions and implementation details to the guide. Include specific actions when users must do something after updating.

## Require final changelog approval

Before packaging, signing release notes, pushing release commits or tags, or publishing, show the user the exact final changelog entry for this version in chat. Include the full text of any different GitHub Release, Sparkle, or website copy. Show identical text once and identify where it will appear. Ask for explicit approval of this wording and wait. Approval of the version, highlights, or release itself does not approve the wording.

Use the approved text across all release channels. If the wording changes, show the revised text and wait for approval again before proceeding. Regenerate and re-sign affected artifacts. Before publication, compare the final notes with the approved copy. Reuse approval for unchanged text on retries.

## 1. Confirm Release Scope

- Confirm the target `CFBundleShortVersionString` (e.g. `2.1.0`), `CFBundleVersion` integer, and user-facing release highlights with the user.

## 2. Bump Version, Build, and Download Links

- Update `CFBundleShortVersionString` and `CFBundleVersion` in `Support/Info.plist`.
- Match the homepage JSON-LD `softwareVersion` to the app version. Add the new entry first in the website changelog template and all 12 catalogs. Keep each changelog entry's tag and DMG links pinned to its own version.
- Keep the homepage buttons, JSON-LD download and install URLs and both download links in each README on the permanent `latest_dmg_url` in `release.toml`. Use version-free labels and the filename `PickVia.dmg`.

## 3. Complete All Localizations

- **Transcreate for native naturalness (do not translate literally)**:
  - Write app UI strings, website headlines, feature cards, CTAs, and README prose so each of the 12 locales reads like native macOS software copy in that language, rather than a word-for-word English calque.
  - Place `<br />` and `<em>` breaks where each language naturally pauses (match required HTML tag counts, not English word order).
  - Avoid API/engineering jargon in user-facing copy (do not literally translate phrases like "file handler", "configured file", "registered mail app", or "browser-level private window", and avoid unnatural loanwords/mistranslations such as Russian `выборщик` or Japanese `チューザー`).
  - Keep product terminology strictly consistent across App, Website, and README within each locale (for example, `zh-Hans` uses `个人资料` and `zh-Hant` uses `設定檔`, matching macOS and `Localization/app/`).
  - Lead with user value, not distribution plumbing: keep signing/notarization, helper process names, and Sparkle/Ed25519/`appcast.xml` details in Privacy or technical sections rather than hero copy or feature headlines.
- **12 App locales**: Localize every key present in `Localization/app/en.json` across all other 11 `Localization/app/*.json` catalogs, then regenerate `.strings` resources with `python3 scripts/l10n.py generate --release`.
- **12 READMEs**: Update `Localization/readme/*.md` for user-visible changes and regenerate `README.md` + `docs/readme/` with `python3 scripts/localize-readmes.py`.
- **12 Website locales**: Update `Localization/website/templates/*.html` and all 12 `Localization/website/*.json` catalogs if needed, then regenerate `site/` with `python3 scripts/localize-website.py`.

## 4. Release Notes and Screenshots

- Update `CHANGELOG.md` and create or update `docs/releases/v<version>.md` before packaging. Pass that file to the package command for Sparkle's inline notes.
- If user-facing UI changed, refresh all 12-locale Light Mode active-focus screenshots via `PICKVIA_CAPTURE_README_SCREENSHOTS=1 PICKVIA_SCREENSHOT_LOCALES=all` (`ReadmeScreenshotCaptureTests`), encode them as WebP under `site/assets/screenshots/<locale>/`, and inspect representative captures (including RTL `ar`) at 1:1 resolution before committing.
- Obtain final changelog approval as described above for the new entry in `CHANGELOG.md`, `docs/releases/v<version>.md`, and the localized website summaries.

## 5. Run Strict Release Gates

- Run `python3 scripts/check.py --release` (enforces `docs`, `swift`, `swift-e2e`, `localization` with strict 12-locale parity, and `python-routing`).
- Build and verify the E2E app bundle:
  - `zsh scripts/build-app.sh --e2e`
  - `zsh scripts/smoke-test.sh --e2e`
  - `zsh scripts/test-e2e-build-isolation.sh`
- Run native E2E drivers in fresh disposable fixture roots (`python3 scripts/routing-e2e/core_chooser.py`, `python3 scripts/routing-e2e/core_settings.py` across all 12 locales, and any drivers covering changes since the previous `v*` tag).
- Complete an independent `gpt-6.3-astra` (`xhigh`) review covering routing, persistence, or process-ownership changes since the previous `v*` tag.

## 6. Package, Sign, Notarize, and Publish

- Keep Developer ID keys, App Store Connect API / `notarytool` credentials, Sparkle Ed25519 private keys, and `.signing-identity` strictly local (never commit secrets).
- Run the config-driven local release pipeline defined by `release.toml`:
  - Run `python3 scripts/release-local.py package --notes-file "docs/releases/v${version}.md"` with `version` set to the numeric version. It builds and smoke-tests the app, verifies Developer ID and Sparkle settings, notarizes and staples the app and DMG, then copies the finished DMG to `dist/PickVia.dmg`. It signs the versioned ZIP and `dist/appcast.xml` with the Sparkle key in Keychain.
  - In `dist`, compare `PickVia.dmg` with `PickVia-v${version}.dmg` using `cmp`. Check all three matching checksum files with `shasum -a 256 -c`.
- Only with explicit user confirmation, publish in safe order so `appcast.xml` never points to a missing download:
  1. Push the release commit and annotated `v<version>` tag. Attach `PickVia-v<version>.dmg`, `PickVia.dmg`, `PickVia-v<version>.zip` and their three `.sha256` files to the draft release. Confirm all six assets are uploaded before publishing as Latest.
  2. Verify every tagged asset URL returns HTTP 302. Follow the permanent URL anonymously and compare the downloaded installer with the final versioned DMG before deploying the feed.
  3. Copy the signed `dist/appcast.xml` to `site/appcast.xml`, commit and push to main and dev. Verify the Pages deploy, documentation and localization workflows. Run `python3 scripts/release-local.py verify-published` to check the six assets, Latest redirect, installer bytes, checksum, live feed and Sparkle signatures. Check all 12 live homepages, READMEs and changelogs.
