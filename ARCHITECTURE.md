# PickVia Architecture

PickVia is a macOS 14+ app that routes web links, `mailto:` links and files to
the application, Profile or Private mode a rule or the user selects. This page
records durable module boundaries and deliberate design choices; owning code and
tests remain the source of truth for implementation details.

## Module split

- `Sources/PickViaCore` (`PickViaCore` library): discovery, configuration and
  policy persistence, routing evaluation and queueing, localization runtime,
  and launch planning/adapters.
- `Sources/PickViaRuntime` (`PickViaRuntime` library): pure AppKit/Foundation
  application runtime (`AppDelegate`, `AppModel`, `StatusBarController`,
  `SettingsProcessCoordinator`, AppKit chooser and permission coordination,
  system services, and non-UI E2E harness support), with zero SwiftUI linkage.
- `Sources/PickVia` (`PickVia` executable): resident menu-bar and link-routing
  entry point (`PickViaMain`, `AppIntents` in `PickViaIntents.swift`) backed
  by `PickViaCore` and `PickViaRuntime` with no `SwiftUI.framework` dependency.
- `Sources/PickViaSettingsUI` (`PickViaSettingsUI` library): SwiftUI settings,
  welcome onboarding, permission guide panels, view modifiers, UI-driven E2E drivers, and the
  `SettingsHelperRunner` coordinator.
- `Sources/PickViaSettings` (`PickViaSettings` executable): on-demand sibling
  binary inside `Contents/MacOS/PickViaSettings` launched by
  `SettingsProcessCoordinator` over stdin/stdout JSON-line IPC for Settings
  and Welcome windows and exited on window close.

## Load-bearing boundaries

1. **Request identity and explicit recovery.** Incoming invocations are validated,
   matched against ordered routing rules (`Ask` or `Open`), and queued by request
   ID. The chooser binds to one presentation identity so asynchronous completions
   cannot dispatch a replaced request. Cancelling advances the queue without
   delivery. When a launch or delivery result is uncertain, PickVia explains the
   ambiguity and keeps the request for an explicit user choice rather than
   silently retrying or substituting another destination.
2. **Persisted identity vs transient runtime state.** Saved target IDs, order and
   enabled flags stay stable across rescans while runtime availability and
   mutable metadata update separately. Firefox targets persist opaque directory
   hashes and display names rather than transient launch paths. Published
   configurations (GitHub Releases `v*` tags) keep upgrade readers; unreleased
   formats do not get compatibility shims. Unavailable legacy targets (such as
   legacy Safari Private entries) remain `.unavailable` until the user explicitly
   replaces them.
3. **Persistence split.** Target/application configuration (`ConfigStore`),
   web/mail/file routing rules (`RoutingPolicyStore`), and general UI/language
   preferences (`GeneralPreferences`) are stored separately rather than coupled
   into one blob.
4. **DuckDuckGo managed Private ownership.** Managed Private sessions run in
   disposable directories owned by PickVia (`DuckDuckGoProcessCoordinator`,
   `DuckDuckGoManagedStateStore`). Process reuse, restart cleanup and
   ordinary-mode PID exclusion match recorded process identity against live
   running applications and never remove unowned user state.
5. **Production vs E2E isolation.** Native E2E hooks compile only under
   `-DPICKVIA_E2E_AUTOMATION` into `build-e2e/PickVia E2E.app`
   (`dev.bozhenpeng.PickVia.E2E`). Production builds (`build/PickVia.app`) must
   contain zero E2E types, environment keys or automation markers, verified by
   `scripts/test-e2e-build-isolation.sh`.

## Deliberate non-goals

- **No silent fallback or auto-retry** on ambiguous delivery, missing profiles or
  unsupported private modes.
- **No Safari Private or Safari Web App UI automation.** Ordinary Safari
  opening and opt-in Safari Profile routing remain supported; legacy Safari
  Private entries stay `.unavailable`.
- **No inferred delivery proof.** Unit tests and launch exit codes do not prove
  that a target app received the intended URL or file; native UI and delivery
  changes require receiver receipts via `scripts/routing-e2e/`.
