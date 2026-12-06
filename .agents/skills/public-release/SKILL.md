---
name: public-release
description: Checklist and release gates for a PickVia public release. Use ONLY when the user explicitly asks to prepare, bump, translate, package, or publish a public release.
---

# Public Release Checklist

Run this workflow only after the user explicitly asks for a public release. Daily development leaves versions, the other 79 app locales, READMEs, website translations, release notes, screenshots, and DMG packaging untouched.

## 1. Confirm Release Scope

- Confirm the target `CFBundleShortVersionString` (e.g. `1.6.0`), `CFBundleVersion` integer, and user-facing release highlights with the user.

## 2. Bump Version and Build

- Update `CFBundleShortVersionString` and `CFBundleVersion` in `Support/Info.plist`.

## 3. Complete All Localizations

- **80 App locales**: Translate every key present in `Localization/app/en.json` across all other 79 `Localization/app/*.json` catalogs, then regenerate `.strings` resources with `python3 scripts/generate-app-localizations.py --release`.
- **12 READMEs**: Update `Localization/readme/*.md` for user-visible changes and regenerate `README.md` + `docs/readme/` with `python3 scripts/localize-readmes.py`.
- **80 Website locales**: Update `Localization/website/templates/*.html` and all 80 `Localization/website/*.json` catalogs if needed, then regenerate `site/` with `python3 scripts/localize-website.py`.

## 4. Release Notes and Screenshots

- Update `CHANGELOG.md` and create or update `docs/releases/v<version>.md` (and `docs/releases/refocus-readiness.md` if applicable).
- If user-facing UI changed, refresh README/website screenshots via `ReadmeScreenshotCaptureTests` before finalizing docs.

## 5. Run Strict Release Gates

- Run `python3 scripts/check.py --release` (enforces `docs`, `swift`, `swift-e2e`, `localization` with strict 80-locale parity, `python-routing`, and `python-browser`).
- Build and verify the E2E app bundle:
  - `zsh scripts/build-e2e-app.sh`
  - `zsh scripts/smoke-test-e2e.sh`
  - `zsh scripts/browser-e2e/test-e2e-build-isolation.sh`
- Run native E2E drivers in fresh disposable fixture roots (`python3 scripts/routing-e2e/core_chooser.py`, `python3 scripts/routing-e2e/core_settings.py` across all 80 locales, and any drivers covering changes since the previous `v*` tag).
- Complete an independent `gpt-6-astra` (`xhigh`) review covering routing, persistence, or process-ownership changes since the previous `v*` tag.

## 6. Package, Sign, Verify, and Publish

- Build and verify the production app bundle:
  - `zsh scripts/build-app.sh`
  - `zsh scripts/smoke-test.sh`
- Package and verify the DMG:
  - `zsh scripts/package-dmg.sh` (calls `scripts/verify-dmg.sh`)
- Only with explicit user confirmation: submit/notarize/staple the DMG, create and push the `v<version>` tag, publish the GitHub Release, and update any public download links.
