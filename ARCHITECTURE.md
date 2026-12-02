# Architecture

SwiftUI supplies Settings, history, preview, and editor UI. AppKit owns the application lifecycle, NSStatusItem/NSMenu, independent windows, the overlay, pasteboard, and native file panels. The app is an accessory process (`LSUIElement` and `.accessory`) without a persistent Dock icon. No external dependencies or network services exist.

## Boundaries

- `App/`: SwiftUI entry point, delegate, and main-actor AppController coordinating capture, workflow execution, windows and menus. Closed windows are removed from the registry to release image state.
- `Models/`: centralized Brand, Codable preferences/workflows/last area, and deterministic filename generation. UserDefaults persists settings immediately. App identifier and product name also appear in Info.plist/Xcode build metadata and must change together when rebranding.
- `Core/Services.swift`: ScreenCaptureKit snapshots, Accessibility/window geometry discovery, local Vision OCR, image codecs/pasteboard, and owned history storage.
- `Core/WorkflowEngine.swift`: deterministic validation/planning, consumed by the actual orchestration loop. Processing precedes external app transfer.
- `Core/CaptureCancellation.swift`: temporary capture-scoped Escape hotkey and local key monitor, with an optional trusted global monitor fallback. Explicit cleanup restores ordinary Escape routing when a session ends.
- `Core/Shortcuts.swift`: Carbon RegisterEventHotKey bindings. No event tap or Accessibility is required for global shortcuts. Native registration reports conflicts; it cannot enumerate all app-local key equivalents.
- `Core/ImageProcessing.swift`: original-preserving raster edits and high-resolution presentation rendering. Secure redaction replaces pixels before encoding. Core Image blur/pixelation and Core Graphics shapes flatten to CGImage.
- `Core/Scrolling.swift`: alignment on full-height grayscale frames. Static header/footer rows and unchanging columns are excluded; blank rows are not scored; ambiguous offsets are refused unless the expected scroll distance singles one out. When the whole picture does not match, because something inside it is playing, offsets are judged by rows that match exactly across their width. `ScrollComposer` tests both directions, appends strips when the page advances, trims them when it moves back, and keeps sticky bars once.
- `Core/VisualRegions.swift`: edge-based blocks of content in the frozen picture, used by Smart Capture.
- `Core/Annotations.swift`: hit testing, handles, moving and resizing in original image pixels.
- `Core/ScreenSnapshot.swift`: in-memory frozen displays used for selection, the magnifier and color copy.
- `Core/VideoTrimmer.swift`, `Features/VideoTrim.swift`: the AVKit trim bar and lossless export to a new file.
- `Core/ScreenRecorder.swift`, `Core/GIFExporter.swift`: ScreenCaptureKit recording straight to MP4, and bounded GIF conversion.
- `Features/EditorModel.swift`, `Features/EditorCanvas.swift`: editable annotation objects with snapshot undo, direct manipulation and inline text entry. The inline editor replaces the rendered mark while typing.
- `Features/Countdown.swift`, `Features/PinnedImage.swift`, `Features/Recording.swift`: notices, pinned pictures, recording controls and result panel.
- `Core/ScrollFrameSource.swift`: ScreenCaptureKit stream of the scrolling region with a small, evenly thinned in-memory backlog.
- `Features/ScrollCapture.swift`: follow-along capture loop, live preview panel and region outline. SnapKit never scrolls for the user.
- `Core/DocsRenderer.swift`, `Core/LiveScrollCheck.swift`: developer launch flags that use only SnapKit-owned synthetic windows.
- `Features/`: reusable native UI (shared styling in `Design.swift`), selection overlay, editor model, lazy history thumbnails and shortcut recorder.

## Coordinates and capture

Selection uses AppKit global points (bottom-left orientation), converted with the primary display's height into Quartz global points (top-left orientation). Negative monitor origins are preserved. Still captures may span displays: each display is captured separately and joined by `DesktopImage` at the highest density. Overlay panels, one per display, mirror a shared selection. Recording and scrolling are constrained to one display. ScreenCaptureKit sourceRect is relative to its display in points; output pixels use the filter's pointPixelScale. All SnapKit windows are excluded from display capture. Scrolling streams exactly the selected area of its display, the same geometry as a region capture, with SnapKit windows excluded; the application under the area is activated. Window mode uses an independent window filter when the selected geometry matches a shareable window, with region capture as fallback after manual adjustment.

Smart selection asks the application under the pointer for its element and walks parents with a bounded depth, off the main thread so that a slow app cannot stall the overlay. When the app describes nothing smaller than a large part of its window, `VisualRegions` analyses the frozen picture in the background: edges are thickened by growing amounts and joined, giving nested blocks under the pointer. Both are heuristics. Borderless CapturePanel explicitly accepts keyboard focus. Manual adjustment locks selection until Space resumes detection.

## Concurrency and resource limits

UI and orchestration stay on the main actor. OCR, raster rendering, overlap analysis, PNG/JPEG encoding, and image file writes use detached tasks. History metadata/directory bookkeeping stays on the main actor; it is small but has not been profiled for very large history libraries. Thumbnail tasks use ImageIO downsampling. The editor ignores stale render results using a generation counter. Rendering is bounded to 100 megapixels per output allocation; scrolling also has frame/height limits. Multiple transient full-size images can coexist; the cap is not a strict process RSS ceiling. Rapid slider changes are coalesced behind one active render; stale results are discarded before the newest configuration is rendered.

No timers poll the display or clipboard while idle. Preview dismissal uses a temporary task that pauses while hovered. Capture runs only on explicit action. History retention runs on startup, capture, history opening, and explicit cleanup; there is no periodic disk polling.

## Trust and failure handling

Screen Recording is checked before capture; missing permission opens explanations without repeatedly prompting. The explicit permissions button verifies access using ScreenCaptureKit shareable content and exposes system errors; a successful backend check is accepted even if legacy preflight disagrees. Requests occur only from this explicit action. Accessibility denial preserves manual/window geometry fallback. No private API or Automation permission is used. Direct-to-app uses adapters selected by known bundle identifiers and safely falls back to clipboard/open; attachment is not asserted.

History cleanup checks the exact owned parent directory, UUID filename, regular-file status and matching ownership metadata. User-saved PNGs inside the internal folder are excluded unless SnapKit created their ownership sidecar; symbolic links are excluded. Saved outputs are separate. Image export is flattened and originals stay untouched. Repository ignore rules exclude builds and fixtures. The runtime diagnostic flag writes only booleans, shortcut conflict names, and readiness timing, never screen or clipboard content.

## Current architecture debt

AppController is deliberately compact and owns output coordination; IntegrationManager supplies extensible bundle-identifier adapters. Preference decoding currently falls back to defaults when the stored schema is incompatible; versioned migration is needed before shipping schema changes. Annotations are editable while the editor is open but are not saved as a project; presentation and resize settings remain outside undo history. Annotation edits re-render the full image, which is coalesced but not incremental. Background bookmarks are unnecessary for this unsandboxed local build; a future sandboxed distribution would need security-scoped bookmarks. Local signing is supported; notarization and distribution are outside this development release.
