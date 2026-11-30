# Changelog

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
