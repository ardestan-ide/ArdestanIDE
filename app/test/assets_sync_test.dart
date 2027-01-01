import 'dart:io';

import 'package:ardestan_app/src/bundled_assets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Guards the single-source asset layout: the repository-root
/// `assets/` tree is canonical, `app/assets/{classinfo,help,arduino}`
/// are generated copies of it, and `bundledAssetKeys` is a generated
/// key list (see `tool/sync_assets.dart`). Drift fails here instead of
/// silently shipping a stale class database, help patch, or Arduino
/// template. The one exception is the app-only
/// `app/assets/arduino-cli/` (bundled signed arduino-cli.exe), which
/// has no canonical counterpart and is excluded throughout. The retired
/// `examples/ArdestanTutorialProject/` subtree (superseded by the 17
/// per-tutorial examples, kept on disk unbundled; see
/// `tool/sync_assets.dart`) is excluded from both trees likewise.
///
/// Fix drift by editing `assets/` only, then running from the
/// repository root: `dart tool/sync_assets.dart`
/// Retired, unbundled subtree excluded from both trees (kept in
/// step with `_unbundledDirs` in `tool/sync_assets.dart`).
const String _unbundledPrefix = 'examples/ArdestanTutorialProject';

bool _isUnbundled(String rel) =>
    rel == _unbundledPrefix || rel.startsWith('$_unbundledPrefix/');

void main() {
  late Directory root;
  late Map<String, File> canonicalFiles;
  late Map<String, File> appFiles;
  late Set<String> canonicalDirs;
  late Set<String> appDirs;

  Map<String, File> filesUnder(Directory base, {bool excludeCli = false}) {
    final result = <String, File>{};
    for (final entity in base.listSync(recursive: true, followLinks: false)) {
      if (entity is! File) continue;
      final rel = _relative(entity.path, base.path);
      if (excludeCli && rel.startsWith('arduino-cli/')) continue;
      if (_isUnbundled(rel)) continue;
      result[rel] = entity;
    }
    return result;
  }

  Set<String> dirsUnder(Directory base, {bool excludeCli = false}) {
    final result = <String>{};
    for (final entity in base.listSync(recursive: true, followLinks: false)) {
      if (entity is! Directory) continue;
      final rel = _relative(entity.path, base.path);
      if (excludeCli &&
          (rel == 'arduino-cli' || rel.startsWith('arduino-cli/'))) {
        continue;
      }
      if (_isUnbundled(rel)) continue;
      result.add(rel);
    }
    return result;
  }

  setUpAll(() {
    root = _repoRoot();
    canonicalFiles = filesUnder(Directory('${root.path}/assets'));
    appFiles = filesUnder(
      Directory('${root.path}/app/assets'),
      excludeCli: true,
    );
    canonicalDirs = dirsUnder(Directory('${root.path}/assets'));
    appDirs = dirsUnder(Directory('${root.path}/app/assets'), excludeCli: true);
  });

  const fix = 'Edit assets/ only, then run: dart tool/sync_assets.dart';

  test('app/assets copies match the canonical assets tree', () {
    final canonical = canonicalFiles.keys.toSet();
    final app = appFiles.keys.toSet();
    expect(
      app.difference(canonical).toList()..sort(),
      isEmpty,
      reason: 'stale/unknown files in app/assets. $fix',
    );
    expect(
      canonical.difference(app).toList()..sort(),
      isEmpty,
      reason: 'canonical files missing from app/assets. $fix',
    );
    expect(appDirs, canonicalDirs, reason: 'directory trees differ. $fix');

    final differing = <String>[
      for (final rel in canonical)
        if (!_sameBytes(canonicalFiles[rel]!, appFiles[rel]!)) rel,
    ]..sort();
    expect(
      differing,
      isEmpty,
      reason: 'app/assets copies differ from assets/. $fix',
    );
  });

  test('bundledAssetKeys match the canonical files', () {
    final expected = canonicalFiles.keys.map((rel) => 'assets/$rel').toList()
      ..sort();
    expect(
      bundledAssetKeys,
      expected,
      reason: 'bundled_assets.dart is generated. $fix',
    );
    expect(
      bundledAssetKeys.toSet(),
      hasLength(bundledAssetKeys.length),
      reason: 'duplicate bundled asset keys',
    );
  });

  test('every canonical file is covered by app/pubspec.yaml assets', () {
    final pubspec = File('${root.path}/app/pubspec.yaml').readAsLinesSync();
    final entryPattern = RegExp(r'^\s*-\s+(assets/\S+)\s*$');
    final entries = <String>[
      for (final line in pubspec)
        if (entryPattern.firstMatch(line) case final match?) match.group(1)!,
    ];
    final uncovered = <String>[
      for (final rel in canonicalFiles.keys)
        if (!entries.any(
          (entry) =>
              entry == 'assets/$rel' ||
              (entry.endsWith('/') && 'assets/$rel'.startsWith(entry)),
        ))
          rel,
    ]..sort();
    expect(
      uncovered,
      isEmpty,
      reason:
          'not bundled by app/pubspec.yaml; add the directory to its '
          'flutter assets list',
    );
  });
}

/// Repository root, searched upwards from the test working directory
/// (`app/` under `flutter test`): the directory holding both the
/// canonical `assets/` and the generated `app/assets/` copies.
Directory _repoRoot() {
  var dir = Directory.current.absolute;
  while (true) {
    if (Directory('${dir.path}/assets/classinfo').existsSync() &&
        Directory('${dir.path}/app/assets').existsSync() &&
        File('${dir.path}/tool/sync_assets.dart').existsSync()) {
      return dir;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) {
      fail(
        'could not locate repository root (assets/ + app/assets/ + '
        'tool/sync_assets.dart) above ${Directory.current.path}',
      );
    }
    dir = parent;
  }
}

String _relative(String path, String base) {
  var rel = path.substring(base.length);
  if (rel.startsWith('/') || rel.startsWith(r'\')) rel = rel.substring(1);
  return rel.replaceAll(r'\', '/');
}

bool _sameBytes(File a, File b) {
  if (a.lengthSync() != b.lengthSync()) return false;
  final aBytes = a.readAsBytesSync();
  final bBytes = b.readAsBytesSync();
  for (var i = 0; i < aBytes.length; i++) {
    if (aBytes[i] != bBytes[i]) return false;
  }
  return true;
}
