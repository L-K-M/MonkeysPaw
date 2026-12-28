# Working on Monkey's Paw

Monkey's Paw is a prompt repository for macOS, Linux, and Android, with an
optional self-hosted sync server. [PLAN.md](PLAN.md) is the specification and
design record; read its index, then the sections relevant to your task.

## Layout (§4.4)

- `Package.swift`, `Sources/MonkeysPawCore/`, and
  `Tests/MonkeysPawCoreTests/`: the shared Swift module, Foundation + Yams
  only. Core contains Domain, Ports, Services, Presentation, Assistant,
  Sync, and SyncAPI; Platform holds portable logging and identity.
- `Sources/CGtk/`, `Sources/MonkeysPawLinux/`, and `Sources/monkeyspaw/`:
  the Linux shim, drivers, app, and entry point, added in M0b.
- `MonkeysPaw.xcodeproj`, `MonkeysPaw/`, and `MonkeysPawTests/`: the native
  macOS app and drivers, added in M0c. `MonkeysPaw/Common/` holds the
  platform drivers. Xcode links the local package product `MonkeysPawCore`.
- `server/`: a separate SwiftPM package depending on Core. Its library
  lives in `Sources/MonkeysPawServer/`, CLI in
  `Sources/monkeyspaw-server/`, and tests in `Tests/MonkeysPawServerTests/`.
  Server layers are Routes → Services → Repositories; database migrations
  and admin commands arrive in M5.
- `android/`: a Gradle root with a pure Kotlin/JVM `:core` and a Compose
  `:app`. `spec/fixtures/` and `spec/schema/` will keep the Swift and Kotlin
  implementations aligned as the port grows.
- `docs/plan/`: the specification. `docs/platform/`: owner-run checklists.
  Packaging, deployment, seeds, and release scripts follow their milestones.

M0a supplies Core foundations, the server health route and CI. M0b adds the
Linux GTK skeleton. The macOS app starts in M0c; delivery plumbing starts in M1.

## Build and test

Linux uses Swift 6.4; macOS uses Xcode 26.x. Core's tools-version 5.9 keeps
Swift 5 language mode; the server's tools-version 6.0 selects Swift 6 mode
(D15). Commit the root and server `Package.resolved` files. The Xcode-side
`MonkeysPaw.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved`
cannot be generated on this Linux host; commit it after the first macOS resolve.

Run these commands from the repository root:

| Task | Command |
|---|---|
| Build every artifact this host can produce | `scripts/build.sh [--no-open]` |
| Build macOS dmg, zip and checksums | `scripts/build.sh mac [--no-open]` |
| Build Linux deb and checksum | `scripts/build.sh deb` (set `SWIFT` on the Paseo host) |
| Build Flatpak and checksum, building the deb once | `scripts/build.sh flatpak` (x86_64 Linux, Flatpak/flatpak-builder, GNOME Platform/SDK 50) |
| Repack a built deb as an rpm (needs `dpkg-deb` and `rpmbuild`) | `scripts/build-rpm.sh dist/monkeyspaw_<version>_amd64.deb` |
| Install an rpm on clean Fedora and openSUSE containers (needs Docker) | `scripts/test-rpm.sh <rpm> monkeyspaw --version` |
| Build, then install what was built (app, deb or Flatpak, APK via adb) | `scripts/build.sh [targets] --install` |
| Use the app-only shared build engine | `scripts/build.sh app [lkm-build flags]` |
| Build macOS app | `xcodebuild -project MonkeysPaw.xcodeproj -scheme MonkeysPaw -configuration Debug -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build` |
| Test macOS app | `xcodebuild -project MonkeysPaw.xcodeproj -scheme MonkeysPaw -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO clean test` |
| Package universal macOS dmg and zip (requires Xcode; without create-dmg, the dmg has no window layout) | `scripts/package-macos.sh [version [build-number]]` |
| Validate Xcode object IDs without Xcode | `python3 scripts/check-pbxproj.py` |
| Build Core without GTK | `swift build --target MonkeysPawCore` |
| Build Linux app | `swift build --product monkeyspaw` |
| Build Linux deb (Ubuntu 24.04) | `packaging/build-deb.sh 0.1.0` (or omit the version with `GITHUB_REF_NAME` set) |
| Test Core and Linux app | `swift test` |
| Test portal transport on a required private bus (no display) | `dbus-run-session -- env MONKEYSPAW_REQUIRE_PORTAL_BUS=1 swift test --filter LinuxPortalTransportTests` |
| Test Core and the Linux app with a required display and private bus (requires the `dbus` and `xvfb` packages CI installs) | `dbus-run-session -- xvfb-run -a env MONKEYSPAW_REQUIRE_DISPLAY=1 MONKEYSPAW_REQUIRE_PORTAL_BUS=1 GSETTINGS_BACKEND=memory GTK_A11Y=none GSK_RENDERER=cairo swift test` (matches CI; a module-wide `--filter` expands to every test name in one argument and fails on Linux once it passes 128 KiB) |
| Validate Linux desktop entry | `desktop-file-validate packaging/linux/ch.lkmc.monkeyspaw.desktop` |
| Test Android Core on the JVM | `android/gradlew -p android :core:test` |
| Test Android app logic on the JVM | `android/gradlew -p android testDebugUnitTest` |
| Build native Android file-store regression APKs | `android/gradlew -p android :app:assembleDebug :app:assembleDebugAndroidTest` (execution: `docs/platform/android.md#native-file-store-regression`) |
| Run the Android CI gate and build both APKs | `android/gradlew -p android :core:test testDebugUnitTest lintDebug assembleDebug assembleRelease` |
| Build server | `swift build --package-path server` |
| Test server | `swift test --package-path server` |
| Run server | `swift run --package-path server monkeyspaw-server serve` |
| Check server health | `swift run --package-path server monkeyspaw-server healthcheck` |
| Build versioned local server image | `scripts/build.sh server-image` (Docker, git, reachable Linux Docker engine on Linux or macOS) |

The default build skips unavailable targets; named unavailable targets fail.
File artifacts stay in `dist/`. The server image stays in the active Docker
engine's image store as `monkeyspaw-server:<committed-version>`, printed in the
Summary. Its `VERSION`, `REVISION` and `CREATED` args match release metadata:
committed version, HEAD SHA and HEAD's `%cI` commit timestamp. The release
workflow builds and smoke-tests both native image architectures without
pushing images; registry distribution is not provided yet (owner decision
2026-10-19).

On the Paseo implementation host, use `/home/paseo/.local/bin/swift64`
instead of `swift` for every build/test command. This wrapper supplies
Swift 6.4 and the host's userland sysroot. Docker is unavailable there; the
image job in CI builds and exercises the container.

Android uses the checked-in Gradle wrapper and JDK 17 in CI. JDK 21 can run
the local build; both modules target Java/Kotlin 17 without downloading a
toolchain. Set `ANDROID_HOME` to your SDK or use ignored
`android/local.properties`; install `platforms;android-37.1` and
`build-tools;36.0.0`. On this host the SDK is `/home/paseo/Android/Sdk` and
the JDK is `/opt/java/openjdk`. From `android/`, the gate is
`./gradlew :core:test testDebugUnitTest lintDebug assembleDebug assembleRelease`.
This host's Google Maven HTTP/1.1 connection times out. Set
`MONKEYSPAW_GOOGLE_MAVEN_URL=https://redirector.gvt1.com/edgedl/android/maven2/`
to use Google's CDN locally; CI uses the default Google Maven endpoint.
Both APKs use the committed public signer described in
[the signing ADR](docs/decisions/0001-android-zero-secret-signing.md).

The lifecycle test skips without a display unless `MONKEYSPAW_REQUIRE_DISPLAY=1`,
which makes a missing display fail. Portal transport tests skip unless
`MONKEYSPAW_REQUIRE_PORTAL_BUS=1`; set it only under `dbus-run-session`, since
the fake service owns the portal name. An enabled gate without a bus fails.
The Core portability job compiles Core and
its tests without GTK; the Linux app job runs both suites. `swift test --filter`
still builds all test targets, so filtering alone cannot isolate Core from GTK.

## Licensing

- Monkey's Paw's own code is Unlicense (`LICENSE`). Keep license statements
  (Info.plist settings, `packaging/licenses/components.json`, the image label,
  the README) consistent with it.
- Before adding a dependency, vendored file or bundled asset, confirm its
  license allows redistribution in our artifacts. Never vendor third-party
  code without its license file.
- Every artifact carries notices generated from the real dependency set; the
  generators fail on a component without license text. `swiftpm-notices.py`
  writes them for the macOS app (build phase `scripts/bundle-notices.sh`), the
  deb (`packaging/build-deb.sh`, with `deb-copyright.py` for `copyright`) and
  the server image; AboutLibraries writes the APK's, which
  `verify-android-release.py` checks with `android_notices.py`. Record gaps
  as explicit overrides with reasons (`scripts/third-party-notices.json`,
  `packaging/licenses/`, `server/licenses/`, `android/app/config/`,
  `android/android-notices.toml`) and keep the CI notice checks passing.

## CI job selection

On pull requests, `.github/workflows/ci.yml` first runs `changes` with a full
checkout. `scripts/ci-changes.py` selects jobs from the base/head merge-base
diff, including both names of a rename. Android-only changes run `android`;
pure documentation changes run no build jobs. `README.md` is also a version
check input, so it runs `core-linux` and `deb`. Xcode project changes run
those validation jobs as well as the macOS app jobs. Linux source changes
also run Core portability and server jobs: SwiftPM validates the parent
manifest's target paths and the image copies the full source tree.
Android's JVM tests also read
`Sources/MonkeysPawCore/Sync/SyncPathCaseFold.swift`, so that Core file enables
Android as well as every Swift job.
The Android signing ADR also runs `core-linux` to check its recorded
fingerprint against the release verifier.

Pushes, manual runs and reusable release calls select every job. The three Mac
jobs then run only for tags and manual runs. Release and manual assembly verify
all eleven assets; PR assembly still verifies the eight non-Mac assets. The reusable
call's `full-ci` input defaults to true, including release PR dry runs whose
GitHub event is still `pull_request`. Unknown paths, workflow/action changes,
and changes to the selector or its test also run everything. Selector errors
fail `changes`; they must never produce a successful run with empty outputs.
Keep path rules and `scripts/tests/test_ci_changes.py` current when adding
job inputs. Existing check names stay unchanged; skipped jobs count as passing
for GitHub and the supervisor's merge script. The separate GLM review workflow
is unaffected.

## macOS app rules

- M1 delivery drivers live in `MonkeysPaw/Drivers/`; `PanelController` is
  the `PanelWindow` driver. Only `AppDelegate` constructs drivers and wires
  them into Core services. Views call `PickerModel`, `FillModel` or `SetupModel` intents.
- The Xcode project links the root local package product `MonkeysPawCore`.
  Only `MonkeysPaw/` and `MonkeysPawTests/` use synchronized groups. Keep
  source and resource build phases empty; new files need no pbxproj entries.
  Package products have build-file entries in the frameworks phases.
- No type is `@MainActor`. AppKit callbacks drive the front end; a
  type-level annotation makes those closures illegal in Swift 5 language
  mode. Deliver UI work through Core's `MainThread` port, implemented by
  `DispatchMainThread` on macOS and `GLibMainThread` on Linux.
- `LSUIElement = YES` and `.accessory` keep the app in the menu bar without
  a Dock icon. Switch to `.regular` only while Settings or Library is
  open, once those windows exist. Install a main menu even while it is
  hidden: AppKit routes text-editing key equivalents through its items.
- Preserve the panel flags and activation order in
  `MonkeysPaw/Panel/PromptPanel.swift` and `PanelController.swift`. The
  comments explain the full-screen Spaces, key-window and Mission Control
  rationale from Vervellum and §4.6. Placement uses the cursor's screen and
  clamps to its `visibleFrame`, excluding the menu bar and Dock.
- Gate launch side effects with `isRunningTests` so hosted unit tests do
  not create a status item or panel. Geometry tests run in the hosted app;
  Core is imported as a separate package module.
- Run `scripts/make-icons.sh` on macOS to regenerate AppIcon PNGs from
  `media-sources/icon.png` using `sips`, and `build/MonkeysPaw.icns` using
  `iconutil`. The PNGs are committed; the initial set was resized with
  Pillow on Linux. `scripts/build.sh` orchestrates local packaging;
  `scripts/build.sh app` and `scripts/release.sh` configure the shared lkm
  engines. `release.yml` gates tag publishing on CI and artifact verification.
- A Linux host cannot build or test the app. XML and object-ID checks are
  structural checks only; the `macos-app` CI job on `macos-26`, pinned to
  Xcode 26.0, runs the app build and hosted tests for releases and when
  started by hand. Launch and
  full-screen panel behavior still need an owner-run macOS check (§15).

## Linux GLib main-loop rules

- `DispatchQueue.main` and `@MainActor` never run under a GLib main loop.
  A GTK app gives its main thread to GLib, which does not drain libdispatch's
  main queue. A main-actor hop hangs silently and the window never updates.
  Core hands UI work to the injected `MainThread` port; `GLibMainThread`
  uses `GTK.onMainLoop` and `g_idle_add`.
- Schedule delayed UI work with `GTK.after` (`g_timeout_add_full`), never
  `DispatchQueue.main.asyncAfter`. The destroy notify releases the boxed
  closure even when a timer is removed before it fires.
- Use synchronous top-level `main.swift`, never async `@main`, so Swift
  does not drain a competing main queue. Panel operations stay on this thread.
- Keep `hide_on_close`: GTK owns the window and the panel keeps a borrowed
  pointer. Native close must hide it so the next toggle can reuse it.
- One identity string, `ch.lkmc.monkeyspaw`, is the D-Bus name, `.desktop`
  basename and `StartupWMClass`. All match `AppIdentity.linuxAppID`.
  Desktop action identifiers must match `ActionName` and the registered
  `GSimpleAction` names exactly; a mismatch silently does nothing.
- Keep `--gapplication-service` in the D-Bus service's Exec. Service mode
  avoids an automatic activation before a cold toggle action, and
  `g_application_hold` keeps the process resident with its window hidden.

## Architecture and engineering rules (§4.2)

- Move shared behavior together: changes to prompt format, grammar,
  validation, canonical form, sync protocol, or assistant requests, schemas,
  output recovery and decoding, merge/diff and shipped prompts require
  shared fixture updates and both Swift and Kotlin implementations in the
  same PR (§10.7, the move-together rule). Register each new fixture category
  or kind with both semantic consumers; no pending adapter or ignored
  expectation.
- Each layer calls only the layer directly below it: Views → Presentation
  models → Services → Domain and Ports. Services see drivers only through
  port protocols. Views render state and forward intents; they never touch
  services, files, clipboard, keys, or HTTP. Presentation models never
  access drivers.
- Core imports Foundation and Yams only. Never import AppKit, SwiftUI,
  Combine, `os`, Security, or CGtk. Never use `URLSession.bytes(for:)`,
  which is absent on Linux. The Linux Core CI job is the portability gate.
- Core never uses `@MainActor` or `DispatchQueue.main`: they do not run
  under GLib's main loop. Inject the `MainThread` port; the Linux driver
  marshals callbacks with `g_idle_add`. The Linux entry point is top-level
  `main.swift` calling `exit(MonkeysPawLinuxApp.main())`, never async `@main`.
- Only `AppDelegate` (macOS) and `LinuxEnvironment` (Linux) construct
  drivers and inject them into services. Views receive presentation models.
- Server routes decode Core DTOs, call one server service, and map typed
  errors to HTTP statuses. Services enforce permissions inside the write
  transaction; repositories own database access (§4.3).
- Mark exactly the API consumed by apps and the server `public`; keep
  other types internal and members private by default. Server tasks use
  Core value types, never share Core class services. `@preconcurrency`
  imports are a temporary escape hatch, never the design (D15).
- Use enums for behavioral modes rather than boolean parameters. File
  format boolean properties remain booleans. Put timings, limits, and
  sizes in Core's `Domain/Limits.swift` or the server's `ServerLimits.swift`.
- Prefer early returns and small comments explaining what and why; leave
  blank lines between logical blocks.
- Subprocesses use argument arrays and resolved absolute executable paths,
  never shell strings. Discard stderr to `/dev/null` or drain it, since an
  undrained pipe blocks at 64 KB. Read stdout before `waitUntilExit`.
  Stdin writes use `try?` for EPIPE. A nonzero exit returns nil; never log
  tool error text.
- Panel/window operations run on the UI thread. Paste injection runs off
  it and is never awaited inline by a view. Hotkeys fire on key release
  with a toggle debounce.
- Preserve §6's delivery order: write the clipboard while the panel still
  has focus, hide for delivery, settle, restore/verify focus, then paste.
  Dismissal restores focus only while our app is frontmost. A tool exiting
  zero does not prove paste worked; cache failed backends for the session.
- Never log keys, tokens, passwords, prompt content, field values, or
  provider/tool error bodies (§12).

## Implementation workflow (§15)

Each milestone lands in small PRs implemented by Codex (`gpt-6.1-sol`,
reasoning effort `max`) from the plan. Devin (`swe-2-max`) reviews each PR
adversarially; the GLM workflow reviews once available. The supervising
agent builds, runs tests, reads the diff against the plan, and rejects
scope creep before merging. A milestone closes only when its acceptance
criteria are demonstrated on main. Owner-run checks requiring hardware
or paid keys are recorded under `docs/platform/`.

Follow explicit task Git instructions over the shared defaults below. For
the M0a implementation, work on the current branch, make logical commits,
and leave pushing and opening the PR to the supervisor.

## Mac checks on GitHub

GitHub has few Mac machines, so its Mac jobs run only for releases and when
started by hand: `gh workflow run ci.yml --ref <branch>`. On pull requests
they are skipped. After changing code that only a Mac can build, run the build
and the tests on a Mac before merging, or start the job by hand and wait for
it.

<!-- shared-rules:start -->

## Working practices

- Follow explicit task instructions over the default workflow below.
- Writing the code is not finishing the task. A task is finished when
  its changes are merged to main through a PR that passed CI and review,
  or when the user explicitly accepts a different end state.
- Start every task on current code. Fetch first, then cut the task
  branch from origin/main — never from a stale local branch or an old
  checkout. To continue existing work, rebase or merge the latest
  origin/main into it before editing. Never overwrite existing work to
  update.
- Resolve ambiguity before making consequential changes. State low-risk
  assumptions; ask when scope, safety, or expected behavior is unclear.
- Keep changes focused. Do not modify unrelated code, formatting, or comments.
- Prefer surgical edits over whole-file rewrites when the result is equivalent.
- Stage only intended files. Inspect the diff before committing.

## Communication

- Be concise, factual, and direct. Preserve necessary context and uncertainty.
- Avoid praise, motivational filler, emojis, and em dashes in new prose.
- Address the reader directly in user-facing copy.
- Report what was verified and what remains unverified. Never imply that an
  unavailable check passed.

## Code design

- Prefer early returns and shallow nesting. Separate logical blocks with
  blank lines.
- Use descriptive constants or enums for meaningful or repeated values.
  Use existing standard definitions for protocol/specification constants.
  Keep obvious, one-off values inline.
- Use enums for behavioral modes that would otherwise require ambiguous
  boolean arguments.
- Default members to private. Widen visibility only for required consumers,
  and review the change as an API design decision.
- Follow the repository's declared dependency boundaries. UI and controllers
  must use application services rather than directly accessing databases,
  subprocesses, sockets, or other low-level mechanisms.
- Encapsulate low-level mechanics behind domain-oriented interfaces.
- Reuse genuinely shared logic. Avoid speculative abstractions and layers
  that only forward calls.
- Prefer pure functions for business rules and immutable data where practical.
  Isolate side effects; document non-obvious state ownership or synchronization.
- Explain non-obvious intent, constraints, and tradeoffs in comments.
  Do not narrate obvious code. Add examples or diagrams when they clarify it.

## Validation and errors

- Validate untrusted input at entry points. Where practical, represent valid
  states in types and enforce persistent invariants in database schemas.
- Represent absence and failure explicitly.
- Use assertions for internal programming invariants, not external-input
  validation or required runtime error handling.
- Prefer explicit, actionable errors over silent failure or undocumented
  fallback. Document intentional recovery behavior.
- Never report a skipped or failed operation as successful.

## Bug fixes

1. Identify the root cause and define an observable success criterion.
2. Add a regression test and observe the relevant failure before fixing it.
3. Implement the fix and observe the test passing.
4. Check surrounding behavior for regressions and architectural consistency.

If an automated regression test is impractical, document the reproduction
and verification procedure. State any inability to reproduce the failure.

## Verification

- Run relevant tests and lint after changes.
- Choose coverage by affected behavior and risk, not patch size.
- Use integration or end-to-end tests for critical workflows and boundaries;
  test isolated business rules at the lowest effective level.
- Run broader suites for cross-cutting or high-risk changes, and the full
  required release checks before releasing.
- Validate the requested command, options, platform, and configuration.
  Unrelated green CI is not proof that the reported problem is fixed.
- Recheck after the final edit. Distinguish local checks from CI results.

## Commit messages

- Use a capitalized, imperative subject without a final period.
- Target 50 characters; never exceed 72.
- Separate the subject and body with one blank line.
- Wrap body text at 72 characters.
- Explain what changed and why. Leave implementation mechanics to the code.

## Implementation and review

Unless explicitly instructed otherwise:

1. Work on a focused branch cut from the latest origin/main and open a PR
   against main before reporting the task as done.
2. Inspect CI results and completed review feedback for the latest commit.
   A successful reviewer job does not mean the review found no problems.
3. Address important findings or explain why they do not apply. Handle minor
   findings according to the stopping rules below.
4. Evaluate each fix in the surrounding project, add regression coverage,
   and rerun affected checks before pushing.
5. Repeat until a stopping criterion is met.
6. Merge without asking again once the stopping criterion is met, required
   checks pass on the latest commit, and no unresolved blockers or required
   human review requests remain.

### Reviewer context limits

The automated PR reviewer does not see the user's original prompt or
conversation. It may suggest changes that go against or beyond what the
user asked for. Do not implement such suggestions. Note each conflict and
report it to the user at the end of the thread.

### Automated review stopping rules

Judge findings by verified impact, not the reviewer's severity label.
Important findings concern correctness, security, data loss, broken builds,
or materially degraded behavior/performance.

Track completed review rounds and consecutive rounds without important
findings. Reruns of the same revision and integration failures do not count.

- No applicable actionable feedback: finish immediately.
- First minor-only round: optionally fix worthwhile, low-risk findings.
  Do not manufacture another push merely to obtain another review.
- Two consecutive rounds without important findings: stop responding to
  automated nitpicks, even if actionable minor suggestions remain.
  Defer worthwhile leftovers rather than continuing the cycle.
- A confirmed important finding resets the minor-only streak. Address it
  and verify the fix before continuing.

After ten completed rounds, enter stabilization:

- Stop optional cleanup, refactoring, and nitpick fixes.
- One completed review without confirmed important findings is sufficient
  to finish, even if minor suggestions remain.
- Continue only for confirmed important defects. If resolving them stalls,
  report the blockers rather than continuing indefinitely.

These limits end optional automated-feedback work. They do not waive
confirmed blockers, unresolved human review requests, or required checks.

### Reviewer integration failures

After two consecutive reviewer-integration failures, stop and report the
review gap. Do not treat failures as approval. An explicit user instruction
may waive review; report that waiver rather than claiming review passed.

## Ending a task

- A task ends with its changes merged to main — not with code written,
  and not with a PR merely opened. An open PR is work in progress:
  monitor CI on the latest commit, address review findings per the
  stopping rules, and merge once the criteria are met.
- Never finish with uncommitted changes or unpushed commits in the
  worktree. Commit, push, and open or update the PR first.
- If a step is impossible (missing push access, CI failure, reviewer
  outage), report the exact blocker instead. Never present unreviewed or
  unmerged work as finished.
- Before finishing, confirm: the requested behavior is implemented
  without unrelated changes; relevant checks pass on the latest code;
  important review findings are addressed or rejected with reasons;
  deferred suggestions, remaining risks, and validation gaps are
  disclosed.
- The final response states where the work stands: branch, PR, CI
  status, review rounds completed, and whether it is merged.

<!-- shared-rules:end -->
