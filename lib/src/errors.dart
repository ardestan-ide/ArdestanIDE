/// Central error taxonomy and message formatting for Ardestan.
///
/// Policy summary (full text: `ERROR-HANDLING.md` at the package
/// root):
///
///  * Every failure belongs to one [ArdestanErrorCategory]: user
///    error, file-format error, external-tool failure, or
///    programming bug.
///  * Reporting boundaries (GUI dialog/console, CLI stderr) format
///    errors with [describeError] instead of interpolating `'$e'`,
///    so every message says what happened, names the path/object,
///    gives the cause, and suggests the next action.
///  * Existing exception types keep working: ArduinoCliException,
///    the patch exceptions and the serial-monitor exception
///    implement [ArdestanError]; patch-content failures are a
///    [StateError] subclass and user-input parse failures a
///    [FormatException] subclass, so existing `catch`/`throwsA`
///    expectations still match. Pure parsers keep throwing
///    [FormatException]; file-loading boundaries wrap failures in
///    [ArdestanException] with the original error as
///    [ArdestanException.cause].
///  * [describeError] never includes a stack trace. Stack traces go
///    to the console/log only, never to a dialog.
library;

import 'dart:io';

/// The four error categories of the Ardestan error policy.
enum ArdestanErrorCategory {
  /// The user can fix it: wrong/missing path, invalid patch
  /// content, invalid input in a dialog, no board/port selected,
  /// permission denied, name already taken, ...
  userError,

  /// A file exists but its content is not in the expected format:
  /// malformed `.ard`/`.arh`/`.arp`/`.aud` JSON, a class database
  /// with an unknown `behaviorType`, ...
  fileFormat,

  /// An external tool or device failed: arduino-cli missing or
  /// exiting non-zero, a serial port that cannot be opened, ...
  externalTool,

  /// A programming bug in Ardestan itself: unexpected
  /// [StateError]/[TypeError], invariant violations, ...
  programmingBug,
}

extension ArdestanErrorCategoryLabel on ArdestanErrorCategory {
  /// Short English label, for logs and tests.
  String get label => switch (this) {
        ArdestanErrorCategory.userError => 'user error',
        ArdestanErrorCategory.fileFormat => 'file-format error',
        ArdestanErrorCategory.externalTool => 'external-tool failure',
        ArdestanErrorCategory.programmingBug => 'programming bug',
      };

  /// Default "next action" sentence for this category, used when
  /// the throw/report site does not supply a more specific one.
  String get defaultNextAction => switch (this) {
        ArdestanErrorCategory.userError => 'Check the input and try again.',
        ArdestanErrorCategory.fileFormat =>
          'Check that the file is a valid Ardestan file, '
              'or restore it from a backup.',
        ArdestanErrorCategory.externalTool =>
          'Check the external tool or device and try again.',
        ArdestanErrorCategory.programmingBug =>
          'This looks like a bug in Ardestan; '
              'please report it with the console log.',
      };
}

/// Common interface implemented by Ardestan's own exception types so
/// [describeError] and [categorizeError] can treat them uniformly
/// without changing their existing class names or fields.
abstract interface class ArdestanError {
  ArdestanErrorCategory get category;

  /// What happened, as a sentence fragment without a trailing
  /// period, e.g. `the patch file is not valid Ardestan JSON`.
  String get message;

  /// The file path, patch/object name, or other subject the error
  /// is about, or null when there is none.
  String? get path;

  /// The underlying error that caused this one, if any. Kept for
  /// the cause chain; never a stack trace.
  Object? get cause;

  /// Suggested next action for the user, or null to use the
  /// category default.
  String? get nextAction;

  /// Extra multi-line detail for the console (e.g. arduino-cli
  /// output), or null. Shown after the headline sentence.
  String? get detail;
}

/// The central Ardestan exception: thrown at boundaries that wrap a
/// lower-level failure (file loading, project loading, ...) so the
/// category, subject path, cause and next action travel together.
class ArdestanException implements Exception, ArdestanError {
  const ArdestanException(
    this.category,
    this.message, {
    this.path,
    this.cause,
    this.nextAction,
    this.detail,
  });

  @override
  final ArdestanErrorCategory category;

  @override
  final String message;

  @override
  final String? path;

  @override
  final Object? cause;

  @override
  final String? nextAction;

  @override
  final String? detail;

  @override
  String toString() => describeError(this);
}

/// A patch-content failure detected while generating a sketch
/// (unknown object class, duplicate instance name, `$n` parameter
/// in the top patch, dangling connection, ...). This is a user
/// error -- the patch must be fixed -- but it stays a [StateError]
/// subclass because generation historically threw [StateError] and
/// existing callers/tests expect that type.
class ArdestanPatchException extends StateError implements ArdestanError {
  ArdestanPatchException(
    super.message, {
    this.path,
    this.category = ArdestanErrorCategory.userError,
    this.nextAction,
  });

  @override
  final ArdestanErrorCategory category;

  @override
  final String? path;

  @override
  final String? nextAction;

  @override
  Object? get cause => null;

  @override
  String? get detail => null;
}

/// A user-input parse failure (UDO wizard fields and the like).
/// Stays a [FormatException] subclass because the parsers
/// historically threw [FormatException] and the wizard catches
/// that type to show the message inline; the category records
/// that this is a user error, not a file-format error.
class ArdestanUserInputException extends FormatException
    implements ArdestanError {
  const ArdestanUserInputException(super.message, {this.path});

  @override
  ArdestanErrorCategory get category => ArdestanErrorCategory.userError;

  @override
  final String? path;

  @override
  Object? get cause => null;

  @override
  String? get nextAction => 'Correct the input and try again.';

  @override
  String? get detail => null;
}

/// The category of any thrown object, per the policy mapping:
///
///  * [ArdestanError] -> its own category;
///  * [FormatException] -> file-format error (pure parsers);
///  * [FileSystemException] -> user error (missing/unreadable/
///    unwritable path; the user picks another path or fixes
///    permissions);
///  * [ProcessException] -> external-tool failure;
///  * [ArgumentError] -> user error (in this codebase it is only
///    thrown for user-supplied values such as a sketch name);
///  * anything else ([StateError], [TypeError], ...) ->
///    programming bug.
ArdestanErrorCategory categorizeError(Object error) {
  if (error is ArdestanError) return error.category;
  if (error is FormatException) return ArdestanErrorCategory.fileFormat;
  if (error is FileSystemException) return ArdestanErrorCategory.userError;
  if (error is ProcessException) return ArdestanErrorCategory.externalTool;
  if (error is ArgumentError) return ArdestanErrorCategory.userError;
  return ArdestanErrorCategory.programmingBug;
}

/// Formats [error] in the policy message format:
///
///     <What happened> ["<path/object>"]: <detail>. Cause: <cause>.
///     Next: <next action>.
///
/// [action] is the reporting site's headline (e.g. `Could not open
/// patch`); when omitted, the error's own message is the headline.
/// [path] overrides/complements the error's subject. [nextAction]
/// and [category] override the error's own values when the
/// reporting site knows better. The result never contains a stack
/// trace; log stack traces separately, to the console/log only.
String describeError(
  Object error, {
  String? action,
  String? path,
  String? nextAction,
  ArdestanErrorCategory? category,
}) {
  final cat = category ?? categorizeError(error);
  final subject = path ?? _subjectOf(error);
  final message = _messageOf(error);
  final cause = _causeOf(error);
  final detail = error is ArdestanError ? error.detail : null;
  final next = nextAction ??
      (error is ArdestanError ? error.nextAction : null) ??
      cat.defaultNextAction;

  final headline = _stripPeriod(action ?? _capitalize(message));
  final buf = StringBuffer(headline);
  if (subject != null && subject.isNotEmpty && !headline.contains(subject)) {
    buf.write(' "$subject"');
  }
  // The error's own message is the detail when the caller gave a
  // headline; without a headline it already is the headline.
  if (action != null && message.isNotEmpty) {
    buf.write(': ${_stripPeriod(message)}');
  }
  buf.write('.');
  if (cause != null) {
    buf.write(' Cause: ${_stripPeriod(_causeText(cause))}.');
  }
  if (detail != null && detail.trim().isNotEmpty) {
    buf.write('\n${detail.trim()}');
  }
  buf.write(' Next: ${_ensurePeriod(next)}');
  return buf.toString();
}

/// Wraps a failure to read/parse the file at [path] in an
/// [ArdestanException]. [what] names the file kind for the
/// message, e.g. `patch file`, `project file`, `class database`.
/// A missing/unreadable file is a user error; malformed content
/// ([FormatException]/[TypeError] from the JSON layer) is a
/// file-format error. An [ArdestanException] passes through
/// unchanged so nested loads are not wrapped twice.
ArdestanException wrapFileError(
  Object error, {
  required String what,
  required String path,
}) {
  if (error is ArdestanException) return error;
  if (error is FileSystemException) {
    return ArdestanException(
      ArdestanErrorCategory.userError,
      'the $what could not be read',
      path: path,
      cause: error,
      nextAction: 'Check that the file exists and that you have '
          'permission to read it, then try again.',
    );
  }
  if (error is FormatException || error is TypeError) {
    return ArdestanException(
      ArdestanErrorCategory.fileFormat,
      'the $what is not valid Ardestan JSON',
      path: path,
      cause: error,
    );
  }
  return ArdestanException(
    categorizeError(error),
    'the $what could not be loaded',
    path: path,
    cause: error,
  );
}

String? _subjectOf(Object error) {
  if (error is ArdestanError) return error.path;
  if (error is FileSystemException) return error.path;
  if (error is ProcessException) return error.executable;
  if (error is ArgumentError) {
    final name = error.name;
    final value = error.invalidValue;
    if (name != null && value != null) return '$name: $value';
    return name;
  }
  return null;
}

String _messageOf(Object error) {
  if (error is ArdestanError) return error.message;
  if (error is FormatException) {
    return 'the file is not in the expected format';
  }
  if (error is FileSystemException) {
    return 'the file could not be accessed';
  }
  if (error is ProcessException) {
    return 'the external tool could not be started';
  }
  if (error is ArgumentError) {
    final m = error.message;
    return m == null ? 'invalid argument' : '$m';
  }
  if (error is StateError) return error.message;
  return '$error';
}

Object? _causeOf(Object error) {
  if (error is ArdestanError) return error.cause;
  // For plain SDK errors the message above is generic, so the
  // original error text is the cause.
  if (error is FormatException ||
      error is FileSystemException ||
      error is ProcessException ||
      error is TypeError) {
    return error;
  }
  return null;
}

String _causeText(Object cause) {
  if (cause is FileSystemException) {
    final os = cause.osError;
    final base = cause.message;
    return os == null ? base : '$base (${os.message}, errno ${os.errorCode})';
  }
  if (cause is FormatException) {
    final offset = cause.offset;
    return offset == null
        ? cause.message
        : '${cause.message} (at character $offset)';
  }
  if (cause is ProcessException) {
    return 'could not run "${cause.executable}": ${cause.message}';
  }
  if (cause is ArdestanError) return cause.message;
  return '$cause';
}

String _stripPeriod(String s) {
  final t = s.trim();
  return t.endsWith('.') ? t.substring(0, t.length - 1) : t;
}

String _ensurePeriod(String s) {
  final t = s.trim();
  return t.endsWith('.') ? t : '$t.';
}

String _capitalize(String s) {
  if (s.isEmpty) return s;
  return '${s[0].toUpperCase()}${s.substring(1)}';
}
