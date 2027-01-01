import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

/// System font family enumeration for the comment dialog (Java
/// `GraphicsEnvironment.getAllFonts()` in CommentBoxDialog).
///
/// Java lists every face name (e.g. "Arial Bold"); Flutter's
/// `fontFamily` resolves family names, so this enumerates family
/// names instead: the `name` table's preferred-family (ID 16) or
/// family (ID 1) record of each installed font file. Sources, in
/// order, with no new dependencies:
///
/// - Linux: `fc-list : family` when fontconfig is present (it
///   knows every configured font directory), else a scan of the
///   usual font directories.
/// - Windows / macOS: a scan of the system and per-user font
///   directories, reading only each file's table directory and
///   `name` table (never the whole file, so large .ttc
///   collections stay cheap). On Windows, if the scan finds
///   nothing, the Fonts registry key is read via `reg query`.
///
/// Any failure (no fontconfig, unreadable directories, unknown
/// platform) yields [fallbackCommentFonts], the logical names the
/// dialog offered before enumeration existed. Results are cached
/// for the process: fonts installed while the app runs appear
/// after a restart, as with Java's one-shot enumeration.
const List<String> fallbackCommentFonts = [
  'Arial',
  'Courier',
  'Courier New',
  'SansSerif',
  'Serif',
  'Monospaced',
  'Dialog',
];

Future<List<String>>? _cached;

/// All system font families, sorted case-insensitively and
/// de-duplicated, always including [fallbackCommentFonts] (the
/// AWT logical fonts Java lists too, and the names stored in
/// existing patches). Never throws.
Future<List<String>> enumerateSystemFontFamilies() => _cached ??= _enumerate();

Future<List<String>> _enumerate() async {
  try {
    final found = <String>{};
    if (Platform.isLinux) {
      found.addAll(await _fcListFamilies());
    }
    if (found.isEmpty) {
      for (final dir in fontDirectories(
        isWindows: Platform.isWindows,
        isMacOS: Platform.isMacOS,
        isLinux: Platform.isLinux,
        environment: Platform.environment,
      )) {
        found.addAll(await _scanFontDirectory(dir));
      }
    }
    if (found.isEmpty && Platform.isWindows) {
      found.addAll(await _windowsRegistryFamilies());
    }
    return mergeFontFamilies(found);
  } catch (_) {
    return fallbackCommentFonts;
  }
}

/// Sorted, case-insensitively de-duplicated union of [found] and
/// [fallbackCommentFonts]. Pure; exposed for tests.
List<String> mergeFontFamilies(Iterable<String> found) {
  final byLower = <String, String>{};
  for (final name in [...fallbackCommentFonts, ...found]) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) continue;
    byLower.putIfAbsent(trimmed.toLowerCase(), () => trimmed);
  }
  final names = byLower.values.toList()
    ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  return names;
}

/// Font directories to scan per platform. Pure; exposed for tests.
List<String> fontDirectories({
  required bool isWindows,
  required bool isMacOS,
  required bool isLinux,
  required Map<String, String> environment,
}) {
  String? env(String key) {
    final value = environment[key];
    return (value == null || value.isEmpty) ? null : value;
  }

  if (isWindows) {
    final windir = env('WINDIR') ?? env('SystemRoot') ?? r'C:\Windows';
    final local = env('LOCALAPPDATA');
    return [
      '$windir\\Fonts',
      if (local != null) '$local\\Microsoft\\Windows\\Fonts',
    ];
  }
  final home = env('HOME');
  if (isMacOS) {
    return [
      '/System/Library/Fonts',
      '/Library/Fonts',
      if (home != null) '$home/Library/Fonts',
    ];
  }
  if (isLinux) {
    final xdgData = env('XDG_DATA_HOME');
    return [
      '/usr/share/fonts',
      '/usr/local/share/fonts',
      if (home != null) '$home/.fonts',
      if (xdgData != null) '$xdgData/fonts',
      if (home != null && xdgData == null) '$home/.local/share/fonts',
    ];
  }
  return const [];
}

Future<Set<String>> _fcListFamilies() async {
  final output = await _runCapturing('fc-list', [':', 'family']);
  return output == null ? const {} : parseFcListFamilies(output);
}

/// Runs [executable], returning stdout on exit code 0, null on
/// any failure or after a 10s timeout (the process is killed).
/// The timer is cancelled on completion, so no timer is left
/// pending (widget tests opening the comment dialog check).
Future<String?> _runCapturing(String executable, List<String> args) async {
  Process? process;
  Timer? timer;
  try {
    process = await Process.start(executable, args);
    // Root-zone timer: a fake-async widget test that opens the
    // dialog must not be left with a pending timer while the
    // real process runs.
    timer = Zone.root.createTimer(
      const Duration(seconds: 10),
      () => process?.kill(),
    );
    final stdoutFuture = process.stdout
        .transform(const SystemEncoding().decoder)
        .join();
    // Drain stderr so a chatty failure cannot block on a full pipe.
    final stderrFuture = process.stderr.drain<void>();
    final exitCode = await process.exitCode;
    final output = await stdoutFuture;
    await stderrFuture;
    return exitCode == 0 ? output : null;
  } catch (_) {
    return null;
  } finally {
    timer?.cancel();
  }
}

/// `fc-list : family` prints one line per face, each a
/// comma-separated list of family aliases; the first alias is the
/// primary family. Pure; exposed for tests.
Set<String> parseFcListFamilies(String output) {
  final families = <String>{};
  for (final line in output.split('\n')) {
    final first = line.split(',').first.trim();
    if (first.isNotEmpty) families.add(first);
  }
  return families;
}

Future<Set<String>> _windowsRegistryFamilies() async {
  final output = await _runCapturing('reg', [
    'query',
    r'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts',
  ]);
  return output == null ? const {} : parseWindowsRegistryFamilies(output);
}

/// `reg query ...\Fonts` lines look like
/// `    Arial Bold (TrueType)    REG_SZ    arialbd.ttf`; the
/// display name minus its `(TrueType)`-style suffix is kept.
/// (Face names, not families — this is only the fallback when no
/// font file could be read.) Pure; exposed for tests.
Set<String> parseWindowsRegistryFamilies(String output) {
  final families = <String>{};
  for (final line in output.split('\n')) {
    final match = RegExp(r'^\s+(.+?)\s+REG_\w+\s+').firstMatch(line);
    if (match == null) continue;
    final name = match
        .group(1)!
        .replaceAll(RegExp(r'\s*\([^)]*\)\s*$'), '')
        .trim();
    if (name.isNotEmpty) families.add(name);
  }
  return families;
}

const _fontExtensions = {'.ttf', '.otf', '.ttc', '.otc'};

Future<Set<String>> _scanFontDirectory(String path) async {
  final families = <String>{};
  final dir = Directory(path);
  try {
    if (!await dir.exists()) return families;
    await for (final entity in dir.list(recursive: true, followLinks: false)) {
      if (entity is! File) continue;
      final lower = entity.path.toLowerCase();
      if (!_fontExtensions.any(lower.endsWith)) continue;
      try {
        families.addAll(fontFamiliesFromFile(entity));
      } catch (_) {
        // One unreadable/corrupt font must not lose the rest.
      }
    }
  } catch (_) {
    // Unreadable directory: other directories may still work.
  }
  return families;
}

/// Family names of one font file, read through a
/// [RandomAccessFile] so only the table directory and `name`
/// table bytes are touched. Exposed for tests.
Set<String> fontFamiliesFromFile(File file) {
  final raf = file.openSync();
  try {
    final length = raf.lengthSync();
    return fontFamiliesFromReader((offset, count) {
      if (offset < 0 || count < 0 || offset + count > length) return null;
      raf.setPositionSync(offset);
      return raf.readSync(count);
    });
  } finally {
    raf.closeSync();
  }
}

/// Reads [count] bytes at [offset], or null when out of range.
typedef FontBytesReader = List<int>? Function(int offset, int count);

/// Family names from in-memory font bytes. Exposed for tests.
Set<String> fontFamiliesFromBytes(List<int> bytes) =>
    fontFamiliesFromReader((offset, count) {
      if (offset < 0 || count < 0 || offset + count > bytes.length) {
        return null;
      }
      return bytes.sublist(offset, offset + count);
    });

/// Parses the sfnt `name` table(s) behind [read]: a single
/// TrueType/OpenType font, or every face of a TrueType Collection
/// (.ttc/.otc). Malformed input yields an empty set, never a
/// throw. Exposed for tests.
Set<String> fontFamiliesFromReader(FontBytesReader read) {
  final families = <String>{};
  final header = read(0, 12);
  if (header == null || header.length < 12) return families;
  final tag = String.fromCharCodes(header.sublist(0, 4));
  if (tag == 'ttcf') {
    final count = _u32(header, 8);
    if (count <= 0 || count > 64) return families;
    final offsets = read(12, count * 4);
    if (offsets == null) return families;
    for (var i = 0; i < count; i++) {
      final family = _familyAt(read, _u32(offsets, i * 4));
      if (family != null) families.add(family);
    }
    return families;
  }
  final family = _familyAt(read, 0);
  if (family != null) families.add(family);
  return families;
}

/// Preferred family (name ID 16), else family (ID 1), of the sfnt
/// font whose table directory starts at [base].
String? _familyAt(FontBytesReader read, int base) {
  final header = read(base, 12);
  if (header == null || header.length < 12) return null;
  final numTables = _u16(header, 4);
  if (numTables <= 0 || numTables > 256) return null;
  final directory = read(base + 12, numTables * 16);
  if (directory == null) return null;
  int? nameOffset;
  int? nameLength;
  for (var i = 0; i < numTables; i++) {
    final record = i * 16;
    if (String.fromCharCodes(directory.sublist(record, record + 4)) == 'name') {
      nameOffset = _u32(directory, record + 8);
      nameLength = _u32(directory, record + 12);
      break;
    }
  }
  if (nameOffset == null || nameLength == null || nameLength > 1 << 20) {
    return null;
  }
  final table = read(nameOffset, nameLength);
  if (table == null || table.length < 6) return null;
  final count = _u16(table, 2);
  final stringOffset = _u16(table, 4);
  if (count > 512) return null;

  // Best record per name ID, by platform preference: Windows
  // en-US, then Unicode, then Windows any language, then Mac.
  final best = <int, (int, String)>{};
  for (var i = 0; i < count; i++) {
    final record = 6 + i * 12;
    if (record + 12 > table.length) break;
    final platform = _u16(table, record);
    final language = _u16(table, record + 4);
    final nameId = _u16(table, record + 6);
    if (nameId != 16 && nameId != 1) continue;
    final length = _u16(table, record + 8);
    final offset = stringOffset + _u16(table, record + 10);
    if (length == 0 || length > 1024 || offset + length > table.length) {
      continue;
    }
    final raw = table.sublist(offset, offset + length);
    final String text;
    final int rank;
    if (platform == 3 || platform == 0) {
      text = _decodeUtf16Be(raw);
      rank = platform == 3 && language == 0x409
          ? 0
          : platform == 0
          ? 1
          : 2;
    } else if (platform == 1) {
      text = String.fromCharCodes(raw);
      rank = 3;
    } else {
      continue;
    }
    final trimmed = text.trim();
    if (trimmed.isEmpty) continue;
    final current = best[nameId];
    if (current == null || rank < current.$1) {
      best[nameId] = (rank, trimmed);
    }
  }
  return best[16]?.$2 ?? best[1]?.$2;
}

int _u16(List<int> bytes, int offset) =>
    (bytes[offset] << 8) | bytes[offset + 1];

int _u32(List<int> bytes, int offset) =>
    (bytes[offset] << 24) |
    (bytes[offset + 1] << 16) |
    (bytes[offset + 2] << 8) |
    bytes[offset + 3];

String _decodeUtf16Be(List<int> raw) {
  final units = Uint16List(raw.length ~/ 2);
  for (var i = 0; i < units.length; i++) {
    units[i] = (raw[i * 2] << 8) | raw[i * 2 + 1];
  }
  return String.fromCharCodes(units);
}
