# Third-Party Notices

Ardestan IDE itself is Copyright (c) 2020-2027 Hiroki Nishino.
All Rights Reserved. The components below are not part of Ardestan
and remain under their own licenses.

## arduino-cli
Copyright Arduino SA and contributors. Licensed under the GNU
General Public License v3.0 (GPL-3.0). Ardestan invokes arduino-cli
as a separate program. Source: https://github.com/arduino/arduino-cli
License: https://www.gnu.org/licenses/gpl-3.0.html

## Flutter and Dart
Copyright Google LLC and contributors. BSD 3-Clause License.
https://flutter.dev / https://dart.dev

## ffi (Dart package)
Copyright the Dart project authors. BSD 3-Clause License.
https://pub.dev/packages/ffi

## pdfrx_engine and pdfium_dart (Dart packages)
Copyright (c) 2018 Takashi Kawasaki (@espresso3389). MIT License.
Used to render embedded PDFs inside their tab. These are pure-Dart
packages (no Flutter plugin); their transitive pure-Dart
dependencies remain under their own licenses (see pubspec.lock).
https://pub.dev/packages/pdfrx_engine
https://pub.dev/packages/pdfium_dart

## PDFium
Copyright the Chromium/PDFium authors. BSD 3-Clause License.
The PDFium shared library is downloaded at build time by the
pdfium_dart native-assets hook from the bblanchon/pdfium-binaries
releases (packaging Copyright (c) Benoit Blanchon, MIT License)
and bundled with the app; it is not stored in this repository.
PDFium itself includes third-party components under their own
licenses (see the licenses/ directory in the pdfium-binaries
release archive).
https://pdfium.googlesource.com/pdfium/
https://github.com/bblanchon/pdfium-binaries

## Java version libraries (for reference)
The legacy Java version uses Gson (Apache License 2.0), jSerialComm
(GNU Lesser General Public License), RSyntaxTextArea (BSD 3-Clause),
Apache Commons Lang (Apache License 2.0), and DnDTabbedPane by
Atsuhiro Terai (MIT). See the Java repository's THIRD-PARTY-NOTICES.md.

Full license texts are available from the projects above. This file
is a summary notice, not a substitute for those texts.
