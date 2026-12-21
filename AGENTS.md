# PickVia

macOS app that routes web links, mailto links and files to the app, Profile or
Private mode a rule or the user selects.

- Deliver the original payload (URL, query, fragment, mailto fields, file)
  unchanged to exactly the selected destination. When a delivery result is
  uncertain, require an explicit user choice instead of silently retrying or
  substituting another destination.
- Validate once at trust boundaries (external URLs/files, disk decoding, live
  OS/AppKit/AX state, public `PickViaCore` APIs, and DuckDuckGo ownership). Do
  not add redundant internal guards, post-dispatch re-checks that can turn a
  delivered link into a failure, impossible-state fallbacks, or dead parameters,
  error cases and helpers with no production callers.
- Keep upgrade paths only for formats a published release wrote (`v*` tags;
  `git show <tag>:<path>` shows its writer) and name that release version beside
  the code. Change unreleased formats directly, without compatibility shims;
  external input validation and current-version recovery do not justify keeping
  shims for our own unreleased formats.
- Tests and drivers use disposable support roots, browser profiles and receiver
  apps; cleanup removes only state PickVia created. Keep tests that catch
  distinct behavioral regressions or realistic failures; compiling, matching
  source symbols, or preserving test count is not a reason to keep a test.
  Retire superseded or implementation-mirroring tests when behavior changes. A
  launched process is not proof of delivery; verify native UI/delivery changes
  with receiver receipts via `scripts/routing-e2e/` (`--help` lists each driver).
- `python3 scripts/check.py` runs the checks your change needs and names any
  review or native evidence it calls for. For substantive product-code changes,
  implementing agents must run an independent read-only P0-P3 diff review (skip
  if already reviewing): use codex-reviewer Track 1 (gpt-6.3-astra, xhigh, no
  --prompt/--adversarial) when installed; inside Codex, spawn an unforked
  read-only subagent (gpt-6.3-astra, xhigh if configurable) instead of calling
  codex CLI. Auto-fix only verified P0/P1 bugs/regressions, cap at 2 rounds
  (re-check only after P0/P1 fixes), and report P2/P3 without looping. Note what
  you ran and skipped.
- Keep technical docs minimal and in English: put enforceable rules in tests,
  lints or `scripts/check.py`, keep local invariants in code comments next to
  their owner, update [ARCHITECTURE.md](ARCHITECTURE.md) only when a top-level
  boundary changes, and turn recurring failures into tests or lints instead of
  adding standalone wiki or archive Markdown.
- Daily development vs. public release: during normal development, leave
  `Support/Info.plist` version/build, the other 79 app locales,
  `Localization/readme/`, `Localization/website/`, `site/`, `CHANGELOG.md`,
  `docs/releases/`, screenshots, and DMG packaging untouched; add new UI strings
  only to `Localization/app/en.json` and run
  `python3 scripts/generate-app-localizations.py` (`L10n` falls back to English
  at runtime). Only when the user explicitly asks for a public release, follow
  [.agents/skills/public-release/SKILL.md](.agents/skills/public-release/SKILL.md)
  and run `python3 scripts/check.py --release`.
