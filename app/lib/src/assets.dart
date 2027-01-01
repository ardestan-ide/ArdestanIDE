import 'dart:io';

import 'package:ardestan/ardestan.dart';
import 'package:flutter/services.dart';

import 'app_settings.dart';
import 'bundled_assets.dart';

/// Asset resolution.
///
/// The canonical assets live in `../assets` (classinfo/, help/,
/// arduino/) next to the core package. `app/assets/` holds GENERATED
/// copies of them (plus the app-only `arduino-cli/arduino-cli.exe`),
/// and [bundledAssetKeys] is a generated key list, because Flutter
/// cannot bundle files outside the app directory. Never edit the
/// copies or the key list by hand: edit `../assets`, then run
/// `dart tool/sync_assets.dart` from the repository root
/// (`--check` reports drift without writing; the app tests fail on
/// drift). On desktop the filesystem copy is preferred (so edits
/// to ../assets take effect without rebuilding); the bundled copy is
/// the fallback: the class DB and help patches load via [rootBundle],
/// and the Arduino templates are extracted to a temp directory so the
/// generator can read them as files.
class ArdestanAssets {
  ArdestanAssets._();

  static String? _filesystemAssetsDir;
  static bool _filesystemSearched = false;
  static String? _extractedArduinoDir;

  /// The `assets` directory containing classinfo/help/arduino, if one
  /// exists on the filesystem near the cwd or the executable.
  static String? filesystemAssetsDir() {
    if (_filesystemSearched) return _filesystemAssetsDir;
    _filesystemSearched = true;
    // Executable-relative first (L9): a cwd-relative assets/
    // found by walking up from an untrusted folder must not
    // substitute the class DB/templates. A candidate is only
    // accepted with an Ardestan pubspec marker next to it.
    final roots = <String>[
      File(Platform.resolvedExecutable).parent.path,
      Directory.current.path,
    ];
    for (final root in roots) {
      var dir = Directory(root).absolute;
      for (var depth = 0; depth < 6; depth++) {
        for (final candidate in <String>[
          '${dir.path}/assets',
          '${dir.path}/../assets',
        ]) {
          final normalized = Directory(candidate).absolute.path;
          if (File(
                '$normalized/classinfo/DefaultClassDatabase.json',
              ).existsSync() &&
              File('$normalized/arduino/ardestan/Ardestan.h').existsSync() &&
              _hasArdestanMarker(normalized)) {
            _filesystemAssetsDir = normalized;
            return normalized;
          }
        }
        final parent = dir.parent;
        if (parent.path == dir.path) break;
        dir = parent;
      }
    }
    return null;
  }

  /// The assets dir belongs to an Ardestan checkout/bundle:
  /// a pubspec naming ardestan (or the app) sits beside it, or
  /// it is the app's own bundled assets folder.
  static bool _hasArdestanMarker(String assetsDir) {
    for (final pubspec in <String>[
      '$assetsDir/../pubspec.yaml',
      '$assetsDir/../app/pubspec.yaml',
      '$assetsDir/../../pubspec.yaml',
    ]) {
      try {
        final file = File(pubspec);
        if (file.existsSync() && file.readAsStringSync().contains('ardestan')) {
          return true;
        }
      } catch (_) {
        // Unreadable marker: keep looking / fall back to bundle.
      }
    }
    return false;
  }

  /// A help-patch name is a bare name, never a path (L9).
  static bool isSafeHelpName(String name) =>
      name.isNotEmpty &&
      !name.contains('/') &&
      !name.contains('\\') &&
      !name.contains('..') &&
      !name.contains('\x00');

  static Future<ArClassDatabase> loadClassDatabase() async {
    final fs = filesystemAssetsDir();
    if (fs != null) {
      try {
        return await ArClassDatabase.loadDefault(assetsDir: fs);
      } catch (e) {
        // Fall through to the bundled copy (ERROR-HANDLING.md:
        // allowed fallback, but never silent).
        stderr.writeln(
          'Filesystem class database failed to load, using bundled '
          'copy. Cause: ${describeError(e)}',
        );
      }
    }
    final text = await rootBundle.loadString(
      'assets/classinfo/DefaultClassDatabase.json',
    );
    return ArClassDatabase.fromJsonString(text);
  }

  /// Help patch names (without .arh), e.g. `metro`, `list all objects`.
  static Future<List<String>> helpPatchNames() async {
    final fs = filesystemAssetsDir();
    if (fs != null) {
      final dir = Directory('$fs/help');
      if (await dir.exists()) {
        final names = <String>[];
        await for (final entity in dir.list()) {
          if (entity is File && entity.path.endsWith('.arh')) {
            names.add(
              entity.path
                  .split(RegExp(r'[/\\]'))
                  .last
                  .replaceAll(RegExp(r'\.arh$'), ''),
            );
          }
        }
        names.sort();
        if (names.isNotEmpty) return names;
      }
    }
    final names =
        bundledAssetKeys
            .where((k) => k.startsWith('assets/help/') && k.endsWith('.arh'))
            .map(
              (k) => k
                  .substring('assets/help/'.length)
                  .replaceAll(RegExp(r'\.arh$'), ''),
            )
            .toList()
          ..sort();
    return names;
  }

  static Future<ArProgram> loadHelpPatch(String name) async {
    if (!isSafeHelpName(name)) {
      throw ArgumentError('invalid help patch name: $name');
    }
    final fs = filesystemAssetsDir();
    if (fs != null) {
      final file = File('$fs/help/$name.arh');
      if (await file.exists()) return ArProgram.loadFile(file.path);
    }
    final text = await rootBundle.loadString('assets/help/$name.arh');
    return ArProgram.fromJsonString(text);
  }

  /// Bundled example projects (File > Examples menu), grouped
  /// into submenu categories in menu order:
  /// category -> (name -> asset directory under
  /// assets/examples/). Extracted to a fresh temp directory on
  /// open, like help patches they are read-only resources: the
  /// extracted copy is never the user's to overwrite (Save
  /// routes to Save As).
  static const Map<String, Map<String, String>>
  exampleProjectCategories = {
    'Basic Tutorials': {
      '01 Hello Serial Monitor': '01_hello_serial',
      '02 Turn an LED On': '02_led_on',
      '03 Blink an LED with metro': '03_led_blink',
      '04 Button Controls an LED': '04_button_led',
      '05 Button Toggle with Debounce': '05_button_toggle_debounce',
      '06 Hold the Button to Blink': '06_hold_to_blink_spigot',
      '07 Read a Potentiometer': '07_potentiometer_serial',
      '08 Knob Dims an LED': '08_pot_led_pwm',
      '09 Light Sensor Switches an LED': '09_light_sensor_threshold',
      '10 Hysteresis': '10_hysteresis',
      '11 Knob Turns a Servo': '11_servo_pot',
      '12 Servo Sweep': '12_servo_sweep',
      '13 Play Notes with tone': '13_tone_melody',
      '14 Random Blink': '14_random_blink',
      '15 Three LEDs in Sequence': '15_three_leds_gate',
      '16 Control from the Computer': '16_serial_control_led',
      '17 Stepper Motor': '17_stepper_uln2003',
    },
    'ARDX Compatible': {
      'ARDX CIRC-01 Blinking LED': 'ardx01_blinking_led',
      'ARDX CIRC-02 8 LED Fun': 'ardx02_eight_leds',
      'ARDX CIRC-03 Spin Motor Spin': 'ardx03_spin_motor',
      'ARDX CIRC-04 A Single Servo': 'ardx04_single_servo',
      'ARDX CIRC-05 8 More LEDs (74HC595)': 'ardx05_shift_register',
      'ARDX CIRC-06 Music': 'ardx06_music',
      'ARDX CIRC-07 Button Pressing': 'ardx07_button_pressing',
      'ARDX CIRC-08 Twisting': 'ardx08_twisting',
      'ARDX CIRC-09 Light': 'ardx09_light',
      'ARDX CIRC-10 Temperature': 'ardx10_temperature',
      'ARDX CIRC-11 Larger Loads': 'ardx11_larger_loads',
      'ARDX CIRC-12 Colorful Light': 'ardx12_colorful_light',
      'ARDX CIRC-13 Vibration': 'ardx13_vibration',
    },
  };

  /// All bundled example projects, flattened across the
  /// [exampleProjectCategories] submenus in menu order:
  /// name -> asset directory under assets/examples/.
  static Map<String, String> get exampleProjects => {
    for (final category in exampleProjectCategories.values)
      ...category,
  };

  /// Extract example [name] to a new temp directory and return
  /// the read-only project plus its first patch path (sorted).
  static Future<({ArProject project, String? firstPatch})>
  extractExampleProject(String name) async {
    final dirName = exampleProjects[name];
    if (dirName == null) {
      throw ArgumentError('unknown example project: $name');
    }
    final prefix = 'assets/examples/$dirName/';
    final keys = bundledAssetKeys.where((k) => k.startsWith(prefix)).toList()
      ..sort();
    // Filesystem checkout first (same policy as help patches):
    // copy from ../assets so edits there show without rebuild.
    final fs = filesystemAssetsDir();
    final root = await Directory.systemTemp.createTemp('ardestan-example-');
    final dest = Directory('${root.path}/$dirName');
    await dest.create(recursive: true);
    if (fs != null && await Directory('$fs/examples/$dirName').exists()) {
      await for (final entity in Directory('$fs/examples/$dirName').list()) {
        if (entity is File) {
          final base = entity.path.split(RegExp(r'[/\\]')).last;
          await entity.copy('${dest.path}/$base');
        }
      }
    } else {
      if (keys.isEmpty) {
        throw StateError('example project not bundled: $name');
      }
      for (final key in keys) {
        final relative = key.substring(prefix.length);
        if (relative.contains('..')) continue;
        final file = File('${dest.path}/$relative');
        await file.parent.create(recursive: true);
        final data = await rootBundle.load(key);
        await file.writeAsBytes(data.buffer.asUint8List());
      }
    }
    final loaded = await ArProject.load('${dest.path}/$dirName.arp');
    final project = ArProject(
      dir: loaded.dir,
      setting: loaded.setting,
      projectFile: loaded.projectFile,
      readOnly: true,
    );
    final patches = await project.listPatches();
    return (
      project: project,
      firstPatch: patches.isEmpty ? null : patches.first,
    );
  }

  /// Directory to pass as `assetsDir` to [ArduinoSourceCodeGenerator]:
  /// contains `ardestan/` and `object/`. Extracts the bundled
  /// templates to a temp directory when no filesystem copy exists.
  static Future<String> generatorAssetsDir() async {
    final fs = filesystemAssetsDir();
    if (fs != null) return '$fs/arduino';
    if (_extractedArduinoDir != null) return _extractedArduinoDir!;
    // Per-process unique extraction dir (L9): a predictable
    // shared temp path let instances race / a stranger plant
    // templates.
    final root = await Directory.systemTemp.createTemp(
      'ardestan-flutter-assets-',
    );
    final arduinoRoot = Directory('${root.path}/arduino');
    for (final key in bundledAssetKeys) {
      if (!key.startsWith('assets/arduino/')) continue;
      final relative = key.substring('assets/arduino/'.length);
      final file = File('${arduinoRoot.path}/$relative');
      await file.parent.create(recursive: true);
      final data = await rootBundle.load(key);
      await file.writeAsBytes(data.buffer.asUint8List());
    }
    _extractedArduinoDir = arduinoRoot.path;
    return arduinoRoot.path;
  }
}

int _bytesHash(List<int> bytes) {
  var hash = 0x811c9dc5;
  for (final byte in bytes) {
    hash ^= byte;
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  return hash;
}

class BundledArduinoCli {
  BundledArduinoCli._();

  /// Extracts the bundled signed arduino-cli.exe (Windows) to the
  /// settings directory and returns its path, or null elsewhere.
  static Future<String?> bundledArduinoCliPath() async {
    if (!Platform.isWindows) return null;
    try {
      final dir = Directory(
        '${AppSettings.settingsDirectoryPath()}/arduino-cli',
      );
      final file = File('${dir.path}/arduino-cli.exe');
      // Refresh when the bundled copy differs (L9: app updates
      // never refreshed it, and a partial >1MB write was trusted
      // forever). Compare length + a cheap content hash.
      final data = await rootBundle.load('assets/arduino-cli/arduino-cli.exe');
      final bytes = data.buffer.asUint8List();
      var upToDate = false;
      if (await file.exists() && await file.length() == bytes.length) {
        final existing = await file.readAsBytes();
        upToDate = _bytesHash(existing) == _bytesHash(bytes);
      }
      if (!upToDate) {
        await dir.create(recursive: true);
        final tmp = File('${file.path}.tmp');
        await tmp.writeAsBytes(bytes, flush: true);
        try {
          await tmp.rename(file.path);
        } on FileSystemException {
          if (await file.exists()) await file.delete();
          await tmp.rename(file.path);
        }
      }
      return file.path;
    } catch (e) {
      stderr.writeln(
        'Bundled arduino-cli could not be extracted. '
        'Cause: ${describeError(e)}',
      );
      return null;
    }
  }
}
