# SnapKit

A native, offline macOS 15+ menu bar screenshot utility. This is an independent application, unrelated to the SnapKit Swift layout library. Development version 0.1.0; system acceptance testing remains in progress.

## Build and run

Requires Xcode with the macOS SDK and Swift toolchain. No external dependencies.

```sh
./Scripts/build.sh
open build/Build/Products/Release/SnapKit.app
```

The script produces a universal arm64/x86_64 app with local ad hoc signing. To preserve privacy permission identity across rebuilds, use an existing Apple Development signing identity:

```sh
SNAPKIT_SIGN_IDENTITY='Apple Development' ./Scripts/build.sh
```

This signs locally with an existing Keychain certificate; it does not enroll, purchase, provision, notarize, or publish anything. Certificate access may require macOS approval. Alternatively open `SnapKit.xcodeproj` in Xcode, choose the SnapKit scheme and your local signing identity, and run. Keep one installed copy and a consistent signing identity when granting permissions. macOS may also present a separate direct-screen-access consent dialog during display captures; that protected dialog needs your approval. Multiple Debug and Release copies can confuse macOS permission settings.

SnapKit lives in the menu bar and has no persistent Dock icon or mandatory main window. Opening it again when no windows are visible opens Settings. Quit using the menu bar menu.

## First capture

1. Open Settings → Permissions. Screen Recording is required for capture. Grant it in macOS System Settings; restart if macOS asks. Accessibility is optional for manual capture and required for accessible element detection and automatic scrolling.
2. Default capture destination is **Clipboard Only**. History, enabled by default, keeps private internal copies for seven days. Disable it in Settings → History if desired.
3. Press **⌘⇧⌥2** for Region Capture, drag within one display, and press Enter. Escape cancels. The image is copied immediately.
4. Paste into an application using ⌘V. Use the floating preview to save, edit, extract text, or open a destination app.
5. Select **Clipboard + Save** near the top of the menu to save and copy each image. Desktop is the default folder. Quick folders and the native folder picker are in the same menu.

Default shortcuts use Command + Shift + Option:

| Key | Action |
|---|---|
| 1 | Smart Capture |
| 2 | Region Capture |
| 3 | Window Capture |
| 4 | Fullscreen on the display under the pointer |
| 5 | Repeat Last Area |
| 6 | Extract Text |
| 7 | Capture History |
| 8 | Edit Last Screenshot |
| 9 | Toggle capture destination |
| 0 | Scrolling Capture |

Record custom combinations in Settings → Shortcuts. Include Command, Option, or Control; Escape cancels recording and Delete disables. Conflicts detected by native hotkey registration are shown; macOS does not expose a complete registry of every app's shortcuts. Native macOS screenshot shortcuts are never changed.

## Smart selection and scrolling

Escape handling is scoped to the active capture and does not depend on the selection view retaining keyboard focus. It also cancels scrolling while another application holds focus; the temporary Escape shortcut is removed when capture ends.

Smart Capture uses Accessibility element bounds and a window geometry fallback. Hover, press Tab for enclosing candidates, Enter or click the selected area to capture. Drag to replace a region or move the existing selection; the bottom-right handle resizes it. Arrow keys nudge; Shift increases the step. Space resumes automatic detection after manual adjustment. Unavailable UI structure falls back to manual selection.

Scrolling Capture selects a region, scrolls downward by approximately half a page, waits for stable frames, and stitches overlapping content. Stop & Keep finishes; Cancel discards. Frame count is configurable (default 12, maximum 30), image height is bounded, and allocation above 100 megapixels is refused. Manual scrolling mode lets you scroll and press Add Frame yourself. Automatic scrolling requires Accessibility. Avoid sticky headers, moving content, video, and repeated patterns. Weak or ambiguous overlaps pause capture with the valid frames preserved. Dismiss obstructions or scroll back slightly and choose Retry Frame, or use Stop & Keep to export the captured prefix. Cancel or Escape deliberately discards the active capture. Where the selected region fits inside an application window, scrolling snapshots use that window directly to exclude unrelated alerts. Source windows are raised before scrolling.

## Editor and presentation

Open the editor from preview/history, the last-screenshot shortcut, or Open Image in Editor for existing files. Drag to apply crop, arrows, rectangles, lines, text, highlights, numbered annotations, blur, pixelation, or solid redaction. Undo/redo applies to image operations; redraw a region after undo to adjust it. Resize preserves aspect ratio. Apply annotations before resizing or beautifying; reset width and disable beautification to resume annotation.

Solid redaction replaces pixels in the flattened output. Blur and pixelation are visual concealment and do not guarantee secure removal. The original capture stays in history until deleted or expired: exporting a redacted image does not redact the original history copy.

Presentation supports gradient presets, solid hex colors, local background images, padding, corners, shadow, positioning, aspect ratios, and a window frame. Save custom presentation presets in the sidebar. Preview updates asynchronously. Exports contain flattened pixels, with no watermark. Copy/Save are disabled while rendering. Undo/redo does not currently include resize and presentation setting changes.

## Workflows and integrations

Create/edit/delete workflows in Settings → Workflows. Configure capture type, image styling, OCR, filename template, save destination, shortcut, and destination app. Execution order is validated: capture → styling → internal history → image/text clipboard output → optional save → optional app transfer. OCR cannot be combined with image styling or image app transfer. Saved editor presentation presets can also be applied in a workflow.

ChatGPT and Discord use the supported **copy and open** fallback. Select the intended conversation and input, then press ⌘V yourself. SnapKit does not claim automatic attachment, target a conversation, send messages, submit prompts, or replace existing text. If the app is not installed, the image remains on the clipboard.

## Storage and privacy

- Preferences: standard UserDefaults under `dev.local.snapkit`.
- History: `~/Library/Application Support/dev.local.snapkit/History/` with private images and source app metadata; thumbnails load lazily.
- Saved screenshots: only the chosen destination, never touched by history cleanup.
- Filename tokens: `{app}`, `{title}`, `{date}`, `{time}`, `{seq}`, `{prefix}`, `{suffix}`. Titles depend on macOS availability. Unicode-safe sanitization and collision suffixes protect existing files.
- No telemetry, account, cloud backend, external AI, network dependency, continuous capture, or clipboard polling.
- Launch at login is optional and uses SMAppService; macOS may require approval.

Local history files are ordinary user-private Application Support files, not separately encrypted. Protect the Mac using normal macOS account and disk protections. No credentials, captures, clipboard data, or signing secrets belong in Git.

## Verification

```sh
./Scripts/test.sh
# Optionally generate a synthetic long image for manual tests:
./Scripts/test.sh --fixture
open -a Preview build/tests/ScrollFixture.png
```

Tests use temporary storage and synthetic images, do not read the screen or clipboard, and remove their temporary history directory. See [ROADMAP.md](ROADMAP.md) for honest feature status and [VERIFICATION.md](VERIFICATION.md) for measurements and acceptance results. Intel builds compile; runtime testing on Intel, macOS 15, mixed-DPI multi-monitor systems, Light Mode, and permission edge cases remains outstanding. See [ARCHITECTURE.md](ARCHITECTURE.md) for implementation boundaries.
