# Ardestan IDE (Flutter)

Flutter port of the Java Swing Ardestan IDE: a Pd/Max-style visual
patching environment for Arduino/ESP32. It uses the pure-Dart core
package in `../` (`package:ardestan`) for the patch model, class
database, Arduino sketch generation, PDF export and the arduino-cli
wrapper. It is a plain, faithful port only: no PlatformIO, no other toolchains.

## Run

```sh
cd app
../tooling/flutter/bin/flutter pub get --offline
../tooling/flutter/bin/flutter run -d linux    # or windows / macos
```

Desktop only: the core package uses `dart:io` (files, arduino-cli
processes), so the web scaffold does not build a working IDE.
`arduino-cli` must be installed separately (on the PATH, or set its
path in File > Preferences); the IDE reports a clear error in the
Message console when it cannot be run.

## Assets

The canonical assets live in `../assets` (`classinfo/`, `help/`,
`arduino/`). Flutter cannot bundle files outside the app directory,
so a copy is kept in `app/assets/` and declared in `pubspec.yaml`.
At runtime the filesystem copy (`../assets`, found by walking up from
the cwd / executable) is preferred, so editing `../assets` takes
effect without rebuilding. The bundled copy is the fallback: the
class database and help patches load via `rootBundle`, and the
Arduino templates are extracted to a temp directory for the sketch
generator. If you change files under `app/assets/`, regenerate
`lib/src/bundled_assets.dart` (the list of bundled asset keys).

## Editing

Menus mirror the Java IDE (File / Edit / Put / Project / Tools /
Help), including accelerators: Ctrl/Cmd+1 object box, Ctrl/Cmd+2
comment box, Ctrl/Cmd+B build, Ctrl/Cmd+R build and upload,
Ctrl/Cmd+O open project, Ctrl/Cmd+Shift+O open patch.

- Click a box/comment to select (Shift-click to add), drag to move.
- Drag from an outlet (bottom of a box) to an inlet (top) to connect.
- Click a connection to select it; Delete removes the selection.
- Double-click a box/comment to edit its text. Invalid objects get a
  red dashed border, as in Java.
- Drag empty canvas to pan, Shift+drag for rubber-band selection,
  wheel to pan, Ctrl+wheel or Ctrl+= / Ctrl+- to zoom.
- Undo/redo, cut/copy/paste (internal connections preserved),
  select all.
- File dialogs are simple path-entry dialogs (no file_picker
  dependency; the app builds fully offline).

## Projects and build

Project > New/Open Project works with `.arp` files; the left pane
lists the project's `.ard` patches. `.ard` subpatches and `.aud`
user-defined objects in the project directory are registered as
object classes. Build (Project menu) saves the patch, generates the
Arduino sketch into `<projectDir>/<projectName>/`, and compiles it
with arduino-cli for the selected board (Tools > Board / Port /
Select Connected Board); Build and Upload also uploads. The Board and
Library managers search/install via arduino-cli. All output goes to
the Message console at the bottom.

## Known gaps vs the Java IDE

- Single patch window (Java has tabbed editors); no tab drag/drop.
- No built-in text editor for `.aud`/header/cpp files, and the
  project pane has no rename/duplicate/delete.
- Comment color/font editing is not exposed (colored comments from
  files render correctly).
- Preferences (arduino-cli path, additional URLs) are not persisted
  between runs.
