# Changelog

## Unreleased

- Removed the self-timer and Repeat Last Area. Workflows saved with Repeat Last Area become Region Capture.
- Extract Text acts the moment the drag is released and opens the text only; no screenshot, history entry or saved file is made.
- Smart Capture no longer waits on slow apps, asks Chromium and Electron apps to describe themselves, and finds smaller blocks in the picture when an app describes only a large area.

- Scrolling capture starts as soon as the area is drawn; the Start Scrolling button is gone.
- Removed auto-scroll and its settings. You scroll, SnapKit follows.
- Fixed scrolling captures being offset from the selection, which was seen in a browser.
- The scrolling panel opens at once instead of waiting for the page to settle.
- Playing videos and animated pictures no longer make capture lose its place as easily.
- Loose matches that could stitch a repeating page at the wrong place are now refused.

## 0.4.0 — 2026-11-30 (development)

- Selections can be dragged across displays and adjusted from any of them; A selects all.
- Fullscreen Capture includes every display by default, with a setting for the old behavior.
- Text and number annotations use a rounded typeface, with Modern, Serif, Handwritten and Mono to choose from.
- Recordings can be trimmed with the macOS trim bar. The original file is kept.

## 0.3.0 — 2026-11-30 (development)

- Text is typed directly on the picture, previews its size before placing, and stays editable.
- Annotations can be selected, moved, resized, recolored, nudged and deleted; one drag undoes in one step.
- Crops no longer shift annotations: all positions refer to the original picture.
- The screen freezes while selecting, with a magnifier and hex color copy. Pick Color added to the menu.
- Self-timer of 3, 5 or 10 seconds.
- Screenshots can be pinned on top of other windows.
- History can be searched by the text inside captures.
- Screen recording to MP4 (no audio) with GIF export.

- Scrolling back during a scrolling capture trims the extra content.
- Scrolling capture now uses a continuous frame stream and faster alignment, so quicker scrolling is followed.
- Fixed rounded window corners repeating down captures whose selection reached the bottom of a window.

## 0.2.0 — 2026-11-30 (development)

- New selection overlay: eight resize handles, size badge, crosshair, glass mode toolbar, Shift for square, Space to move while drawing, optional capture on release.
- Rebuilt scrolling capture: pixel-exact matching that tolerates sticky headers, footers and sidebars; manual scrolling by default with optional auto-scroll, no frame limit when scrolling by hand; live preview; end detection; automatic recovery.
- Fixed Smart Capture asking Accessibility about SnapKit's own overlay instead of the app underneath.
- Fixed a stored preference set being reset when a new setting was introduced.
- Fixed selections shrinking when moved against a screen edge.
- Redesigned the floating preview, history, editor, settings and menu; added annotation colors, more backgrounds and an app icon.
- Save As offers PNG or JPEG. The beautify window frame scales with large captures.

## Earlier fixes

- Fixed capture Escape handling across responder changes and scrolling; release temporary key hooks after each session.
- Preserve valid scrolling frames on alignment failure and offer Retry Frame / Stop & Keep.
- Refine multiple overlap candidates and handle wide, short selections.
- Bind scrolling snapshots and input to the selected source window, excluding unrelated windows from captured frames.

## 0.1.0 — 2026-11-30 (development)

- Initialized native macOS 15+ menu bar application and private Git repository.
- Added ScreenCaptureKit region, independent window and display snapshots; structural smart selection and repeat area.
- Added configurable global shortcuts, destinations, filename templates, local history, floating preview, drag providers and on-device OCR.
- Added raster editor, flattened redaction and presentation styling with custom editor presets.
- Added bounded automatic/manual scrolling capture and conservative overlap stitching.
- Added validated workflow configuration/execution and clipboard/open app transfer fallbacks.
- Added deterministic synthetic-image tests and universal build tooling, with optional existing-certificate signing.
- Verified live independent-window capture, image clipboard, internal history insertion, repeat-area invocation and overlay Escape cancellation on a synthetic Preview document.
- Hardened history cleanup to require ownership metadata, including for UUID-named files inside the internal folder.
- Added exact native-pixel overlap refinement and synthetic-only live capture/scroll checks.
- System-level capture acceptance is in progress. See ROADMAP.md and VERIFICATION.md; this is not a completed V1 release.
