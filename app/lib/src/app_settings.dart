import 'dart:convert';
import 'dart:io';

import 'package:ardestan/ardestan.dart';

/// Small persisted settings (JSON) so file dialogs reopen in the
/// last-used folder and Preferences survives restarts.
/// Windows: %APPDATA%\Ardestan\settings.json
/// macOS: ~/Library/Application Support/Ardestan/settings.json
/// Linux: ~/.config/ardestan/settings.json
///
/// Typed fields over the settings.json object: known keys are
/// parsed into fields, unknown keys are preserved verbatim (and
/// the original key order is kept) so a newer/older build does
/// not lose settings it does not know about.
class AppSettings {
  AppSettings._({File? file}) : _file = file;

  /// In-memory settings (no file), optionally seeded from a
  /// decoded settings.json object. For tests.
  factory AppSettings.inMemory([JsonObject? values]) {
    final settings = AppSettings._();
    if (values != null) settings._loadFrom(values);
    return settings;
  }

  /// Settings backed by [file] instead of the platform settings
  /// file. For tests of the save path.
  factory AppSettings.forFile(File file) => AppSettings._(file: file);

  final File? _file;

  static AppSettings? _instance;

  static bool _saveWarningShown = false;

  static AppSettings get instance => _instance ??= _load();

  static String settingsDirectoryPath() => _settingsFile.parent.path;

  static File get _settingsFile {
    final env = Platform.environment;
    final String base;
    if (Platform.isWindows) {
      base = env['APPDATA'] ?? env['USERPROFILE'] ?? Directory.current.path;
      return File('$base\\Ardestan\\settings.json');
    } else if (Platform.isMacOS) {
      base = env['HOME'] ?? Directory.current.path;
      return File('$base/Library/Application Support/Ardestan/settings.json');
    } else {
      base = env['XDG_CONFIG_HOME'] ?? '${env['HOME'] ?? ''}/.config';
      return File('$base/ardestan/settings.json');
    }
  }

  static AppSettings _load() {
    final settings = AppSettings._(file: _settingsFile);
    try {
      final f = _settingsFile;
      if (f.existsSync()) {
        var text = f.readAsStringSync();
        if (text.startsWith('\uFEFF')) text = text.substring(1); // BOM (M10)
        final decoded = jsonDecode(text);
        if (decoded is Map) {
          settings._loadFrom(asJsonObject(decoded));
        }
      }
    } catch (e) {
      // Allowed fallback (ERROR-HANDLING.md): corrupt/unreadable
      // settings start fresh from defaults, with a console note
      // (no dialog at startup).
      stderr.writeln(
        'warning: ${describeError(e, action: 'Could not load settings, using defaults', path: _settingsFile.path)}',
      );
      return AppSettings._(file: _settingsFile);
    }
    return settings;
  }

  // Typed values; null/absent means "not set" unless the key is in
  // [_present] with an explicit null (arduinoCliPath).
  String? _lastDialogFolder;
  String? _lastProjectPath;
  String? _arduinoCliPath;
  List<String>? _additionalUrls;
  List<String>? _recentProjects;
  bool? _firstRunDone;
  Map<String, List<double>>? _dialogSizes;
  double? _explorerWidth;
  double? _infoHeight;
  double? _windowWidth;
  double? _windowHeight;

  /// Unknown keys, preserved verbatim.
  final JsonObject _extra = <String, Object?>{};

  /// Known keys whose stored value had the wrong type: the
  /// original value is preserved verbatim in [_extra] (and
  /// written back unchanged) instead of being nulled, while the
  /// typed field falls back to its default (M10). Setting the
  /// field clears the preservation.
  final Set<String> _preservedKeys = <String>{};

  /// Keys currently present in the file object, in file order.
  final List<String> _keyOrder = <String>[];

  static const _knownKeys = <String>{
    'lastDialogFolder',
    'lastProjectPath',
    'arduinoCliPath',
    'additionalUrls',
    'recentProjects',
    'firstRunDone',
    'dialogSizes',
    'explorerWidth',
    'infoHeight',
    'windowWidth',
    'windowHeight',
  };

  void _loadFrom(JsonObject values) {
    // Per-key tolerant parsing (M10): one wrong-typed value
    // falls back to that key's default (original preserved
    // verbatim) instead of discarding every setting.
    void preserve(String key) {
      _preservedKeys.add(key);
      _extra[key] = values[key];
    }

    for (final entry in values.entries) {
      _keyOrder.add(entry.key);
      if (!_knownKeys.contains(entry.key)) {
        _extra[entry.key] = entry.value;
      }
    }
    String? stringKey(String key) {
      final v = values[key];
      if (v == null || v is String) return v as String?;
      preserve(key);
      return null;
    }

    List<String>? stringListKey(String key) {
      final v = values[key];
      if (v == null) return null;
      if (v is List) return v.whereType<String>().toList();
      preserve(key);
      return null;
    }

    double? clampedKey(String key, double min, double max) {
      final v = values[key];
      if (v == null) return null;
      if (v is num && v.isFinite) return v.toDouble().clamp(min, max);
      preserve(key);
      return null;
    }

    _lastDialogFolder = stringKey('lastDialogFolder');
    _lastProjectPath = stringKey('lastProjectPath');
    _arduinoCliPath = stringKey('arduinoCliPath');
    _additionalUrls = stringListKey('additionalUrls');
    _recentProjects = stringListKey('recentProjects');
    final firstRun = values['firstRunDone'];
    if (firstRun == null || firstRun is bool) {
      _firstRunDone = firstRun as bool?;
    } else {
      preserve('firstRunDone');
    }
    final sizes = values['dialogSizes'];
    if (sizes is Map) {
      _dialogSizes = <String, List<double>>{
        for (final entry in sizes.entries)
          if (entry.value is List)
            '${entry.key}': (entry.value as List)
                .whereType<num>()
                .where((e) => e.isFinite)
                .map((e) => e.toDouble().clamp(80.0, 4000.0))
                .toList(),
      };
    } else if (sizes != null) {
      preserve('dialogSizes');
    }
    _explorerWidth = clampedKey('explorerWidth', 120, 480);
    _infoHeight = clampedKey('infoHeight', 80, 600);
    // Java window minimum is 800x600.
    _windowWidth = clampedKey('windowWidth', 800, 10000);
    _windowHeight = clampedKey('windowHeight', 600, 10000);
  }

  Object? _valueOf(String key) => _preservedKeys.contains(key)
      ? _extra[key]
      : switch (key) {
          'lastDialogFolder' => _lastDialogFolder,
          'lastProjectPath' => _lastProjectPath,
          'arduinoCliPath' => _arduinoCliPath,
          'additionalUrls' => _additionalUrls,
          'recentProjects' => _recentProjects,
          'firstRunDone' => _firstRunDone,
          'dialogSizes' => _dialogSizes,
          'explorerWidth' => _explorerWidth,
          'infoHeight' => _infoHeight,
          'windowWidth' => _windowWidth,
          'windowHeight' => _windowHeight,
          _ => _extra[key],
        };

  void _markPresent(String key) {
    _preservedKeys.remove(key);
    _extra.remove(key);
    if (!_keyOrder.contains(key)) _keyOrder.add(key);
  }

  /// The settings.json object: known keys from the typed fields,
  /// unknown keys verbatim, original key order preserved.
  JsonObject toJson() => <String, Object?>{
    for (final key in _keyOrder) key: _valueOf(key),
  };

  void _save() {
    final f = _file;
    if (f == null) return; // In-memory (tests).
    try {
      f.parent.createSync(recursive: true);
      // Atomic write (M10): temp file + rename via the shared
      // helper, so a crash mid-write cannot leave a truncated
      // settings.json and a failed save leaves no temp behind.
      writeFileAtomicallySync(
        f.path,
        const JsonEncoder.withIndent('  ').convert(toJson()),
      );
    } catch (e) {
      // Allowed fallback (ERROR-HANDLING.md): persistence is
      // best-effort and must never break the dialog flow, but the
      // failure is noted on the console (once per process, so a
      // read-only settings directory does not spam it).
      if (!_saveWarningShown) {
        _saveWarningShown = true;
        stderr.writeln(
          'warning: ${describeError(e, action: 'Could not save settings', path: f.path)}',
        );
      }
    }
  }

  /// Last folder used in any file dialog, if it still exists.
  String? get lastDialogFolder {
    final v = _lastDialogFolder;
    if (v != null && v.isNotEmpty && Directory(v).existsSync()) return v;
    return null;
  }

  set lastDialogFolder(String? folder) {
    if (folder == null || folder.isEmpty) return;
    if (_lastDialogFolder == folder) return;
    _lastDialogFolder = folder;
    _markPresent('lastDialogFolder');
    _save();
  }

  /// Path of the last opened project (.arp), reopened on startup.
  String? get lastProjectPath {
    final v = _lastProjectPath;
    return (v != null && v.isNotEmpty) ? v : null;
  }

  set lastProjectPath(String? path) {
    if (path == null || path.isEmpty) {
      if (_keyOrder.remove('lastProjectPath')) {
        _lastProjectPath = null;
        _save();
      }
      return;
    }
    if (_lastProjectPath == path) return;
    _lastProjectPath = path;
    _markPresent('lastProjectPath');
    _save();
  }

  String? get arduinoCliPath {
    final v = _arduinoCliPath;
    return (v != null && v.isNotEmpty) ? v : null;
  }

  set arduinoCliPath(String? path) {
    _arduinoCliPath = path;
    _markPresent('arduinoCliPath');
    _save();
  }

  List<String> get additionalUrls =>
      _additionalUrls == null ? const <String>[] : List.of(_additionalUrls!);

  set additionalUrls(List<String> urls) {
    _additionalUrls = urls;
    _markPresent('additionalUrls');
    _save();
  }

  /// Recent projects, newest first, max 5 (Java recentProjectFilenames).
  List<String> get recentProjects {
    final v = _recentProjects;
    if (v != null) return List.of(v);
    final last = lastProjectPath;
    return last == null ? const <String>[] : <String>[last];
  }

  void addRecentProject(String path) {
    _recentProjects = recentProjects.where((p) => p != path).toList()
      ..insert(0, path);
    _recentProjects = _recentProjects!.take(5).toList();
    _lastProjectPath = path;
    _markPresent('recentProjects');
    _markPresent('lastProjectPath');
    _save();
  }

  bool get firstRunDone => _firstRunDone == true;
  set firstRunDone(bool v) {
    _firstRunDone = v;
    _markPresent('firstRunDone');
    _save();
  }

  Map<String, List<double>> get dialogSizes => _dialogSizes ?? const {};

  void setDialogSize(String name, double w, double h) {
    _dialogSizes = Map<String, List<double>>.from(dialogSizes);
    _dialogSizes![name] = [
      w.isFinite ? w.clamp(80.0, 4000.0) : 640,
      h.isFinite ? h.clamp(80.0, 4000.0) : 480,
    ];
    _markPresent('dialogSizes');
    _save();
  }

  double get explorerWidth => (_explorerWidth ?? 200).clamp(120.0, 480.0);
  set explorerWidth(double v) {
    _explorerWidth = v.isFinite ? v.clamp(120.0, 480.0) : 200;
    _markPresent('explorerWidth');
    _save();
  }

  double get infoHeight => (_infoHeight ?? 250).clamp(80.0, 600.0);
  set infoHeight(double v) {
    _infoHeight = v.isFinite ? v.clamp(80.0, 600.0) : 250;
    _markPresent('infoHeight');
    _save();
  }

  /// Persisted main-window content size in logical pixels
  /// (Java remembers the window size in preferences; initial
  /// 1024x768, minimum 800x600). Null until first recorded.
  /// The desktop runners read these keys from settings.json at
  /// startup to restore the size (there is no window plugin);
  /// the Dart side records the live view size on resize.
  double? get windowWidth => _windowWidth;
  double? get windowHeight => _windowHeight;

  void setWindowSize(double width, double height) {
    if (!width.isFinite || !height.isFinite) return;
    final w = width.clamp(800.0, 10000.0);
    final h = height.clamp(600.0, 10000.0);
    if (_windowWidth == w && _windowHeight == h) return;
    _windowWidth = w;
    _windowHeight = h;
    _markPresent('windowWidth');
    _markPresent('windowHeight');
    _save();
  }
}
