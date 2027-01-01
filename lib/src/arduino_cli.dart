/// Wrapper around the external `arduino-cli` executable (1.x).
///
/// Faithful Dart port of `org.ardestan.arduinocli.ArduinoCLI` (Java,
/// cli 1.x JSON parsing) -- the plain port only: no PlatformIO, no
/// other toolchains, and the cli binary is NOT bundled/copied into
/// the project (the Java version copied a bundled binary into the
/// project directory; here [ArduinoCli.executable] is simply run,
/// defaulting to `arduino-cli` on the PATH).
///
/// `ArduinoCLIBackground` (a thread + command queue with listeners)
/// has no Dart counterpart: every operation here is a `Future`, and
/// console output is available as a `Stream<String>` of lines.
///
/// Behaviour mirrored from the Java version:
///  * stderr is merged into the captured output
///    (`redirectErrorStream(true)`), so warning/progress lines may
///    precede the JSON document; the JSON object is extracted by
///    scanning for a balanced `{...}` object (braces inside warning
///    text or after the document no longer break extraction,
///    audit M8).
///  * When there is no JSON object (plain error output, e.g. the core
///    index has not been downloaded yet): board/port/core/library
///    *listing* calls return an empty list, while core/library
///    *search* calls fail -- Java returned null and printed the cli
///    output; here they throw [ArduinoCliException] carrying that
///    output. Library search with zero results also fails that way
///    (Java returned null).
///  * Action commands (install/uninstall/upgrade/compile/upload/
///    index update): Java returned the exit code; here a non-zero
///    exit throws [ArduinoCliException] with the merged output.
///  * `--additional-urls <url>` is appended once per configured URL
///    to the board-manager commands (`core`/`lib`/`board`) that
///    consult the index. Java appended it to every command
///    including compile/upload, where it is at best meaningless
///    (audit S2).
///
/// cli 1.x JSON shapes parsed (exactly as the Java code reads them):
///  * core search/list: `platforms[]` with `id`, `installed_version`,
///    `latest_version`, and the display name in
///    `releases[latest_version].name` (falling back to `id`);
///  * board listall: `boards[]` with `name`, `fqbn` (lowercase);
///  * board list: `detected_ports[]`, each with a `port` object
///    (`address`, `protocol`, `protocol_label`) and
///    `matching_boards[]` (`name`, `fqbn`);
///  * lib list: `installed_libraries[]`, each wrapping a `library`
///    object (`name`, `version`);
///  * lib search: `libraries[]` with `name`, `available_versions`,
///    and `latest` (`author`, `sentence`, `paragraph`, `website`,
///    `category`).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'errors.dart';
import 'json_codec.dart';

/// A board as reported by `board listall` / `board list`.
class BoardInfo {
  String name;
  String fqbn;

  BoardInfo({this.name = '', this.fqbn = ''});

  @override
  String toString() => 'BoardInfo(name: $name, fqbn: $fqbn)';
}

/// A detected port as reported by `board list`.
/// [boards] is empty when the cli matched no board (the Java version
/// left the array null in that case).
class PortInfo {
  String address;
  String protocol;
  String protocolLabel;
  List<BoardInfo> boards;

  PortInfo({
    this.address = '',
    this.protocol = '',
    this.protocolLabel = '',
    List<BoardInfo>? boards,
  }) : boards = boards ?? <BoardInfo>[];

  @override
  String toString() => 'PortInfo(address: $address, protocol: $protocol, '
      'protocolLabel: $protocolLabel, boards: $boards)';
}

/// A core/platform. For search results [installed] is null and
/// [latest] is the latest available version; for the installed list
/// both are filled in when the cli reports them.
class CoreInfo {
  String id;
  String? installed;
  String? latest;
  String name;

  CoreInfo({this.id = '', this.installed, this.latest, this.name = ''});

  @override
  String toString() =>
      'CoreInfo(id: $id, installed: $installed, latest: $latest, name: $name)';
}

/// An installed library as reported by `lib list`.
class LibraryInfo {
  String name;
  String? version;

  LibraryInfo({this.name = '', this.version});

  @override
  String toString() => 'LibraryInfo(name: $name, version: $version)';
}

/// One `lib search` result. [fullInfo] is the multi-line summary in
/// exactly the format the Java version built for the library manager
/// dialog (missing fields print as `null`, as Java's StringBuffer
/// append did).
class LibrarySearchItem {
  String name;
  String? author;
  List<String> versions;
  String fullInfo;

  LibrarySearchItem({
    this.name = '',
    this.author,
    List<String>? versions,
    this.fullInfo = '',
  }) : versions = versions ?? <String>[];

  @override
  String toString() =>
      'LibrarySearchItem(name: $name, author: $author, versions: $versions)';
}

/// Thrown when arduino-cli cannot be started, exits non-zero, or
/// when a search command produced no JSON (plain error output).
/// [output] is the merged stdout+stderr of the cli, as the Java
/// version captured it. Always an external-tool failure in the
/// error policy (ERROR-HANDLING.md); a failure to start the
/// executable wraps the [ProcessException] as [cause] instead of
/// leaking it to callers.
class ArduinoCliException implements Exception, ArdestanError {
  @override
  final String message;
  final List<String> args;
  final int? exitCode;
  final String output;

  /// The executable that could not be started, when [cause] is a
  /// [ProcessException]; null for failures of a cli that did run.
  final String? executable;

  @override
  final Object? cause;

  ArduinoCliException(this.message,
      {this.args = const [],
      this.exitCode,
      this.output = '',
      this.executable,
      this.cause});

  @override
  ArdestanErrorCategory get category => ArdestanErrorCategory.externalTool;

  @override
  String? get path => executable;

  @override
  String? get nextAction => cause is ProcessException
      ? 'Is arduino-cli installed and on the PATH? '
          'Set its path in File > Preferences.'
      : 'Check the arduino-cli output above, fix the cause, '
          'and try again.';

  @override
  String? get detail {
    final buf = StringBuffer();
    if (args.isNotEmpty) buf.write('[arduino-cli ${args.join(' ')}]');
    if (exitCode != null) buf.write(' (exit code $exitCode)');
    if (output.trim().isNotEmpty) {
      if (buf.isNotEmpty) buf.write('\n');
      buf.write(output.trim());
    }
    return buf.isEmpty ? null : buf.toString();
  }

  @override
  String toString() {
    final buf = StringBuffer('ArduinoCliException: $message');
    if (args.isNotEmpty) buf.write(' [arduino-cli ${args.join(' ')}]');
    if (exitCode != null) buf.write(' (exit code $exitCode)');
    if (output.trim().isNotEmpty) buf.write('\n$output');
    return buf.toString();
  }
}

class ArduinoCli {
  /// The arduino-cli executable: a name on the PATH or a full path.
  final String executable;

  /// Extra board-manager URLs, appended as `--additional-urls <url>`
  /// to `core`/`lib`/`board` commands (Java: ProjectSetting
  /// additional URLs).
  final List<String> additionalUrls;

  /// How long a single cli invocation may run before it is
  /// killed and reported as an [ArduinoCliException]. A hung cli
  /// (or a grandchild holding the pipe) used to hang the caller
  /// forever (audit S2). The default is generous enough for a
  /// slow core download or compile; pass null to disable.
  final Duration? timeout;

  ArduinoCli({
    this.executable = 'arduino-cli',
    this.additionalUrls = const [],
    this.timeout = const Duration(minutes: 30),
  });

  // ----------------------------------------------------------
  // Raw process helpers

  List<String> _withAdditionalUrls(List<String> args) {
    // Only the commands that consult the board-manager index get
    // the URLs; compile/upload do not (audit S2).
    if (args.isEmpty || !const {'core', 'lib', 'board'}.contains(args.first)) {
      return args;
    }
    for (final url in additionalUrls) {
      _checkValue(url, 'additionalUrls');
    }
    return [
      ...args,
      for (final url in additionalUrls) ...['--additional-urls', url],
    ];
  }

  /// Rejects a value that arduino-cli would parse as a flag
  /// instead of the intended positional/flag value (audit S2:
  /// search keywords, core/library ids and sketch directories
  /// come from the user or the remote library index, so a crafted
  /// leading-dash value must not become a cli flag).
  static void _checkValue(String value, String name) {
    if (value.isEmpty || value.startsWith('-')) {
      throw ArgumentError.value(
          value, name, 'must not be empty or start with "-"');
    }
  }

  /// Starts the cli, converting a missing/unrunnable executable
  /// into an [ArduinoCliException] (external-tool failure) with
  /// the [ProcessException] as its cause.
  Future<Process> _start(List<String> fullArgs) async {
    try {
      return await Process.start(executable, fullArgs);
    } on ProcessException catch (e) {
      throw ArduinoCliException(
        'could not start arduino-cli',
        args: fullArgs,
        executable: executable,
        cause: e,
      );
    }
  }

  /// Runs the cli with [args] (additional URLs appended where
  /// applicable) and returns the result. Like the Java version,
  /// stderr is merged into stdout in arrival order, so
  /// [ProcessResult.stdout] holds the combined output and
  /// [ProcessResult.stderr] is always empty. Does not throw on a
  /// non-zero exit code; throws [ArduinoCliException] when the
  /// cli cannot be started or exceeds [timeout] (and is killed).
  Future<ProcessResult> run(List<String> args) async {
    final fullArgs = _withAdditionalUrls(args);
    final process = await _start(fullArgs);
    final buf = StringBuffer();
    final done = Completer<void>();
    var openStreams = 2;
    var timedOut = false;
    final timer = timeout == null
        ? null
        : Timer(timeout!, () {
            timedOut = true;
            process.kill();
          });
    void onDone() {
      if (--openStreams == 0 && !done.isCompleted) done.complete();
    }

    // Decode each stream incrementally: decoding per chunk used
    // to corrupt a multi-byte character split across pipe chunks
    // into replacement characters (audit M7).
    void pipe(Stream<List<int>> stream) {
      stream
          .transform(const Utf8Decoder(allowMalformed: true))
          .listen(buf.write, onDone: onDone, onError: (_) => onDone());
    }

    pipe(process.stdout);
    pipe(process.stderr);
    final exitCode = await process.exitCode;
    await done.future;
    timer?.cancel();
    if (timedOut) {
      throw ArduinoCliException(
        'arduino-cli did not finish within $timeout and was killed',
        args: fullArgs,
        exitCode: exitCode,
        output: buf.toString(),
      );
    }
    return ProcessResult(process.pid, exitCode, buf.toString(), '');
  }

  /// Runs the cli and streams its merged stdout+stderr line by line
  /// (for the console view; Java printed each character to Message).
  /// After the last line, a non-zero exit is delivered as an
  /// [ArduinoCliException] error event carrying the full output.
  /// Cancelling the subscription kills the cli process instead of
  /// leaving it running orphaned (audit M9), as does exceeding
  /// [timeout].
  Stream<String> runStreaming(List<String> args) {
    final fullArgs = _withAdditionalUrls(args);
    final buf = StringBuffer();
    Process? process;
    Timer? timer;
    var timedOut = false;
    var cancelled = false;
    final subscriptions = <StreamSubscription<String>>[];
    late final StreamController<String> controller;

    void finish(int exitCode) {
      timer?.cancel();
      if (cancelled || controller.isClosed) return;
      if (timedOut) {
        controller.addError(ArduinoCliException(
          'arduino-cli did not finish within $timeout and was killed',
          args: fullArgs,
          exitCode: exitCode,
          output: buf.toString(),
        ));
      } else if (exitCode != 0) {
        controller.addError(ArduinoCliException('arduino-cli failed',
            args: fullArgs, exitCode: exitCode, output: buf.toString()));
      }
      controller.close();
    }

    controller = StreamController<String>(
      onListen: () async {
        final Process started;
        try {
          started = await _start(fullArgs);
        } catch (e) {
          if (!cancelled && !controller.isClosed) {
            controller.addError(e);
            await controller.close();
          }
          return;
        }
        process = started;
        if (cancelled) {
          started.kill();
          return;
        }
        if (timeout != null) {
          timer = Timer(timeout!, () {
            timedOut = true;
            started.kill();
          });
        }
        var openStreams = 2;
        int? exitCode;
        void maybeFinish() {
          final code = exitCode;
          if (openStreams == 0 && code != null) finish(code);
        }

        void pipe(Stream<List<int>> stream) {
          subscriptions.add(stream
              .transform(const Utf8Decoder(allowMalformed: true))
              .transform(const LineSplitter())
              .listen(
            (line) {
              buf.writeln(line);
              if (!cancelled && !controller.isClosed) {
                controller.add(line);
              }
            },
            onDone: () {
              openStreams--;
              maybeFinish();
            },
            onError: (_) {
              openStreams--;
              maybeFinish();
            },
          ));
        }

        pipe(started.stdout);
        pipe(started.stderr);
        exitCode = await started.exitCode;
        maybeFinish();
      },
      onCancel: () async {
        cancelled = true;
        timer?.cancel();
        process?.kill();
        for (final sub in subscriptions) {
          await sub.cancel();
        }
      },
    );
    return controller.stream;
  }

  /// Runs an action command to completion, forwarding lines to
  /// [onOutput] if given; throws [ArduinoCliException] on failure.
  Future<void> _runAction(List<String> args,
      {void Function(String line)? onOutput}) async {
    await for (final line in runStreaming(args)) {
      onOutput?.call(line);
    }
  }

  /// Runs a `--format json` query and returns the merged output.
  /// The exit code is ignored, as in Java: the output is parsed and
  /// plain-error output is handled by the parsers/callers.
  Future<String> _runJsonQuery(List<String> args) async {
    final result = await run(args);
    return result.stdout as String;
  }

  // ----------------------------------------------------------
  // Index / core / library actions

  /// `core update-index --format json`
  Future<void> updateCoreIndex({void Function(String line)? onOutput}) =>
      _runAction(['core', 'update-index', '--format', 'json'],
          onOutput: onOutput);

  /// `lib update-index --format json`
  Future<void> updateLibraryIndex({void Function(String line)? onOutput}) =>
      _runAction(['lib', 'update-index', '--format', 'json'],
          onOutput: onOutput);

  /// `core install <id>`
  Future<void> installCore(String id,
      {void Function(String line)? onOutput}) async {
    _checkValue(id, 'id');
    return _runAction(['core', 'install', id], onOutput: onOutput);
  }

  /// `core uninstall <id>`
  Future<void> uninstallCore(String id,
      {void Function(String line)? onOutput}) async {
    _checkValue(id, 'id');
    return _runAction(['core', 'uninstall', id], onOutput: onOutput);
  }

  /// `core upgrade <id>`
  Future<void> upgradeCore(String id,
      {void Function(String line)? onOutput}) async {
    _checkValue(id, 'id');
    return _runAction(['core', 'upgrade', id], onOutput: onOutput);
  }

  /// `lib install <name>` or `lib install <name>@<version>`.
  /// (Java passed a single id string through, which could already
  /// contain the `@version` suffix.)
  Future<void> installLibrary(String name,
      {String? version, void Function(String line)? onOutput}) async {
    _checkValue(name, 'name');
    if (version != null) _checkValue(version, 'version');
    final id = version == null ? name : '$name@$version';
    return _runAction(['lib', 'install', id], onOutput: onOutput);
  }

  /// `lib uninstall <name>`
  Future<void> uninstallLibrary(String name,
      {void Function(String line)? onOutput}) async {
    _checkValue(name, 'name');
    return _runAction(['lib', 'uninstall', name], onOutput: onOutput);
  }

  /// `lib upgrade` (all libraries, as in Java)
  Future<void> upgradeLibrary({void Function(String line)? onOutput}) =>
      _runAction(['lib', 'upgrade'], onOutput: onOutput);

  // ----------------------------------------------------------
  // Queries

  /// `core search <keyword> --format json`.
  /// Throws [ArduinoCliException] with the cli output when the cli
  /// printed a plain error instead of JSON (Java returned null).
  Future<List<CoreInfo>> searchCore(String keyword) async {
    _checkValue(keyword, 'keyword');
    final args = ['core', 'search', keyword, '--format', 'json'];
    final output = await _runJsonQuery(args);
    final result = parseCoreSearchJson(output);
    if (result == null) {
      throw ArduinoCliException('core search returned no JSON',
          args: _withAdditionalUrls(args), output: output);
    }
    return result;
  }

  /// `core list --format json`. Empty list on plain-error output,
  /// as in Java.
  Future<List<CoreInfo>> listInstalledCores() async {
    final output = await _runJsonQuery(['core', 'list', '--format', 'json']);
    return parseCoreSearchJson(output) ?? <CoreInfo>[];
  }

  /// `board listall --format json`. Empty list on plain-error
  /// output, as in Java.
  Future<List<BoardInfo>> listAllBoards() async {
    final output =
        await _runJsonQuery(['board', 'listall', '--format', 'json']);
    return parseBoardListAllJson(output);
  }

  /// `board list --format json` (detected ports with matching
  /// boards). Empty list on plain-error output, as in Java.
  Future<List<PortInfo>> listPorts() async {
    final output = await _runJsonQuery(['board', 'list', '--format', 'json']);
    return parsePortListJson(output);
  }

  /// `lib list --format json`. Empty list on plain-error output,
  /// as in Java.
  Future<List<LibraryInfo>> listInstalledLibraries() async {
    final output = await _runJsonQuery(['lib', 'list', '--format', 'json']);
    return parseLibraryListJson(output);
  }

  /// `lib search <keyword> --format json`.
  /// Throws [ArduinoCliException] with the cli output when the cli
  /// printed a plain error instead of JSON, or when nothing matched
  /// (Java returned null in both cases).
  Future<List<LibrarySearchItem>> searchLibrary(String keyword) async {
    _checkValue(keyword, 'keyword');
    final args = ['lib', 'search', keyword, '--format', 'json'];
    final output = await _runJsonQuery(args);
    final result = parseLibrarySearchJson(output);
    if (result == null) {
      throw ArduinoCliException('library search returned no results',
          args: _withAdditionalUrls(args), output: output);
    }
    return result;
  }

  // ----------------------------------------------------------
  // Compile / upload

  List<String> _compileArgs(String fqbn, String sketchDir, String? buildPath) {
    _checkValue(fqbn, 'fqbn');
    _checkValue(sketchDir, 'sketchDir');
    if (buildPath != null) _checkValue(buildPath, 'buildPath');
    return [
      'compile',
      '--verbose',
      '--fqbn',
      fqbn,
      if (buildPath != null) ...['--build-path', buildPath],
      sketchDir,
    ];
  }

  List<String> _uploadArgs(String fqbn, String port, String sketchDir) {
    _checkValue(fqbn, 'fqbn');
    _checkValue(port, 'port');
    _checkValue(sketchDir, 'sketchDir');
    return [
      'upload',
      '-p',
      port,
      '--fqbn',
      fqbn,
      sketchDir,
    ];
  }

  /// `compile --verbose --fqbn <fqbn> [--build-path <dir>] <sketchDir>`,
  /// streaming console lines. A non-zero exit ends the stream with
  /// an [ArduinoCliException].
  Stream<String> compileStream({
    required String fqbn,
    required String sketchDir,
    String? buildPath,
  }) =>
      runStreaming(_compileArgs(fqbn, sketchDir, buildPath));

  /// `upload -p <port> --fqbn <fqbn> <sketchDir>`, streaming console
  /// lines. A non-zero exit ends the stream with an
  /// [ArduinoCliException].
  Stream<String> uploadStream({
    required String fqbn,
    required String port,
    required String sketchDir,
  }) =>
      runStreaming(_uploadArgs(fqbn, port, sketchDir));

  /// Compiles [sketchDir] for [fqbn]; lines go to [onOutput] if
  /// given. Throws [ArduinoCliException] on a non-zero exit.
  Future<void> compile({
    required String fqbn,
    required String sketchDir,
    String? buildPath,
    void Function(String line)? onOutput,
  }) async {
    await for (final line in compileStream(
        fqbn: fqbn, sketchDir: sketchDir, buildPath: buildPath)) {
      onOutput?.call(line);
    }
  }

  /// Uploads [sketchDir] built for [fqbn] to [port]; lines go to
  /// [onOutput] if given. Throws [ArduinoCliException] on failure.
  Future<void> upload({
    required String fqbn,
    required String port,
    required String sketchDir,
    void Function(String line)? onOutput,
  }) async {
    await for (final line
        in uploadStream(fqbn: fqbn, port: port, sketchDir: sketchDir)) {
      onOutput?.call(line);
    }
  }
}

// ------------------------------------------------------------
// Pure parsers for cli 1.x JSON output (also used by the tests).
//
// All of them tolerate warning/progress lines before (and after)
// the JSON document, including braces in that text: the JSON
// object is the first balanced {...} span that decodes.
// Plain-error output (no JSON object) yields null from the search
// parsers and an empty list from the listing parsers, mirroring
// the Java return values.

/// Extracts and decodes the JSON object in [output], or null when
/// there is none / it does not parse / it is not an object.
///
/// Warning/progress lines may precede or follow the document, and
/// may themselves contain braces (`warning: see {docs}`), so each
/// `{` is tried in order and the object is taken as the balanced
/// `{...}` span starting there (braces inside JSON strings do not
/// count). The first span that decodes as a JSON object wins;
/// taking first-`{`-to-last-`}` used to make such output
/// unparseable (audit M8).
JsonObject? _parseJsonObject(String output) {
  for (var start = output.indexOf('{');
      start >= 0;
      start = output.indexOf('{', start + 1)) {
    final end = _balancedObjectEnd(output, start);
    if (end == null) continue;
    try {
      final decoded = tryJsonObject(jsonDecode(output.substring(start, end)));
      if (decoded != null) return decoded;
    } catch (_) {
      // Allowed silent catch (ERROR-HANDLING.md): this `{` was
      // warning text, not JSON; try the next one. If none parse,
      // the caller either throws an ArduinoCliException carrying
      // the full output (search) or returns the documented empty
      // list (listing), as Java did.
    }
  }
  return null;
}

/// Index just past the `}` balancing the `{` at [start], or null
/// when the braces never balance. Braces and quotes inside JSON
/// strings (with backslash escapes) are ignored.
int? _balancedObjectEnd(String s, int start) {
  var depth = 0;
  var inString = false;
  for (var i = start; i < s.length; i++) {
    final c = s[i];
    if (inString) {
      if (c == r'\') {
        i++; // skip the escaped character
      } else if (c == '"') {
        inString = false;
      }
      continue;
    }
    switch (c) {
      case '"':
        inString = true;
      case '{':
        depth++;
      case '}':
        depth--;
        if (depth == 0) return i + 1;
    }
  }
  return null;
}

/// String field of a cli JSON object; numbers/bools stringify, as
/// Java's `getString` coercion did. (The model-layer
/// [jsonStringOrNull] is stricter; cli output needs this.)
String? _jsonString(JsonObject? obj, String key) {
  if (obj == null) return null;
  final value = obj[key];
  if (value == null) return null;
  if (value is String) return value;
  if (value is num || value is bool) return value.toString();
  return null;
}

List<Object?> _jsonArray(JsonObject? obj, String key) {
  if (obj == null) return const [];
  final value = obj[key];
  return value is List ? value : const [];
}

JsonObject? _asObject(Object? value) => tryJsonObject(value);

/// The display name of a platform lives in the release entry for
/// the latest version in arduino-cli 1.x output.
String? _platformName(JsonObject platform) {
  final latest = _jsonString(platform, 'latest_version');
  final releases = _asObject(platform['releases']);
  if (releases != null && latest != null) {
    final name = _jsonString(_asObject(releases[latest]), 'name');
    if (name != null) {
      return name;
    }
  }
  return _jsonString(platform, 'id');
}

/// Parses `core search --format json` output. The same `platforms[]`
/// shape is used by `core list`, so this also parses installed-core
/// listings ([CoreInfo.installed] filled from `installed_version`).
/// Returns null on plain-error output (Java: null for search).
List<CoreInfo>? parseCoreSearchJson(String output) {
  final root = _parseJsonObject(output);
  // A JSON error object ({"error": "index not downloaded"}) or a
  // document without the expected key is a cli failure, not zero
  // matches: return null so search throws with the output, as
  // library search already did (audit M8). Listing callers map
  // null to the documented empty list.
  if (root == null || root['platforms'] is! List) {
    return null;
  }
  final list = <CoreInfo>[];
  for (final e in _jsonArray(root, 'platforms')) {
    final platform = _asObject(e);
    if (platform == null) continue;
    list.add(CoreInfo(
      id: _jsonString(platform, 'id') ?? '',
      installed: _jsonString(platform, 'installed_version'),
      latest: _jsonString(platform, 'latest_version'),
      name: _platformName(platform) ?? '',
    ));
  }
  return list;
}

/// Alias of [parseCoreSearchJson] for `core list` output, where a
/// plain error means an empty list (Java returned an empty array).
List<CoreInfo> parseInstalledCoresJson(String output) =>
    parseCoreSearchJson(output) ?? <CoreInfo>[];

/// Parses `board listall --format json` output (`boards[]` with
/// lowercase `fqbn`). Empty list on plain-error output.
List<BoardInfo> parseBoardListAllJson(String output) {
  final root = _parseJsonObject(output);
  if (root == null) {
    return <BoardInfo>[];
  }
  final boards = <BoardInfo>[];
  for (final e in _jsonArray(root, 'boards')) {
    final boardObj = _asObject(e);
    if (boardObj == null) continue;
    boards.add(BoardInfo(
      name: _jsonString(boardObj, 'name') ?? '',
      fqbn: _jsonString(boardObj, 'fqbn') ?? '',
    ));
  }
  return boards;
}

/// Parses `board list --format json` output (`detected_ports[]`,
/// each with `port` and `matching_boards`). Empty list on
/// plain-error output.
List<PortInfo> parsePortListJson(String output) {
  final root = _parseJsonObject(output);
  if (root == null) {
    return <PortInfo>[];
  }
  final ports = <PortInfo>[];
  for (final e in _jsonArray(root, 'detected_ports')) {
    final detected = _asObject(e);
    if (detected == null) continue;
    final portObj = _asObject(detected['port']) ?? detected;

    final boards = <BoardInfo>[];
    for (final b in _jsonArray(detected, 'matching_boards')) {
      final boardObj = _asObject(b);
      if (boardObj == null) continue;
      boards.add(BoardInfo(
        name: _jsonString(boardObj, 'name') ?? '',
        fqbn: _jsonString(boardObj, 'fqbn') ?? '',
      ));
    }
    ports.add(PortInfo(
      address: _jsonString(portObj, 'address') ?? '',
      protocol: _jsonString(portObj, 'protocol') ?? '',
      protocolLabel: _jsonString(portObj, 'protocol_label') ?? '',
      boards: boards,
    ));
  }
  return ports;
}

/// Parses `lib list --format json` output
/// (`installed_libraries[]`, each wrapping a `library` object).
/// Empty list on plain-error output.
List<LibraryInfo> parseLibraryListJson(String output) {
  final root = _parseJsonObject(output);
  if (root == null) {
    return <LibraryInfo>[];
  }
  final list = <LibraryInfo>[];
  for (final e in _jsonArray(root, 'installed_libraries')) {
    final entry = _asObject(e);
    if (entry == null) continue;
    final libObj = _asObject(entry['library']) ?? entry;
    list.add(LibraryInfo(
      name: _jsonString(libObj, 'name') ?? '',
      version: _jsonString(libObj, 'version'),
    ));
  }
  return list;
}

/// Parses `lib search --format json` output (`libraries[]` with
/// `available_versions` and a `latest` object). Returns null on
/// plain-error output and when nothing matched (Java: null).
List<LibrarySearchItem>? parseLibrarySearchJson(String output) {
  final root = _parseJsonObject(output);
  if (root == null) {
    return null;
  }
  final items = <LibrarySearchItem>[];
  for (final e in _jsonArray(root, 'libraries')) {
    final lib = _asObject(e);
    if (lib == null) continue;
    final latest = _asObject(lib['latest']) ?? const <String, Object?>{};

    final name = _jsonString(lib, 'name');
    final author = _jsonString(latest, 'author');
    final versions = <String>[
      for (final v in _jsonArray(lib, 'available_versions')) v.toString(),
    ];

    // Exactly the Java fullInfoString format; missing fields print
    // as "null" and the version list as "[a, b]".
    String j(String? s) => s ?? 'null';
    final buf = StringBuffer()
      ..write('Name: "${j(name)}"\n')
      ..write('  Author: ${j(author)}\n')
      ..write('  Sentence: ${j(_jsonString(latest, 'sentence'))}\n')
      ..write('  Paragraph: ${j(_jsonString(latest, 'paragraph'))}\n')
      ..write('  Website: ${j(_jsonString(latest, 'website'))}\n')
      ..write('  Category: ${j(_jsonString(latest, 'category'))}\n')
      ..write('  Versions: $versions\n');

    items.add(LibrarySearchItem(
      name: name ?? '',
      author: author,
      versions: versions,
      fullInfo: buf.toString(),
    ));
  }
  if (items.isEmpty) {
    return null;
  }
  return items;
}
