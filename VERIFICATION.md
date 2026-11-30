# Verification — 2026-11-30

This is a development milestone, not full V1 acceptance. Results below come from this machine; unobserved behavior is not inferred from compilation.

## Environment

- macOS 26.6.2, build 25G83; Apple Silicon arm64 host.
- Xcode 27.0, build 27A266a; macOS 27 SDK.
- Apple Swift 6.4; project uses Swift 5 language mode with async/await and main-actor UI isolation, deployment target macOS 15.0.
- No external runtime libraries or packages installed.
- Private GitHub repository `KristyzZ/snapkit-macos`; privacy checked through GitHub CLI before any push.

## Build and deterministic checks

- Debug Xcode build succeeded.
- Universal Release Xcode build succeeded; `lipo -archs` reports `x86_64 arm64`.
- Release code signing and strict signature verification succeeded using an existing local Apple Development identity. No signing credentials are stored in the repository.
- Final build has no source compiler warnings. Xcode emits an informational App Intents metadata warning because the app has no AppIntents dependency.
- `./Scripts/test.sh` passes 30 deterministic checks.
- `./Scripts/test.sh --verify-ui-export` passes 33 checks, including the actual native editor's exported fixture. The optional flag requires `build/tests/UIRedactionTest.png`, produced by the manual/UI export test below. Test artifacts are ignored and are not in Git.

Coverage: filename substitution/sanitization, hidden/empty names, Unicode byte and length bounds, collision suffixes, preference persistence/defaults, coordinate round-trip with negative origins, incompatible workflow validation and processing-before-transfer order, overlap search, output pixel ordering, repeated-pattern rejection, end detection, solid redaction pixel replacement and PNG round-trip, crop/resize geometry, presentation dimensions, history retention/deletion boundary checks, local Vision OCR, large-image output and allocation safety limit.

## Observed native app behavior

- The app launches and remains running. Runtime diagnostics confirm `.accessory` activation policy and NSStatusItem creation. No default hotkey registrations report conflicts.
- Native Settings window observed in dark appearance. Workflows expand to real editable capture, processing, folder/template, shortcut and destination controls.
- Open Image uses a native picker; a generated 1000 × 6000 synthetic test image opened in the editor.
- Solid redaction applied through an actual canvas drag; Undo became available. Undo disabled Undo when the operation was removed; Redo restored the operation (also confirmed by subsequent redacted OCR/image behavior).
- Native Save exported a 1000 × 6000 PNG. Follow-up pixel checks found opaque black within the selected region and untouched white outside it.
- Beautify changed output dimensions to 1128 × 6128 in the live editor.
- Extract Text opened a selectable Recognized Text window containing the fixture's remaining numbered lines. OCR has ordinary recognition errors; no accuracy guarantee is made.
- Copy from the editor followed by Preview → New from Clipboard created a new Untitled image document. This verifies a valid native image pasteboard representation for editor output; actual capture-to-clipboard remains pending.
- Permission denial did not crash the app; the Permissions window remained usable. Screen Recording requests are explicit buttons, never repeated automatically.

## Measurements

Single local observations; no claim of statistically stable or cross-hardware performance:

| Measurement | Observed result | Method / limit |
|---|---|---|
| Release launch to ready | 277 ms | Monotonic timer immediately before `open`, ending when the app's diagnostic ready file appeared; includes LaunchServices and 10ms polling granularity. Warm OS caches, one launch. |
| App delegate initialization | 33.9 ms | Inside `applicationDidFinishLaunching` until menu/shortcuts/history initialization finished, no window. This is a subset of launch time. |
| Release idle CPU | 0.0% | One `ps` sample after launch, no capture active. Not a sustained profile. |
| Release idle resident memory | 71.6 MiB | Same `ps` sample: 73,296 KiB RSS. |
| 12 MP beautification | 85–96 ms in observed runs | Synthetic 4000 × 3000 image → 4128 × 3128 render, timed using ContinuousClock in the unoptimized native test executable. Excludes capture, PNG encoding and file write. |
| Typical capture latency | Not measured | The running app still reports Screen Recording denied. |
| Large-image memory | Safety bound tested, RSS not profiled | Allocations over 100 MP rejected; transient buffers mean this is not a strict process memory cap. |

## Current permission blocker and unverified behavior

The signed Release app's own `CGPreflightScreenCaptureAccess()` and `AXIsProcessTrusted()` return false after restart. System Settings shows a SnapKit Screen Recording row enabled, but that entry has not been verified to match the running certificate-signed build. Earlier Debug/ad hoc and Release copies existed; the final running copy is the certificate-signed Release. An explicit ScreenCaptureKit shareable-content check also returned “The user declined TCCs for application, window, display capture.” A stale privacy entry is suspected, not proven. The app now uses an explicit native backend verification action, rather than treating legacy preflight as the sole authority. No TCC database, security mechanism, or global privacy settings were bypassed or reset.

Real region/window/fullscreen/Smart capture, repeat area, overlay keyboard/multi-monitor behavior, saved capture parity, preview/drag actions, capture history lifecycle, automatic/manual scrolling in applications, and direct-app activation require further system acceptance. CUA-injected global History shortcuts did not visibly open history; registration succeeds, but actual global response is unverified and may need debugging or a manual keypress check. Launch at login has not been enabled/tested. Light Mode, Intel hardware, macOS 15, mixed-DPI monitors, missing folder/revoked permission and display hot-plug cases remain pending.

## Known partial implementation

- One-display-at-a-time region capture; no rectangle spanning two monitors.
- Region adjustment in the editor uses undo/redraw; no annotation-object selection/move UI. Resize and presentation changes do not participate in operation undo history.
- No automatic ChatGPT/Discord attachment: intentional clipboard/open fallback leaves final paste and submission to the user. No message was sent during verification.
- Scrolling conservatively rejects weak/ambiguous matches and does not remove arbitrary sticky headers or support every dynamic app. It is not yet live-app verified.
- Workflows support selected processing/output steps and saved presentation presets, but do not have configurable redaction commands or a general plugin/node builder.
- Retention is applied at startup/capture/history opening/explicit cleanup, not a wall-clock background timer. Existing history is retained when new history capture is disabled.
- Preferences require schema migration before future incompatible versions ship; current decode failure falls back to defaults.
