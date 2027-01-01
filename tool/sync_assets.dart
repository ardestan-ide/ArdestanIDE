/// Syncs the canonical assets into the Flutter app bundle.
///
/// The single source of truth is the repository-root `assets/`
/// directory (`classinfo/`, `help/`, `arduino/`). Flutter cannot bundle
/// files outside the app directory, so `app/assets/<same subdirs>` are
/// GENERATED copies of it, and `app/lib/src/bundled_assets.dart` is a
/// GENERATED key list. Never edit either by hand: edit `assets/` and
/// run, from the repository root:
///
///   dart tool/sync_assets.dart           # copy + regenerate key list
///   dart tool/sync_assets.dart --check   # report drift, write nothing
///
/// `--check` exits non-zero and lists every drifted path when the
/// generated copies, the key list, or the `app/pubspec.yaml` asset
/// coverage do not match the canonical tree. The same invariant is
/// asserted by `app/test/assets_sync_test.dart`, so drift also fails
/// the app tests.
///
/// The one exception is `app/assets/arduino-cli/` (the bundled signed
/// arduino-cli.exe): it is app-only, has no canonical counterpart, is
/// excluded from [bundledAssetKeys], and is never touched here.
///
/// Retired subtrees in [_unbundledDirs] (the old combined
/// `examples/ArdestanTutorialProject/`, superseded by the 17
/// per-tutorial example projects) are likewise excluded from the
/// copies, the key list, and the pubspec coverage check, and neither
/// the canonical copy nor the generated `app/assets/` copy is ever
/// deleted by this tool: the files stay on disk, unbundled, until a
/// human removes them and drops the exclusion.
import 'dart:io';

/// App-only subtree under `app/assets/`; never synced or deleted.
const String _appOnlyDir = 'arduino-cli';

/// Retired canonical subtrees kept on disk but not bundled: excluded
/// from syncing, [bundledAssetKeys], and pubspec coverage, and their
/// `app/assets/` copies are left untouched (never stale-deleted).
const Set<String> _unbundledDirs = <String>{
  'examples/ArdestanTutorialProject',
};

void main(List<String> args) {
  var check = false;
  for (final arg in args) {
    switch (arg) {
      case '--check':
        check = true;
      case '--help':
      case '-h':
        stdout.writeln('Usage: dart tool/sync_assets.dart [--check]');
        stdout.writeln('Syncs assets/ (canonical) into app/assets/ and');
        stdout.writeln('regenerates app/lib/src/bundled_assets.dart.');
        stdout.writeln('--check reports drift and writes nothing.');
        return;
      default:
        stderr.writeln('Unknown argument: $arg');
        stderr.writeln('Usage: dart tool/sync_assets.dart [--check]');
        exitCode = 64;
        return;
    }
  }

  final root = _repoRoot();
  if (root == null) {
    stderr.writeln(
      'Error: could not locate the repository root (a directory '
      'containing assets/ and app/pubspec.yaml) from the script path '
      'or the current directory.',
    );
    exitCode = 1;
    return;
  }

  try {
    exitCode = _run(root, check: check);
  } on FileSystemException catch (e) {
    stderr.writeln('Error: $e');
    exitCode = 1;
  }
}

/// Repository root: the parent of this script's `tool/` directory,
/// falling back to searching upwards from the current directory.
Directory? _repoRoot() {
  bool isRoot(Directory dir) =>
      Directory('${dir.path}/assets').existsSync() &&
      File('${dir.path}/app/pubspec.yaml').existsSync();

  if (Platform.script.isScheme('file')) {
    final scriptDir = File(Platform.script.toFilePath()).parent;
    if (isRoot(scriptDir.parent)) return scriptDir.parent.absolute;
  }
  var dir = Directory.current.absolute;
  while (true) {
    if (isRoot(dir)) return dir;
    final parent = dir.parent;
    if (parent.path == dir.path) return null;
    dir = parent;
  }
}

/// Relative paths (posix separators) of every file and directory under
/// [base], excluding the [excludePrefixes] subtrees (the app-only
/// [_appOnlyDir] and the retired [_unbundledDirs]). Non-file/
/// non-directory entities (links etc.) are reported in [problems]
/// instead of being followed.
({Set<String> files, Set<String> dirs}) _tree(
  Directory base, {
  required Set<String> excludePrefixes,
  required List<String> problems,
  required String label,
}) {
  final files = <String>{};
  final dirs = <String>{};
  if (!base.existsSync()) return (files: files, dirs: dirs);
  for (final entity in base.listSync(recursive: true, followLinks: false)) {
    final rel = _relative(entity.path, base.path);
    if (excludePrefixes.any(
      (prefix) => rel == prefix || rel.startsWith('$prefix/'),
    )) {
      continue;
    }
    if (entity is File) {
      files.add(rel);
    } else if (entity is Directory) {
      dirs.add(rel);
    } else {
      problems.add('$label: unsupported entity (link?): $rel');
    }
  }
  return (files: files, dirs: dirs);
}

String _relative(String path, String base) {
  var rel = path.substring(base.length);
  if (rel.startsWith('/') || rel.startsWith(r'\')) rel = rel.substring(1);
  return rel.replaceAll(r'\', '/');
}

String _join(String base, String relPosix) =>
    '$base/${relPosix.replaceAll('/', Platform.pathSeparator)}';

bool _sameBytes(File a, File b) {
  if (a.lengthSync() != b.lengthSync()) return false;
  final aBytes = a.readAsBytesSync();
  final bBytes = b.readAsBytesSync();
  for (var i = 0; i < aBytes.length; i++) {
    if (aBytes[i] != bBytes[i]) return false;
  }
  return true;
}

/// A Dart single-quoted string literal for [value]. Control
/// characters are escaped too: a filename containing a newline
/// used to generate an unterminated string literal in
/// bundled_assets.dart while --check still reported "in sync"
/// (audit M12).
String _dartStringLiteral(String value) {
  final buf = StringBuffer("'");
  for (final unit in value.codeUnits) {
    switch (unit) {
      case 0x5C:
        buf.write(r'\\');
      case 0x27:
        buf.write(r"\'");
      case 0x24:
        buf.write(r'\$');
      case 0x0A:
        buf.write(r'\n');
      case 0x0D:
        buf.write(r'\r');
      case 0x09:
        buf.write(r'\t');
      default:
        if (unit < 0x20 || unit == 0x7F) {
          buf.write('\\u{${unit.toRadixString(16)}}');
        } else {
          buf.writeCharCode(unit);
        }
    }
  }
  buf.write("'");
  return buf.toString();
}

/// The exact contents `app/lib/src/bundled_assets.dart` must have for
/// the given canonical relative file paths.
String _bundledAssetsSource(List<String> canonicalFiles) {
  final keys = canonicalFiles.map((rel) => 'assets/$rel').toList()..sort();
  final buffer = StringBuffer()
    ..writeln('// GENERATED by tool/sync_assets.dart -- do not edit.')
    ..writeln('//')
    ..writeln('// Asset keys bundled with the app: generated copies of the')
    ..writeln('// canonical ../assets tree (see tool/sync_assets.dart).')
    ..writeln('// The app-only assets/arduino-cli/arduino-cli.exe is not')
    ..writeln('// listed here; its key is hardcoded in assets.dart.')
    ..writeln('// To change this list, edit ../assets and run, from the')
    ..writeln('// repository root: dart tool/sync_assets.dart')
    ..writeln('const List<String> bundledAssetKeys = <String>[');
  for (final key in keys) {
    buffer.writeln('  ${_dartStringLiteral(key)},');
  }
  buffer.writeln('];');
  return buffer.toString();
}

/// Asset entries declared in `app/pubspec.yaml`, e.g.
/// `assets/classinfo/`. Parsed line-wise; that is all the coverage
/// check below needs.
List<String> _pubspecAssetEntries(File pubspec) {
  // Unquoted, single- or double-quoted entries, each with an
  // optional trailing comment: `- "assets/sub/"` is valid YAML
  // and used to be reported as not covered (audit M12).
  final entryPattern = RegExp(r'^\s*-\s+(?:' +
      '"(assets/[^"]+)"' +
      r"|'(assets/[^']+)'|(assets/\S+))\s*(?:#.*)?$");
  return <String>[
    for (final line in pubspec.readAsLinesSync())
      if (entryPattern.firstMatch(line) case final match?)
        match.group(1) ?? match.group(2) ?? match.group(3)!,
  ];
}

int _run(Directory root, {required bool check}) {
  final canonicalDir = Directory('${root.path}/assets');
  final appAssetsDir = Directory('${root.path}/app/assets');
  final bundledFile = File('${root.path}/app/lib/src/bundled_assets.dart');
  final pubspecFile = File('${root.path}/app/pubspec.yaml');

  final problems = <String>[];
  final canonical = _tree(
    canonicalDir,
    excludePrefixes: _unbundledDirs,
    problems: problems,
    label: 'assets',
  );
  final app = _tree(
    appAssetsDir,
    excludePrefixes: <String>{_appOnlyDir, ..._unbundledDirs},
    problems: problems,
    label: 'app/assets',
  );

  // Canonical layout invariants: only subdirectories at the top level
  // (a top-level file could not be told apart from an app-only file
  // when stale), and the app-only name is reserved.
  final canonicalTopDirs = <String>{
    for (final dir in canonical.dirs)
      if (!dir.contains('/')) dir,
  };
  for (final file in canonical.files) {
    if (!file.contains('/')) {
      problems.add(
        'assets/$file: top-level files are not supported; '
        'put it in a subdirectory of assets/',
      );
    }
  }
  if (canonicalTopDirs.contains(_appOnlyDir)) {
    problems.add(
      'assets/$_appOnlyDir: name is reserved for the app-only '
      'app/assets/$_appOnlyDir/',
    );
  }
  // Paths differing only in letter case collide on the
  // case-insensitive filesystems that are the Windows/macOS
  // defaults (audit S1): Foo/ and foo/ cannot both be synced.
  void checkCaseCollisions(Set<String> files, Set<String> dirs, String label) {
    final byLower = <String, String>{};
    for (final rel in [...dirs, ...files]) {
      final previous = byLower[rel.toLowerCase()];
      if (previous != null && previous != rel) {
        problems.add(
          '$label/$rel: differs only in letter case from '
          '$label/$previous; they collide on case-insensitive '
          'filesystems',
        );
      } else {
        byLower[rel.toLowerCase()] = rel;
      }
    }
  }

  checkCaseCollisions(canonical.files, canonical.dirs, 'assets');
  checkCaseCollisions(app.files, app.dirs, 'app/assets');

  final canonicalFiles = canonical.files.toList()..sort();

  // Drift between the canonical tree and the generated copies.
  final missing = <String>[]; // canonical, absent in app/assets
  final differing = <String>[]; // present in both, bytes differ
  final stale = <String>[]; // in a generated subdir, not canonical
  final unknownTopLevel = <String>[]; // app-only-looking, not arduino-cli
  for (final rel in canonicalFiles) {
    final copy = File(_join(appAssetsDir.path, rel));
    if (!app.files.contains(rel)) {
      missing.add(rel);
    } else if (!_sameBytes(File(_join(canonicalDir.path, rel)), copy)) {
      differing.add(rel);
    }
  }
  // Unknown top-level directories are reported once, as a directory,
  // not once per file inside them.
  final unknownTopDirs = <String>{
    for (final dir in app.dirs)
      if (!dir.contains('/') && !canonicalTopDirs.contains(dir)) dir,
  };
  for (final rel in app.files.toList()..sort()) {
    if (canonical.files.contains(rel)) continue;
    final top = rel.split('/').first;
    if (canonicalTopDirs.contains(top)) {
      stale.add(rel);
    } else if (!unknownTopDirs.contains(top)) {
      unknownTopLevel.add(rel);
    }
  }
  final missingDirs = canonical.dirs.difference(app.dirs).toList()..sort();
  final staleDirs = <String>[
    for (final dir in app.dirs.difference(canonical.dirs))
      if (canonicalTopDirs.contains(dir.split('/').first)) dir,
  ]..sort();
  unknownTopLevel.addAll(unknownTopDirs.map((dir) => '$dir/'));
  unknownTopLevel.sort();

  // Generated key list drift.
  final expectedBundled = _bundledAssetsSource(canonicalFiles);
  final bundledDrift = !bundledFile.existsSync() ||
      bundledFile.readAsStringSync() != expectedBundled;

  // Every canonical file must be covered by a pubspec asset entry,
  // otherwise it would silently not be bundled. This tool does not
  // edit pubspec.yaml; a new canonical subdirectory needs a manual
  // entry there.
  final pubspecEntries = _pubspecAssetEntries(pubspecFile);
  final uncovered = <String>[
    for (final rel in canonicalFiles)
      if (!pubspecEntries.any(
        (entry) =>
            entry == 'assets/$rel' ||
            (entry.endsWith('/') && 'assets/$rel'.startsWith(entry)),
      ))
        rel,
  ];

  if (check) {
    final drift = <String>[
      ...problems,
      for (final rel in missing) 'missing in app/assets: $rel',
      for (final rel in differing) 'differs from assets/$rel: app/assets/$rel',
      for (final rel in stale) 'stale in app/assets (not in assets/): $rel',
      for (final rel in missingDirs) 'missing directory: app/assets/$rel/',
      for (final rel in staleDirs) 'stale directory: app/assets/$rel/',
      for (final rel in unknownTopLevel)
        'unknown app-only entry (not in assets/, not $_appOnlyDir/): '
            'app/assets/$rel',
      if (bundledDrift) 'out of date: app/lib/src/bundled_assets.dart',
      for (final rel in uncovered)
        'not covered by app/pubspec.yaml flutter assets: assets/$rel',
    ];
    if (drift.isEmpty) {
      stdout.writeln(
        'assets in sync: ${canonicalFiles.length} files, '
        'app/assets copies and bundledAssetKeys match assets/.',
      );
      return 0;
    }
    stderr.writeln('Asset drift (${drift.length}):');
    for (final line in drift) {
      stderr.writeln('  $line');
    }
    stderr.writeln(
      'Fix: edit assets/ only, then run: dart tool/sync_assets.dart',
    );
    return 1;
  }

  if (problems.isNotEmpty) {
    for (final problem in problems) {
      stderr.writeln('Error: $problem');
    }
    return 1;
  }

  // Sync: copy missing/differing, delete stale inside generated
  // subdirectories, prune their now-empty stale directories. Unknown
  // top-level entries, app/assets/arduino-cli/, and the retired
  // _unbundledDirs copies are left untouched.
  var copied = 0;
  for (final rel in [...missing, ...differing]) {
    final dest = File(_join(appAssetsDir.path, rel));
    dest.parent.createSync(recursive: true);
    File(_join(canonicalDir.path, rel)).copySync(dest.path);
    copied++;
  }
  for (final rel in missingDirs) {
    Directory(_join(appAssetsDir.path, rel)).createSync(recursive: true);
  }
  for (final rel in stale) {
    File(_join(appAssetsDir.path, rel)).deleteSync();
  }
  // Deepest first so parents become empty before they are pruned.
  final prunable = staleDirs.toList()
    ..sort((a, b) => b.split('/').length.compareTo(a.split('/').length));
  for (final rel in prunable) {
    final dir = Directory(_join(appAssetsDir.path, rel));
    if (dir.existsSync() && dir.listSync().isEmpty) dir.deleteSync();
  }

  var regenerated = false;
  if (bundledDrift) {
    bundledFile.writeAsStringSync(expectedBundled);
    regenerated = true;
  }

  stdout.writeln(
    'assets synced: ${canonicalFiles.length} canonical files, '
    '$copied copied, ${stale.length} stale deleted, '
    'bundled_assets.dart ${regenerated ? 'regenerated' : 'unchanged'}.',
  );

  var failed = false;
  for (final rel in unknownTopLevel) {
    stderr.writeln(
      'Error: unknown app-only entry left untouched: app/assets/$rel '
      '(move it into assets/ or remove it; only $_appOnlyDir/ may be '
      'app-only)',
    );
    failed = true;
  }
  for (final rel in uncovered) {
    stderr.writeln(
      'Error: assets/$rel is not covered by app/pubspec.yaml flutter '
      'assets; add its directory there or it will not be bundled.',
    );
    failed = true;
  }
  return failed ? 1 : 0;
}
