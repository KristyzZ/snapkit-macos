<p align="center">
  <img src="docs/images/icon.png" width="128" alt="SnapKit icon">
</p>

<h1 align="center">SnapKit</h1>

<p align="center">
  A native, offline screenshot manager that lives in your Mac's menu bar.<br>
  Capture, scroll, record, annotate, redact, and find it all again later.
</p>

<p align="center">
  <img alt="macOS 15+" src="https://img.shields.io/badge/macOS-15%2B-111111?logo=apple">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-SwiftUI%20%2B%20AppKit-F05138?logo=swift&logoColor=white">
  <img alt="No dependencies" src="https://img.shields.io/badge/dependencies-none-2ea44f">
</p>

<p align="center">
  <img src="docs/images/selection.png" alt="Selecting an area, with resize handles, size label and capture toolbar">
</p>

> This app is unrelated to the SnapKit Auto Layout library for Swift.

## Features

| | |
|---|---|
| **Precise selection** | Frozen screen, pixel magnifier, eight resize handles, size readout, nudging with arrow keys |
| **Smart capture** | Highlights the window or interface element under the pointer |
| **Scrolling capture** | Drag over an area, then scroll as far as you like while a live preview grows |
| **Screen recording** | Record an area or the whole screen to MP4, trim it, then export a GIF |
| **Multiple displays** | Drag a selection across screens, or capture all of them at once |
| **Editor** | Movable, resizable annotations and editable text, plus crop, blur, pixelate and solid redaction |
| **Beautify** | Gradient backgrounds, padding, rounded corners, shadows and window frames |
| **Pin on top** | Keep a screenshot floating above your other windows |
| **Color picker** | Copy the hex code of any pixel |
| **History** | Private, local, searchable by app or by the text in the picture, with automatic expiry |
| **Text extraction** | Drag over words and they open as text at once, with no screenshot kept; on-device OCR through Apple's Vision framework |
| **Workflows** | Chain capture, styling, saving and opening an app behind one shortcut |
| **Private by design** | No account, telemetry, cloud service or third-party code |

## A closer look

### Freeze and magnify

The screen holds still while you select, so menus, tooltips and video frames can be captured exactly as they were. A magnifier shows the pixels under the pointer and their color; press <kbd>C</kbd> to copy the hex code.

<p align="center"><img src="docs/images/magnifier.png" width="520" alt="Magnifier showing pixels next to the crosshair"></p>

Window Capture takes the live window. **Pick Color** in the menu uses the system color sampler. Freezing can be turned off in **Settings → Capture**.

### Two or more displays

- Drag from one screen onto the next; each shows its part of the selection, and you can adjust it from either side.
- Press <kbd>A</kbd> while selecting to take every display.
- **Fullscreen Capture** includes all displays. To capture only the one under the pointer, change it in **Settings → Capture**.
- Displays are placed as arranged in System Settings. Mixed sharpness is saved at the sharpest display's density, and gaps between differently sized screens are transparent (black in JPEG).
- Recording and scrolling capture stay on one display.

### Smart capture

Hover to highlight, click to capture. Press <kbd>Tab</kbd> to grow the selection to the next larger part, or drag to draw your own.

Smart capture uses what the app says about its own interface, and where an app describes only a large area it looks at the picture itself to find a smaller block: a card, an image, a paragraph, a sidebar. That second step also works without Accessibility access, but it is a best guess from edges and spacing, so it can pick a block you did not intend. Tab walks outwards through the alternatives.

SnapKit asks apps built on Chromium or Electron to describe their contents, as screen readers do. That stays on until the app is quit and can make that app a little slower.

<img src="docs/images/smart.png" alt="Smart capture highlighting an element">

### Scrolling capture

Choose **Scroll** and drag over the scrolling content. Capture starts as soon as you release the mouse. When the panel appears, scroll at your own pace, as far as you like, then press **Done**.

<img src="docs/images/scrolling.png" alt="Scrolling capture panel with a live preview">

- Fixed headers, footers and sidebars inside the selection are recognised, so bars appear once.
- Scrolled too far? Scroll back up and the extra part is removed. Scroll down again to continue.
- Frames are streamed continuously, so brisk scrolling is followed. A jump of nearly a whole selection height between frames can still lose it; a taller selection allows faster scrolling.
- Exactly the area you drew is captured, as it appears on screen, so keep other windows from covering it.
- Playing videos and animated pictures are tolerated while the rest of the selection gives enough to line up on.
- If it loses its place, scroll back a little and capture resumes. Frames already captured are kept.

A selection filled mostly with video, or with perfectly repeating patterns, can still defeat alignment.

### Extract text

Choose **Text**, drag over the words, and let go. They are read on your Mac, copied to the clipboard and opened in a text window. No picture is saved, copied or added to history.

### Screen recording

Choose **Record** in the capture toolbar or **Record Screen** in the menu. Drag an area, click a window, or press <kbd>Tab</kbd> for the whole screen, then press **Start Recording**. Press **Stop** (or the shortcut again) and the MP4 lands in your save folder, with **Export GIF** one click away.

- **Trim** on the result panel, or **Trim a Video…** in the menu, opens the macOS trim bar. Drag the yellow handles and press Trim. A new file is saved and the original is kept.
- A window selection records that area of the screen; it does not follow the window if it moves.
- No audio is recorded.
- GIF export covers recordings up to 60 seconds, at most 800 pixels on the long side.

### Floating preview

Copy, save, edit, pin, extract text or drag the image straight into another app. A pinned picture floats above other windows; drag it anywhere, resize it from its edges, and right-click for opacity. Pinned pictures are left out of your captures.

<p align="center"><img src="docs/images/preview.png" width="456" alt="Floating preview thumbnail"></p>

### Editor

<img src="docs/images/editor.png" alt="Screenshot editor with a selected text annotation and size preview">

- **Text:** a faded preview under the pointer shows the size before you click. Type directly on the picture; <kbd>Return</kbd> finishes and <kbd>⇧</kbd> <kbd>Return</kbd> adds a line. Click placed text to edit it again.
- **Typeface:** Rounded by default, with Modern, Serif, Handwritten and Mono, all built into macOS. Your choice is remembered, and selected text can be restyled.
- **Move and resize:** drag any annotation to move it, or drag its dots to resize. Dragging the dot on text changes the font size.
- **Change later:** color, size and strength controls apply to the selected annotation. <kbd>⌫</kbd> deletes it, arrow keys nudge it, and undo covers every change.
- Annotations stay editable while the editor is open. Copies and saved files are flattened.

Turn on **Beautify** to present a capture:

<img src="docs/images/beautify.png" alt="Capture on a gradient background with a window frame">

### History and settings

<img src="docs/images/history.png" alt="Capture history grouped by day">

<img src="docs/images/settings.png" alt="Capture settings">

<sub>All pictures use made-up sample content and are generated by <code>Scripts/render-docs.sh</code>.</sub>

## Install

You need a Mac running macOS 15 or later, and Xcode. There is no packaged download yet.

```bash
git clone https://github.com/KristyzZ/snapkit-macos.git
```

```bash
cd snapkit-macos
```

```bash
./Scripts/build.sh
```

```bash
open build/Build/Products/Release/SnapKit.app
```

The build is a universal (Apple silicon and Intel) app with local ad hoc signing. macOS ties privacy permissions to the signature, so if you rebuild often, sign with your own certificate to keep them:

```bash
SNAPKIT_SIGN_IDENTITY='Apple Development' ./Scripts/build.sh
```

### Permissions

| Permission | Needed for |
|---|---|
| Screen Recording | All capture. Required. |
| Accessibility | Element detection in Smart Capture. Optional. |

Grant both in **System Settings → Privacy & Security**, or from SnapKit's **Settings → Permissions**. macOS may ask you to relaunch the app.

## Shortcuts

All default shortcuts use <kbd>⌘</kbd> <kbd>⇧</kbd> <kbd>⌥</kbd> plus a number, or <kbd>R</kbd> for recording. Change them in **Settings → Shortcuts**.

| Key | Action | Key | Action |
|---|---|---|---|
| 1 | Smart Capture | 6 | Extract Text |
| 2 | Region Capture | 7 | Capture History |
| 3 | Window Capture | 8 | Edit Last Screenshot |
| 4 | Fullscreen Capture | 9 | Toggle copy / copy and save |
| 0 | Scrolling Capture (press again to finish) | R | Record screen (press again to stop) |

While selecting:

| Key | Action |
|---|---|
| <kbd>Return</kbd> | Capture the selection |
| <kbd>Esc</kbd> | Cancel |
| <kbd>⇧</kbd> drag | Square selection |
| <kbd>Space</kbd> while dragging | Move the selection being drawn |
| Arrow keys | Nudge by 1 point, or 10 with <kbd>⇧</kbd> |
| <kbd>Tab</kbd> | Expand to the enclosing element (Smart) |
| <kbd>Space</kbd> | Detect again |
| <kbd>A</kbd> | Select all displays |
| <kbd>C</kbd> | Copy the color under the pointer |

## Privacy

- Everything stays on your Mac. SnapKit has no networking code of its own.
- History is stored in `~/Library/Application Support/dev.local.snapkit/History/` and expires after seven days by default. The files are ordinary private files, not separately encrypted.
- For text search, the words recognized in each history capture are stored beside it as plain text. They are deleted with the capture, or all at once when you turn search off in **Settings → History**.
- The frozen screen used while selecting stays in memory and is discarded after the capture.
- Saved screenshots go only where you choose, and history cleanup never touches them.
- **Solid redaction** replaces pixels. Blur and pixelation are not secure. The unredacted original remains in history until it expires or you delete it.
- ChatGPT and Discord integration copies the image and opens the app. You paste and send it yourself.

## Development

```bash
./Scripts/test.sh
```

Tests use synthetic images and temporary storage. They never read your screen or clipboard.

With Screen Recording granted to the built app, this scrolls a synthetic window down and partly back, then checks the stitched result:

```bash
open -n -W build/Build/Products/Release/SnapKit.app --args --verify-live-scroll "$PWD/build/live-scroll.json"
```

This drives the editor, frozen selection, Accessibility lookup, pinned picture and recorder using only SnapKit's own windows. It takes about 30 seconds and moves the pointer:

```bash
open -n -W build/Build/Products/Release/SnapKit.app --args --verify-tools "$PWD/build/tools"
```

More detail: [Architecture](ARCHITECTURE.md) · [Verification](VERIFICATION.md) · [Roadmap](ROADMAP.md) · [Changelog](CHANGELOG.md)

## Status

Version 0.4.0, in development. Recording and scrolling capture are limited to one display at a time. Intel hardware, macOS 15, real multiple-monitor setups and third-party apps with unusual scrolling still need testing.
