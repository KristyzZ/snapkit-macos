# Implementation roadmap

Status words distinguish code from acceptance: **tested** means direct evidence; **manual pending** means implemented but not fully exercised; **partial** means a requirement remains limited. No phase is claimed fully accepted while its system tests remain open. Work on later deterministic components proceeded while macOS permissions were being resolved.

| Phase | Implementation | Verification / remaining work |
|---|---|---|
| 0 Environment/project | Native Xcode project, Git main, private GitHub repository, documentation, local build | Debug and universal Release build succeed; native Settings observed. Repository visibility verified private. |
| 1 Core utility | Menu bar, accessory lifecycle, region/window/display snapshots, destinations, persistent settings, configurable global shortcuts | Runtime reports status item, accessory policy, no default shortcut conflicts. Settings persistence and collision tests pass. Permissions repaired and both reported granted. Real independent-window capture, PNG decode, image clipboard and history insertion verified. Ordinary combined output workflow still pending. |
| 2 Productivity | Local history, source metadata, repeat region, preview, naming, OCR, drag providers | Retention boundary, filename and local OCR tests pass. Native editor OCR and image clipboard-to-Preview verified; live history insertion and repeat-area invocation verified; preview/drag and full lifecycle acceptance pending. |
| 3 Smart capture | Accessible UI parent traversal, window fallback, overlay, manual adjustment, nested candidates | Coordinate round trip tested; live Accessibility and mixed-DPI displays pending. Rectangles across displays are supported for still captures; real multi-monitor testing pending. |
| 4 Editor/presentation | Raster crop/resize, arrows/lines/rectangles/text/highlight/numbers, blur/pixelation/redaction, operation undo/redo, flattened copy/save/drag, backgrounds, custom presentation presets | Pixel redaction/export, resize/crop and presentation dimensions tested. Imported-image editing, redaction export pixels, undo/redo, styling and clipboard-to-Preview verified. Other tools/drag acceptance pending. Annotations are movable, resizable and editable. Partial: resize/presentation settings outside undo history. |
| 5 Scrolling | Automatic/follow-along capture, sticky bar handling, live preview, end detection, recovery, cancellation | Synthetic pixel-exact tests and a live check on an owned window with a sticky header pass. Third-party apps and hand scrolling pending. |
| 6 Automation | Validated workflow plan, configuration UI, custom filenames/folders/shortcuts, built-in styling, OCR, app dispatch | Planning order tests and UI inspection pass. ChatGPT/Discord use documented copy/open fallback. Partial: no verified automatic insertion; workflows do not include redaction commands. |
| 7 Release preparation | Local universal build, optional existing-certificate signing, documentation, runtime/performance probes | Performance measured with stated limits. Intel/macOS 15, Light Mode, multi-monitor, denied-permission edge cases and full system acceptance remain pending. |

## V1 feature status

1. Capture destination — implemented, deterministic output components tested; live paste/save pending.
2. Quick switch — implemented; persistence tested, menu interaction pending.
3. Global shortcuts — native handler installation/registration succeed; recorder/config/reset and workflow bindings implemented; physical cross-app keypress confirmation pending.
4. Smart Crop — implemented structural detection with manual fallback; live verification pending.
5. Scrolling — rebuilt in 0.2.0; synthetic sticky-page tests and a live synthetic-window check pass; third-party applications and hand scrolling need testing.
6. Repeat area — implemented with display identity validation; real menu invocation produced a new history capture; multi-monitor validation pending.
7. Direct to App — reliable clipboard/open fallback implemented; automatic attachment not implemented and not claimed.
8. OCR — implemented locally; synthetic Vision recognition tested; selectable recognized text view available.
9. File naming — implemented and tested, including byte limits and collision handling; title is best effort.
10. History — implemented and cleanup boundaries tested; live preview/drag verification pending.
11. Blur/redaction — implemented; secure flattened solid-redaction export tested; areas can be moved and resized.
12. Quick editor — listed tools implemented; full visual and drag verification pending, unified setting undo incomplete.
13. Beautification — implemented with asynchronous previews, built-in/custom presets; export geometry and 12MP path tested.
14. Workflows — functional editor and ordered execution plan implemented/tested; advanced processing extensibility remains partial.

## Added in 0.3.0

Frozen selection, magnifier, color picker, self-timer, pinned pictures, history text search, screen recording and GIF export are implemented and covered by deterministic tests and a live check on SnapKit-owned windows. Real-use acceptance is pending; see VERIFICATION.md. Audio recording is not implemented.

## Added in 0.4.0

Cross-display selection and capture, and recording trim, are implemented. Two physical displays have not been tested.

## Next acceptance steps

Use only the generated synthetic fixture for automated system testing. Verify permission status in the certificate-signed Release app. Test region capture, clipboard paste into Preview, saved output, history, repeat area, editor exports, OCR, cancellation, global shortcuts from another app, then scrolling in Preview and a browser. Verify destination persistence after restart. Never commit captured images or clipboard contents. Record each observed result in VERIFICATION.md. Complete Light/Dark, multi-monitor and Intel testing when the relevant environments are available.
