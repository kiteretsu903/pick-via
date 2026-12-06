# Release preparation

This is an unreleased development build. The latest public download remains
v1.5.1. The local candidate is version 1.6.0, build 8; it is not a published release. A development build, a signed local app and a notarized public download
are separate artifacts; do not update the public download links until a new
release is actually available.

The user chose to finish the local implementation, package and verification first.
Developer ID provisioning, notarization and public distribution are deferred.

## Retained product scope

- HTTP/HTTPS browser and discovered-Profile selection, supported Private modes,
  including DuckDuckGo’s managed disposable environment.
- Installed mail applications and the built-in Gmail, Outlook-family and
  Fastmail URL templates. Native receiver checks passed; authenticated provider
  draft-field acceptance remains a public-support gate.
- Ordered domain/path/source-app/modifier exceptions, Ask/Open actions and one
  local preview that does not dispatch or fetch a URL.
- File-extension/content-type choosers with app visibility, order, keys,
  Ask/default behavior, original-file delivery and cancellation.
- Basic language, login, menu-bar, density, accessibility and manual-update
  controls, plus explicit URL/clipboard and ordinary webpage Handoff entry points.

Safari ordinary opening remains; Safari Profile/Private and Safari Web App automation is removed. Old published Safari Profile targets remain `.unavailable` until the user explicitly chooses ordinary Safari.

## Optional Liquid Glass appearance

On macOS 26 or later, the next version enables Liquid Glass by default for the
chooser, settings, sheets and setup windows. General → Behavior → Use Liquid
Glass switches immediately to classic materials and bordered buttons. macOS
14–15 keep the classic appearance and hide this setting. The native menu-bar
menu is unchanged. The minimum system version remains macOS 14.

The new setting is translated into all 80 app locales. Translations are
AI-authored and self-reviewed; no native-speaker review is claimed.

Verification on 2026-12-05: `python3 scripts/check.py` (`docs`, `swift`, `swift-e2e`, `localization`), `scripts/build-e2e-app.sh` (with `-warnings-as-errors`), `scripts/routing-e2e/core_chooser.py`, and `scripts/routing-e2e/core_settings.py` (80 locales) all passed on macOS 27.2.1 (Apple Silicon). Native macOS 14–15 runtime behavior and interactive visual inspection of Liquid Glass toggle transitions remain to be verified by the user.

## Local checks

Run on the final candidate, after all removal and integration fixes:

```zsh
swift test --disable-sandbox
scripts/build-e2e-app.sh
scripts/smoke-test-e2e.sh
python3 scripts/generate-app-localizations.py --check
python3 scripts/localize-website.py --check
python3 scripts/test_localize_website.py
```

Use disposable receivers, profiles and application-support roots for native
web/mail/file receipts, explicit cancellation, request ordering, Profile and
Private cold/warm/reopen behavior, DuckDuckGo isolation/cleanup/restart recovery,
and GitHub-released configuration upgrades. A unit test or a launched process is
not evidence that a receiving app got the intended payload.

Inspect representative long translations, RTL layouts, keyboard focus and
VoiceOver labels in the actual app. The declared minimum is macOS 14 on Apple
Silicon; testing only the current macOS version does not verify that minimum.
README and site screenshots were refreshed from the current native views with
synthetic fixtures on 2026-12-02. They show the English interface.

The local final source passed the complete normal suite (420 XCTest cases,
one opt-in capture skip, and 365 Swift Testing cases) and the E2E-compiled
non-localization scope (502 XCTest cases, the same skip, and 365 Swift Testing
cases). Both builds and bundle/launch smoke checks passed on macOS 27.2.1
(26B131), Apple Silicon. The bare E2E unit host does not embed language resources;
the normal suite and the localized native fixture cover those separately.

Fresh native chooser verification passed six exact web/mail/file deliveries,
two original-file byte checks, two zero-delivery cancellations and restart
persistence. Native Settings exercised all 80 language selections and restored
the original preference; representative German, Arabic and Traditional Chinese
captures were inspected. Welcome controls passed denied/accepted and already-owned
scenarios using isolated simulated handlers, without changing OS defaults.

Chrome named-Profile/Private first, warm and reopen checks passed after ordinary
controls. Firefox ordinary and Private cold/warm/reopen checks passed. DuckDuckGo's
real Core helper passed exact receipt, cookie-isolation, managed reuse, owner
restart and full cleanup checks using a staged signed vendor copy; natural app
discovery and complete application integration for that temporary copy remain
unverified. A supplemental truly cold Chrome temporary-copy cell failed with a
launch error and no receipt; the cause is undetermined and the cell is not counted
as passed. The 2026-12-02 implementation record in git history captures exact roots,
evidence and scope. No fallback was added for either test setup.

## Signing and packaging

The repository uses `scripts/build-app.sh` and `scripts/package-dmg.sh`.
`create-dmg`, the app icon and the DMG background were present at inspection.
The build currently targets the host architecture; it is not a universal-binary
claim. Retain only the app’s actual URL/document declarations and remaining
App Intents in the production and E2E smoke checks.

`build-app.sh` enables hardened runtime and requests Apple’s secure timestamp
for certificate-based signatures, including local Apple Development builds.
Signing fails if the timestamp service cannot be reached; it does not silently
produce an untimestamped certificate build. An explicitly selected `-` identity
still produces an ad-hoc local build. The script verifies the completed app’s
signature. Hardened runtime and a Developer ID signature with a secure timestamp
are required for the intended public notarization path. See Apple’s
[notarization requirements](https://developer.apple.com/documentation/security/resolving-common-notarization-issues).

`package-dmg.sh` uses `ditto` to stage the app and then runs
`verify-dmg.sh`. Verification checks the image, mounts it read-only, compares the
entire included app with the source, checks its executable and signature,
unmounts it, and writes and checks `<image>.sha256`. The checksum contains only
the image’s basename so it can be checked from its download directory. The
helper may also be rerun after signing or stapling changes the DMG bytes:

```zsh
zsh scripts/verify-dmg.sh build/PickVia.app dist/PickVia-v1.6.0.dmg
```

The final local app was built with the Apple Development identity, hardened
runtime, secure timestamp and required DuckDuckGo Automation entitlement. Strict
signature and production bundle checks passed. This remains a local Development
artifact, not a Developer ID or notarized public download.

The final `dist/PickVia-v1.6.0.dmg` was regenerated from `build/PickVia.app` and
passed image integrity, read-only mounted-app equality, strict app signature and
checksum verification. Its size is 6,091,902 bytes and SHA-256 is
`676d64ce66a5e8fefea5e0b4db91c3e14efdb139ed0b5266c2c8192361468633`.
The matching basename-only `.dmg.sha256` sidecar is beside it. The local candidate was installed on the owner’s Mac. Clean downloaded-install
acceptance, notarization, website deployment and public release remain separate
steps.

On 2026-12-02, `security find-identity -v -p codesigning` outside the execution
sandbox reported one usable Apple Development identity and no Developer ID
Application identity. The sandboxed query reported zero, so the outside result
was used. No private key or credential value was read or recorded.

`notarytool` 1.1.4 is installed. No notarization command, keychain-profile name or
notarization credentials were configured in the repository or task environment.
Stored Keychain passwords were not enumerated or read. A usable notarization
profile therefore remains unverified. The manual commands below describe the
future credential-dependent step; they have not been executed or submitted to
Apple.

The public distribution gate still requires:

1. A Developer ID Application certificate with its usable private key.
2. A configured, authorized notarization credential/profile.
3. A hardened-runtime release signed with that Developer ID identity and a
   secure timestamp, followed by strict signature verification.
4. Submission of the exact app archive or DMG to Apple, acceptance, ticket
   stapling and validation, then Gatekeeper assessment of the final artifact.
5. DMG integrity verification, a mounted-app comparison, a checksum sidecar and
   a clean download/install test with quarantine intact.

Apple Development and ad-hoc builds can be used for local checks. Their
Gatekeeper result is not a substitute for the public distribution gate. Removing
quarantine is not an installation step or an acceptance test.

### Manual public notarization commands

After a Developer ID identity and a usable Keychain profile are configured,
build and package the final app using that identity. Keep the existing local
Development fingerprint separate. The following identity and profile names are
placeholders, not credentials present on this Mac:

```zsh
export PICKVIA_SIGNING_IDENTITY='Developer ID Application: Your Name (TEAMID)'
scripts/build-app.sh
scripts/smoke-test.sh
scripts/package-dmg.sh
candidate='dist/PickVia-v1.6.0.dmg'
codesign --force --timestamp --sign "$PICKVIA_SIGNING_IDENTITY" \
  --identifier dev.bozhenpeng.PickVia.diskimage "$candidate"
xcrun notarytool submit "$candidate" --keychain-profile '<configured-profile>' \
  --wait --output-format json
```

Check for `Accepted`, record the actual submission ID and retrieve its log even
when submission succeeds. Then staple and validate the final disk image:

```zsh
xcrun notarytool log '<accepted-submission-id>' \
  --keychain-profile '<configured-profile>' dist/PickVia-v1.6.0-notary-log.json
xcrun stapler staple "$candidate"
xcrun stapler validate "$candidate"
codesign --verify --strict "$candidate"
spctl --assess --type open --context context:primary-signature --verbose=2 "$candidate"
zsh scripts/verify-dmg.sh build/PickVia.app "$candidate"
```

The last verification refreshes the checksum after signing and stapling. Do not
publish the earlier, pre-stapling checksum. Apple processes the app nested in a
submitted disk image, so this workflow submits the final container once rather
than building a separate upload system. See Apple’s
[packaging workflow](https://developer.apple.com/documentation/xcode/packaging-mac-software-for-distribution)
and [custom notarization workflow](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow).

## Public release and website

Keep README, the support table, privacy text and release notes aligned with the
final verified behavior. Preserve old changelog entries as historical release
facts. New development content must not claim that v1.5.1 acquired new features.

Website sources are `Localization/website/templates/` and its 80 locale
catalogs; `scripts/localize-website.py` generates `site/` and its sitemap.
The GitHub Pages workflow publishes changes pushed to `main` under `site/` and
the related source paths. Local generation and preview do not deploy the site.
Prepare the final package, notes, checksums and site locally before any release
or publication approval. Download/install, minimum-system and small-user-group
usability checks remain explicit evidence items rather than assumed results.

## Documentation verification on 2026-12-02

The website generator verified 80 complete locale catalogs with 158 keys each and
generated 320 locale pages. Its five focused tests and JavaScript syntax check
passed. No website was deployed.

A real headless Chrome instance used a separate temporary profile and a loopback
static server. It checked English at 1280×900 and Arabic, German, Burmese and
Simplified Chinese at 390×844: no horizontal overflow, functioning download-dialog
open/close, no quarantine command, and the next-version/public-v1.5.1 distinction.
Language switching preserved query and fragment while localStorage access was
blocked. No uncaught JavaScript exception was observed. Representative Arabic
and German captures were inspected. These are browser-rendering/interaction
results, not native-app layout results.

The first temporary server attempt failed while handling a missing favicon after
sending response headers. The server was corrected and the checks rerun; that
harness failure was not counted as a passing website result. Logs, the temporary
CDP test script and captures are retained in the local implementation-evidence
artifact directory.

Website notice translations were AI-authored and self-reviewed, reusing the
existing app catalogs for the DuckDuckGo Private label. No native-speaker review
is claimed. Technical planning and release records are in English.
