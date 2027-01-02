# ArdestanIDE

**Version 1.0.0**

Ardestan is a Pd/Max-style patching IDE for Arduino/ESP32: place
object boxes on a canvas, connect them with cords, and Ardestan
generates readable Arduino C++ and compiles/uploads it with
arduino-cli. It is aimed at design and art students learning
interaction design, and at anyone who wants to prototype physical
computing pieces without writing C++ by hand.

This repository is the **main (Flutter) version**. The original
Java/Swing version is the legacy version — still supported, and
file-compatible (`.arp` / `.ard` / `.arh` / `.aud` are shared) —
in the separate `ArdestanIDE-Java` repository.

- Website / tutorial: https://sites.google.com/view/ardestan-ide
- User manual: `docs/Ardestan-User-Manual.pdf`
- UDO tutorial: `docs/Ardestan-UDO-Tutorial.pdf`

## Features

- 53 built-in objects (timing, arithmetic/comparison/logic/bitwise, GPIO and
  analog I/O, serial, servo, ULN2003 stepper, 74HC595 shift register, tone, …), each with a
  help patch (right-click an object → Help; Help > List All Objects
  shows all 53 on one patch).
- Subpatches and user-defined objects (UDOs written in C++).
- Bundled Examples (File > Examples), grouped into two submenus:
  Basic Tutorials has 17 per-tutorial example
  projects (01 Hello Serial Monitor … 17 Stepper Motor), each a
  single patch with a "Show circuit diagram (PDF)" button embedding
  its circuit diagram; ARDX Compatible has 13 ARDX examples
  (ARDX CIRC-01 Blinking
  LED … ARDX CIRC-13 Vibration, AI-generated patches following the
  ARDX guide wiring), opened read-only like a help file; opening
  one closes the current project (Save / Don't Save / Cancel when
  dirty) and Save routes to Save As. Recent projects live under
  File > Recent Projects.
- Board/library management and compile/upload via arduino-cli,
  built-in Serial Monitor.
- Vector PDF export of patches, generated from the program data
  (not a screen capture).
- Comment headings and readable comment fonts: new comments
  default to Arial (object boxes stay Courier), and a comment
  line starting with `# ` / `## ` / `### ` draws as a bold
  heading at 1.7x / 1.35x / 1.15x the comment size, marker
  hidden (`\#` for a literal `#`), on the canvas and in PDF
  export. The Examples use this for their title and their
  Goal / Wiring / How it works / Try this sections.
- Orthogonal (bent) wires and per-wire jump symbols, drag snapping,
  inline object-name completion.
- Patch images (PNG/JPEG/GIF/WebP, embedded in the `.ard`),
  button annotations (a labelled button embedding an image
  or PDF document: double-click to view/print it), and
  layer order (z) for wires/images/comments/object
  boxes/buttons: Put > Insert Image / Insert Button, corner
  resize, Bring to Front / Send to Back / Bring Forward /
  Send Backward, and a Layers tab in the left sidebar (next
  to Project Explorer) listing every element front-to-back
  for click-selection and drag-and-drop restacking. See
  "Patch images, buttons and layer order" below.
  `examples/tutorial.ard` is a welcome patch whose button
  embeds the tutorial PDF.

## Download

Release zips (Windows) are on the GitHub Releases page. They include
the signed `arduino-cli.exe`, so no separate install is needed.
Note: the Ardestan executable itself is not code-signed yet, so
Windows Smart App Control may block it; see the user manual.

## Build from source (VS Code)

Open **this folder** (the repository root) in VS Code. Recommended
extensions (Dart, Flutter) are in `.vscode/extensions.json`; launch
configurations and tasks are in `.vscode/`.

Requirements: Flutter SDK (Dart 3.10+), and on Windows Visual Studio
with the C++ desktop workload.

```sh
dart pub get            # core package
cd app
flutter pub get         # GUI
flutter run -d windows  # or macos / linux
```

`arduino-cli.exe` is not in git (see
`app/assets/arduino-cli/README.md`): copy it from a Release zip into
`app/assets/arduino-cli/`, or install arduino-cli yourself and set
its path in File > Preferences (on macOS/Linux, PATH is used).

Desktop only: there is no web build (serial ports and native file
dialogs do not work in a browser).

The first GUI build downloads the PDFium library (for in-tab PDF
rendering) through a Dart native-assets hook, so it needs network
access to GitHub; the library is cached under `app/.dart_tool`
afterwards. No Flutter plugin is used, so Windows Developer Mode
is not required.

Dependency note: `app/pubspec.yaml` allows pdfrx_engine `^0.4.5`
because pdfrx_engine 0.4.7 requires meta `^1.18.0` while some
Flutter versions (e.g. 3.38.5) pin meta 1.17.0 in their SDK
packages. On such Flutter, `flutter pub get` resolves
pdfrx_engine 0.4.5 and downgrades the pdfrx_engine/meta entries
in `app/pubspec.lock` locally; newer Flutter resolves 0.4.7 as
recorded in the committed lock file. Both work (the PDF API used
is identical) — please do not commit the locally downgraded
lock file.

## Layout

- `lib/`, `bin/` — core Dart package `ardestan` (patch model,
  generator, PDF export, arduino-cli integration, CLI)
- `app/` — Flutter GUI
- `assets/` — canonical class database, 40 help patches, Arduino
  framework/object templates. `app/assets/{classinfo,help,arduino}`
  are generated copies: edit `assets/` only, then run
  `dart tool/sync_assets.dart` from the root.
- `examples/` — sample patches
- `framework-tests/` — host tests for the Arduino C++ framework
- `docs/` — user manual and UDO tutorial (Markdown + PDF)

## Tests

```sh
dart analyze lib bin test tool
dart test
cd app && flutter analyze && flutter test
```

Verified on real hardware: compile/upload to an Arduino UNO and
Serial Monitor reception, in both this and the Java version.

`shift595 dataPin latchPin clockPin` (AI-generated built-in object) controls one 74HC595: send an integer 0-255 to set its eight outputs.

Bitwise operators `& | ^ << >>` (AI-generated built-in objects, 2027-01-02) work on 32-bit integers (float operands are truncated; the shift count is clamped to 0-31, `>>` is arithmetic); they are also available as `bop band/bor/bxor/shl/shr`.

`counter [initialValue [step]]` (AI-generated built-in object) is a simple Pure Data style counter: a bang outputs the current value and then advances it by the step (default 1); an integer in the left inlet resets it, the right inlet sets the step. `range_counter [max | min max [step]]` (AI-generated built-in object) is the Max style version: it wraps inside [min, max] (default 0-255) and bangs its right outlet on wrap (carry); the middle/right inlets set min/max.

## Pin names

Pin arguments (`ain`, `din`, `din_change`, `dout`, `aout`,
`pin_mode`, `servo`, `tone`, `uln2003`, `shift595`) accept pin names
`D0`-`D69` and `A0`-`A15` as well as plain pin numbers
(e.g. `dout D13`, `pin_mode D13 output`, `ain A1`). `D13` / `A1`
resolve through the board core's macro/constant of the
same name where known (Nano ESP32, common ESP8266 boards,
AVR/SAM/SAMD analog names), so those boards follow their
silkscreen; on cores without D-name definitions (Uno/Mega)
`D13` is pin 13. Boards defining D/A constants that are
not yet whitelisted in ArdestanPin.h fall back to the
numeric D value / an inert A value.

## Patch images, buttons and layer order

Put > Insert Image... (Ctrl+3, centred on the canvas) or the
canvas right-click menu's Insert Image... (at the click) places
a PNG/JPEG/GIF/WebP image on the patch, for diagrams, photos of
the hardware, or documentation next to the objects. Images are
display-only: the sketch generator and validation ignore them.

- Import: the long edge is downscaled to at most 1600 px.
  JPEG/PNG at or under the cap are stored byte-for-byte; GIF/WebP
  (first frame), EXIF-rotated JPEGs and downscaled images are
  re-encoded as PNG (dart:ui has no JPEG encoder). Initial
  placement size is the natural size capped at 400 patch units.
  Identical embedded content is stored once, however many
  placements reference it.
- Editing: click/shift-click/rubber-band select (topmost element
  wins), drag to move (with alignment snapping), corner handles
  resize aspect-locked (Shift for free aspect), Delete,
  Cut/Copy/Paste, Duplicate (Ctrl+D), undo/redo -- all as for
  object boxes.
- Buttons: Put > Insert Button (Image)... / Insert Button
  (PDF)... (or the canvas right-click menu, at the click)
  embeds a document in a 200x28 labelled button (label
  prompted, defaulting to "Show circuit diagram" / "Open
  document (PDF)"). Images follow the patch-image import
  policy above; PDFs are stored as-is. Double-click (or
  right-click > Open) an image button for a fit-to-window
  popup with Print/Close; a PDF button opens a tab in the
  IDE rendering the PDF in the tab (continuous scrolling,
  zoom via toolbar / Edit menu / Ctrl+wheel / Ctrl+=/-,
  fit width / fit page / 100%, page navigation), with
  "Open in system viewer" / Print in the tab toolbar and in
  the File menu (Print PDF, Ctrl+P / Open PDF Externally,
  enabled only while a PDF tab is active; those extract the
  embedded PDF to a temp file for the OS viewer/printer --
  `mspaint /pt` on Windows for images, the shell Print verb
  for PDFs, `lpr` on macOS/Linux). Rendering uses
  pdfrx_engine (pure Dart, no Flutter plugin, so no Windows
  Developer Mode requirement); its pdfium_dart dependency
  downloads PDFium at build time through a Dart
  native-assets hook, so the first build needs network
  access (cached under `app/.dart_tool` afterwards). If a
  PDF cannot be rendered in the tab, the tab falls back to
  document info with the same Open/Print buttons.
  Buttons select/move/
  corner-resize (free, min 60x20)/delete/copy/paste/
  duplicate/undo like images, and are annotation only: the
  generator and validation ignore them.
- Layer order: every wire/image/comment/object box/button
  has an effective z (defaults: wires 0, images 100,
  comments, boxes and buttons 200; a button sits on top of
  a box at equal z). Edit menu / context menu / Ctrl+] / Ctrl+[ (Shift for
  front/back) restack the selection; drawing, hit-testing and
  PDF export all follow the same order.
- Layers tab: the left sidebar's Layers tab (next to Project
  Explorer) lists the current patch's object boxes (box text),
  images (image id), comments (comment text), buttons
  (`Button: <label>`) and wires
  (`src[outlet] -> dest[inlet]`) top-to-bottom, frontmost
  first, each with its effective z. Clicking a row selects the
  element on the canvas and selecting on the canvas highlights
  the row (Shift-click toggles, as on the canvas). Dragging a
  row up/down restacks the patch: the drop normalizes every
  element's z to spaced values (back-to-front 10, 20, 30, ...;
  a value landing on a kind default is stored unset), as one
  undoable, dirty-tracking edit. Dropping a row back where it
  started changes nothing. One row moves at a time.
- File format: canonical key order is instances,
  connections, comments, `images` (`{id, x, y, w, h, z?,
  data}`, only if any), `buttons` (`{id, x, y, w, h, z?,
  label, kind: "image"|"pdf", data, fileName}`, only if
  any), `imageData` (only with images) and
  `attachmentData` (only with buttons) LAST
  (`{"attachment_01": {"mime": ..., "base64": ...}}`), so
  the bulky base64 sits at the end of the file. Each
  element's optional `z` is omitted when unset. A patch
  with no images/buttons writes none of those keys and is
  byte-identical to the pre-image format, so old files load
  and round-trip. Unreferenced/duplicate embedded entries
  are pruned/merged on save; a button/image whose data is
  missing is kept as a placeholder.
- PDF export embeds images in z order (PNG/JPEG/GIF decoded in
  the core package, transparency as an SMask; JPEG embedded
  as-is). A hand-written file carrying WebP (or corrupt/missing
  data) exports a labelled placeholder box instead -- images
  inserted through the app are stored as PNG/JPEG, so they
  always embed. Buttons are drawn in z order, and each
  button's document is appended after the patch page: an
  image attachment as an extra full page (captioned with
  the label/file name) so it prints with the patch, a PDF
  attachment as a note page stating the PDF is embedded in
  the `.ard` file (name/size).

## License

Copyright (c) 2020-2027 Hiroki Nishino. **All Rights Reserved.**
See `LICENSE`. Third-party components (arduino-cli, Flutter/Dart,
ffi, pdfrx_engine/PDFium, …) remain under their own licenses; see
`THIRD-PARTY-NOTICES.md` and the in-app About dialog.

