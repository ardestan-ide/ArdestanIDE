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

- 45 built-in objects (timing, arithmetic/comparison/logic, GPIO and
  analog I/O, serial, servo, ULN2003 stepper, tone, …), each with a
  help patch (right-click an object → Help; Help > List All Objects
  shows all 45 on one patch).
- Subpatches and user-defined objects (UDOs written in C++).
- Board/library management and compile/upload via arduino-cli,
  built-in Serial Monitor.
- Vector PDF export of patches, generated from the program data
  (not a screen capture).
- Orthogonal (bent) wires and per-wire jump symbols, drag snapping,
  inline object-name completion.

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

## Layout

- `lib/`, `bin/` — core Dart package `ardestan` (patch model,
  generator, PDF export, arduino-cli integration, CLI)
- `app/` — Flutter GUI
- `assets/` — canonical class database, 36 help patches, Arduino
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

## License

Copyright (c) 2020-2027 Hiroki Nishino. **All Rights Reserved.**
See `LICENSE`. Third-party components (arduino-cli, Flutter/Dart,
ffi, …) remain under their own licenses; see
`THIRD-PARTY-NOTICES.md` and the in-app About dialog.
