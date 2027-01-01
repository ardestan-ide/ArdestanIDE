/// Atomic file writing: temp sibling + rename, mirroring Java's
/// `org.ardestan.misc.AtomicFiles` (audit M8).
///
/// Writing directly over the target truncates it first, so a crash
/// or a full disk mid-write destroys the previous content. Here the
/// new content goes to a temporary file in the same directory, is
/// flushed, and is then renamed over the target; on any failure the
/// original file is left untouched and the temporary file removed.
///
/// Used for every user-data save: patches (`.ard`/`.arh`), project
/// settings (`.arp`), app settings (settings.json) and text tabs.
library;

import 'dart:io';

int _tmpCounter = 0;

/// Unique per call (and per process), so concurrent saves of the
/// same path -- or two app instances saving settings -- cannot
/// interleave through a shared temp name.
File _tempSibling(String path) => File('$path.tmp-$pid-${_tmpCounter++}');

/// Writes [content] to [path] as UTF-8, atomically.
Future<void> writeFileAtomically(String path, String content) async {
  final tmp = _tempSibling(path);
  try {
    await tmp.writeAsString(content, flush: true);
    try {
      await tmp.rename(path);
    } on FileSystemException {
      if (!Platform.isWindows) rethrow;
      // Windows rename may refuse to replace an existing file.
      // POSIX rename replaces atomically, so a failure there is a
      // real error and the target must not be deleted.
      final target = File(path);
      if (await target.exists()) await target.delete();
      await tmp.rename(path);
    }
  } catch (_) {
    try {
      if (await tmp.exists()) await tmp.delete();
    } catch (_) {
      // Best-effort cleanup; the original error is the report.
    }
    rethrow;
  }
}

/// Synchronous [writeFileAtomically], for app settings, whose save
/// path is synchronous and best-effort.
void writeFileAtomicallySync(String path, String content) {
  final tmp = _tempSibling(path);
  try {
    tmp.writeAsStringSync(content, flush: true);
    try {
      tmp.renameSync(path);
    } on FileSystemException {
      if (!Platform.isWindows) rethrow;
      final target = File(path);
      if (target.existsSync()) target.deleteSync();
      tmp.renameSync(path);
    }
  } catch (_) {
    try {
      if (tmp.existsSync()) tmp.deleteSync();
    } catch (_) {
      // Best-effort cleanup; the original error is the report.
    }
    rethrow;
  }
}
