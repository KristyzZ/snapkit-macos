# Verification — 2026-11-30

This is a development milestone, not full V1 acceptance. Results below come from this machine; unobserved behavior is not inferred from compilation.

## 0.2.0 redesign and scrolling rebuild — 2026-11-30

- `./Scripts/test.sh` passes 71 checks, now built with optimisation. New coverage: sticky header/footer/sidebar stitching compared pixel for pixel, refusal of non-overlapping frames, selection geometry, synthetic mouse and key events against the real selection view, and preference migration.
- Universal Release build succeeded with no source warnings and passed strict signature verification.
- `--verify-live-scroll` on a SnapKit-owned synthetic scroll view with a fixed header: automatic capture finished in about 10 s with the expected 6280 px height; the image showed the header once and rows 1–70 in order.
- README pictures were rendered from SnapKit-owned windows with synthetic content and inspected.
- Not verified this round: scrolling in third-party apps (browsers, Preview), follow-along scrolling by hand, physical mouse use of the new overlay, Smart Capture element detection in other apps, multiple displays, Dark Mode appearance of the windows, global shortcuts.
- The measurements and live results below describe 0.1.0 and have not been repeated.

## Manual scrolling by default — 2026-11-30

- `./Scripts/test.sh` passes 72 checks; the signed universal Release build succeeds.
- `--verify-live-scroll --manual`: the synthetic view was scrolled 900 points programmatically, then finished. Output was exactly the viewport plus the scrolled distance (2840 px) despite a 3-frame automatic limit.
- The automatic live check still produces 6280 px.
- Not verified: scrolling by trackpad or mouse wheel in third-party apps.

## Scroll-back trimming and continuous streaming — 2026-11-30

- `./Scripts/test.sh` passes 81 checks, including trimming on scroll-back compared pixel for pixel, scrolling above the start, and bottom-corner marks appearing only once.
- One 1200 × 1600 alignment step measured about 25 ms in the optimised test build (39 ms before sampling changes).
- `--verify-live-scroll --manual` passed three times: a synthetic view was scrolled programmatically at about 4000 points per second (460-point scrolling area), then back 900 points; output height was exact. One stitched result was inspected: rows in order, no seams.
- The automatic live check passes in about 10 s.
- Not verified: trackpad or wheel scrolling in third-party apps, the display-stream fallback for selections outside a single window, Escape during a streaming capture.

## Self-timer and Repeat removed, Extract Text, Smart Capture — 2026-12-02

- `./Scripts/test.sh` passes 154 checks, including text extraction on release, blocks found in a synthetic window picture (about 28 ms for 1000 × 700 points), and the choice between described elements and visual blocks.
- `--verify-tools` passes, including an Accessibility lookup of a SnapKit control from a background thread (about 12 ms) that returned the control, not its window. `--verify-live-scroll` passed three times with playing content and an inset selection.
- Not verified: Smart Capture in any third-party app (the reported ones were not available to test), Extract Text with a real mouse drag, and whether turning on Chromium and Electron accessibility has the expected effect. Visual blocks are heuristic and untested on real interfaces.

## Scrolling in a browser: offset, startup and moving content — 2026-12-01

- Reported from real use in a browser: the capture was offset from the selection, the panel took about 2 s, and capture kept losing its place on a page with playing previews.
- Scrolling now streams the selected display area instead of cropping a window stream. The suspected cause of the offset (window-stream geometry differing from the window frame) was not reproduced; the new path uses region-capture geometry.
- `./Scripts/test.sh` passes 148 checks, including synthetic pages with one and two playing previews, a still page with a playing box, and a repeating list that must not be stitched across gaps.
- `--verify-live-scroll` passed with an inset selection, confirming horizontal alignment, and the panel appeared within about 50 ms of capture starting. With playing content added to the sample page it then failed, which led to the matching changes.
- The final matching code was NOT checked live: the Mac was locked. Replaying frames traced from a failed live run gave the exact expected height.
- Not verified: the browser page from the report.

## Manual-only scrolling capture — 2026-12-01

- `./Scripts/test.sh` passes 140 checks, including that releasing a drag starts scrolling capture, a tiny drag does not, and old auto-scroll preferences are ignored.
- Signed universal Release build succeeds.
- `--verify-live-scroll` passes on an owned window (4040 px, scrolled down and partly back). `--verify-tools` passes.
- Not verified: releasing a real mouse drag to start capture, and scrolling in third-party apps.

## Multiple displays and trimming (0.4.0) — 2026-11-30

- `./Scripts/test.sh` passes 138 checks, including text typefaces, restyling with undo and the remembered choice. Rendered samples of all five typefaces were inspected.
- Before the typefaces were added it passed 133 checks. New coverage: joining displays of different density and position, refusal of areas off every display, repeat-area validity, two selection views sharing one drag, adjustment and select-all using synthetic events, trim range rules, trimmed length and an unchanged original.
- Signed universal Release build succeeds.
- `--verify-tools` passes, now including the trim bar on a recording of an owned window (trimmed to 1.5 s, confirmed with Return), full-desktop capture size and an area reaching past a display edge.
- This Mac had one display connected. Not verified: dragging across two physical displays, captures of two real displays, mixed-density or stacked arrangements, and the countdown placement with two displays. Dragging the trim handles by mouse was not exercised.

## Capture tools and editable annotations (0.3.0) — 2026-11-30

- `./Scripts/test.sh` passes 117 checks. New coverage: annotation hit testing, moving and resizing, text editing and undo, export while typing, crop alignment, frozen crops and pixel colors, self-timer keys, preference upgrade, history text index and its deletion without following links, recording configuration, and GIF export from a synthetic movie.
- Signed universal Release build succeeds with no source warnings.
- `--verify-tools` passes all 21 checks using synthetic events and SnapKit's own windows: typing, re-editing, moving and resizing annotations, delete and undo; freezing one display (about 55 ms); selection over a synthetic frozen picture; countdown; pinned picture; and a 3-second recording of an owned window saved as MP4 and exported to GIF. Editor, magnifier, pin and recording panel images were inspected.
- Not verified: real mouse and keyboard use; recording a screen area (the check records a single owned window, so the display filter used in normal recording is untested); capturing open menus with the frozen screen or self-timer; the C key writing to the clipboard; the system color sampler; multiple displays; quitting during a recording; recording interrupted by macOS; very large displays (HEVC path).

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
- Final universal Release rebuild and strict signature verification succeeded after the ownership guards and native-pixel overlap refinement. There are no source compiler warnings. Xcode emits an informational App Intents metadata warning because the app has no AppIntents dependency.
- `./Scripts/test.sh` passes 48 deterministic checks.
- `./Scripts/test.sh --verify-ui-export` passes 51 checks, including the actual native editor's exported fixture. The optional flag requires `build/tests/UIRedactionTest.png`, produced by the manual/UI export test below. Test artifacts are ignored and are not in Git.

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
| 12 MP beautification | 85–109 ms in observed runs | Synthetic 4000 × 3000 image → 4128 × 3128 render, timed using ContinuousClock in the unoptimized native test executable. Excludes capture, PNG encoding and file write. |
| Window capture latency | 88.8 ms | Single ScreenCaptureKit snapshot of the synthetic Preview window; 1416 × 1628 pixels. Excludes PNG encoding/write. |
| Large-image memory | Safety bound tested, RSS not profiled | Allocations over 100 MP rejected; transient buffers mean this is not a strict process memory cap. |

## Live capture acceptance

After explicit user approval, only SnapKit's stale ScreenCapture/Accessibility decisions were reset with macOS `tccutil`. The generated stale Debug app was removed because macOS kept reopening it. The exact certificate-signed Release bundle was then added through native System Settings. The running app now reports both Screen Recording and Accessibility **Granted**. Other apps' permissions were not changed.

A constrained developer check found only the exact synthetic `ScrollFixture.png` window in Preview by bundle identifier/title/window ID, captured it using ScreenCaptureKit, wrote and decoded a valid 1416 × 1628 PNG, verified a readable image pasteboard object, and added it to owned history. Result: passed, one capture took 88.8ms. Native history UI displayed the capture and its synthetic source metadata. The normal Repeat Last Area menu action added a second history item. The actual region overlay opened and Escape returned to History without adding a capture.

Initial display-based scrolling attempts were obstructed by system dialogs and were not accepted. Subsequent visual validation also rejected a taller output containing repeated rows. The final window-bound test passed: three real snapshots of the synthetic Preview document produced a 1320 × 3026 PNG from 1440-pixel-high frames. Visual inspection confirmed rows 9–24 in sequence with no repeated seam rows and no foreign alert. This verifies the native scrolling backend in Preview, not universal application compatibility.

## Remaining acceptance and permission history

Earlier, the signed Release app's own `CGPreflightScreenCaptureAccess()` and `AXIsProcessTrusted()` returned false after restart. System Settings shows a SnapKit Screen Recording row enabled, but that entry has not been verified to match the running certificate-signed build. Earlier Debug/ad hoc and Release copies existed; the final running copy is the certificate-signed Release. An explicit ScreenCaptureKit shareable-content check also returned “The user declined TCCs for application, window, display capture.” A stale privacy entry is suspected, not proven. The app now uses an explicit native backend verification action, rather than treating legacy preflight as the sole authority. No TCC database was directly accessed and no security mechanism or global privacy setting was bypassed. The later, explicitly approved reset was scoped to SnapKit alone.

Interactive region confirmation, fullscreen/Smart capture, mixed-DPI/multi-monitor behavior, ordinary Clipboard + Save workflow parity, preview/drag actions, manual scrolling in applications, and direct-app activation require further acceptance. Independent window capture, owned history insertion, repeat-area invocation and overlay Escape cancellation have the evidence described above. CUA-injected global History shortcuts did not visibly open history; registration succeeds, but actual global response is unverified and may need debugging or a manual keypress check. Launch at login has not been enabled/tested. Light Mode, Intel hardware, macOS 15, mixed-DPI monitors, missing folder/revoked permission and display hot-plug cases remain pending.

## Known partial implementation

- One-display-at-a-time region capture; no rectangle spanning two monitors.
- Region adjustment in the editor uses undo/redraw; no annotation-object selection/move UI. Resize and presentation changes do not participate in operation undo history.
- No automatic ChatGPT/Discord attachment: intentional clipboard/open fallback leaves final paste and submission to the user. No message was sent during verification.
- Scrolling pauses on weak/ambiguous matches and preserves the valid prefix. The window-bound backend is verified in Preview with synthetic content; arbitrary sticky headers, other dynamic applications and manual recovery still require application-specific testing.
- Workflows support selected processing/output steps and saved presentation presets, but do not have configurable redaction commands or a general plugin/node builder.
- Retention is applied at startup/capture/history opening/explicit cleanup, not a wall-clock background timer. Existing history is retained when new history capture is disabled.
- Preferences require schema migration before future incompatible versions ship; current decode failure falls back to defaults.


## Escape cancellation fix

- Added capture-scoped native Escape registration and a local event monitor; both are removed when capture finishes or cancels. Existing shortcut handlers now filter their own event signature.
- Selection focus follows the pointer across overlay panels; mouse-move events are explicitly enabled. Standard AppKit cancelOperation also cancels selection.
- Scrolling checks cancellation before subsequent captures/stitching and immediately hides its progress panel on Escape. Its Cancel button also has the native cancel keyboard shortcut.
- Real native verification: Escape closed the region overlay and returned to Settings. A real manual scrolling service session waiting for Add Frame exited with CancellationError after Escape; its diagnostic report recorded status passed and cancelled true.
- Automated checks cover non-Escape keys, single cancellation, repeated Escape and removal of cancellation after a completed session. Physical key routing across other applications and mixed-display focus still needs manual coverage.

## Scrolling matcher fix

- Nine known text displacements (317, 392, 417, 520, 550, 607, 650, 719 and 803 pixels) now produce the exact expected overlap in regression tests. The previous algorithm rejected or incorrectly aligned several of these cases.
- Wide, short selections use sufficient vertical thumbnail detail, and separated thumbnail candidates are refined before deciding ambiguity.
- Failed alignment now pauses with Retry Frame and Stop & Keep, preserving captured frames instead of automatically discarding them. Explicit Cancel/Escape still discards the active capture.
- Window-contained regions use independent-window snapshots cropped to the selected content; foreign alerts and SnapKit windows are excluded. The selected source window is activated/raised before scrolling so control windows do not receive scroll events.
- An earlier display-based follow-up produced a taller image but visual inspection caught repeated rows; that output is rejected as acceptance evidence. Final window-bound verification passed: 1320 × 3026 pixels, three real Preview frames, visually inspected rows 9–24 in order. Diagnostic permission checks reported both Screen Recording and Accessibility granted. The fixture check now handles hidden filename extensions and background windows and does not modify saved capture preferences.
