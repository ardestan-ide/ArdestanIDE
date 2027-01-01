/// Project handling for Ardestan.
///
/// Faithful Dart port of `org.ardestan.json.JsonProjectSetting` (the
/// content of a `.arp` project file) and the project-file parts of
/// `org.ardestan.misc.ProjectSetting` (`loadProjectFile`,
/// `saveCurrentProject`, project / Arduino project directories).
///
/// Not ported here: the Java singleton, recent-project list, window
/// size, additional board-manager URLs and other IDE preferences
/// (`.ardestan_ide.properties`), and the directory-change listeners;
/// those belong to the GUI layer. A project directory contains the
/// `.arp` file, the `.ard` patch files, any subpatch `.ard` /
/// user-defined object `.aud` files, and an Arduino project
/// subdirectory named after the project directory.
library;

import 'dart:convert';
import 'dart:io';

import 'atomic_file.dart';
import 'errors.dart';
import 'json_codec.dart';
import 'model.dart';

/// Settings stored in a `.arp` file: `JsonProjectSetting`.
///
/// All fields start unset/false. Canonical form writes the null
/// strings explicitly (audit C2); old files with the nulls omitted
/// still load and are migrated on the next save.
class ProjectSettings {
  /// Fully qualified board name for arduino-cli, e.g.
  /// `arduino:avr:uno`.
  String? fqbn;

  /// Serial port name, e.g. `COM3` or `/dev/ttyACM0`.
  String? portName;

  /// Human-readable board name.
  String? boardName;

  bool usePROGMEMforConnections;
  bool usePROGMEMforOutlets;

  ProjectSettings({
    this.fqbn,
    this.portName,
    this.boardName,
    this.usePROGMEMforConnections = false,
    this.usePROGMEMforOutlets = false,
  });

  factory ProjectSettings.fromJson(JsonObject json) => ProjectSettings(
        fqbn: jsonStringOrNull(json, 'fqbn'),
        portName: jsonStringOrNull(json, 'portName'),
        boardName: jsonStringOrNull(json, 'boardName'),
        usePROGMEMforConnections: jsonBool(json, 'usePROGMEMforConnections'),
        usePROGMEMforOutlets: jsonBool(json, 'usePROGMEMforOutlets'),
      );

  /// Parses `.arp` file content; empty text (Gson: null setting)
  /// yields default settings, as in Java.
  static ProjectSettings fromJsonString(String text) {
    text = stripUtf8Bom(text);
    if (text.trim().isEmpty) return ProjectSettings();
    final decoded = jsonDecode(text);
    if (decoded == null) return ProjectSettings();
    return ProjectSettings.fromJson(asJsonObject(decoded));
  }

  /// Keys in the Java field declaration order.
  JsonObject toJson() => <String, Object?>{
        'fqbn': fqbn,
        'portName': portName,
        'boardName': boardName,
        'usePROGMEMforConnections': usePROGMEMforConnections,
        'usePROGMEMforOutlets': usePROGMEMforOutlets,
      };

  @override
  String toString() => 'ProjectSettings(fqbn: $fqbn, portName: $portName, '
      'boardName: $boardName, '
      'usePROGMEMforConnections: $usePROGMEMforConnections, '
      'usePROGMEMforOutlets: $usePROGMEMforOutlets)';
}

/// An Ardestan project: a directory plus its [ProjectSettings].
class ArProject {
  /// The project directory (the directory containing the `.arp`
  /// file).
  Directory dir;

  ProjectSettings setting;

  /// The `.arp` file this project was loaded from / will be saved
  /// to. When null, [save] uses `<dir>/<projectName>.arp`.
  File? projectFile;

  ArProject({
    required this.dir,
    ProjectSettings? setting,
    this.projectFile,
    this.readOnly = false,
  }) : setting = setting ?? ProjectSettings();

  /// Bundled example project (extracted copy): its files are
  /// help-like resources and must never be overwritten; Save
  /// routes to Save As and [save] refuses.
  final bool readOnly;

  /// Project name: the project directory's name, as in Java.
  /// A root directory (`/`, a Windows drive root) has no name;
  /// that is a user error naming the path, not a raw [StateError]
  /// (audit L8).
  String get projectName {
    final parts =
        dir.absolute.path.split(RegExp(r'[/\\]')).where((s) => s.isNotEmpty);
    if (parts.isEmpty) {
      throw ArdestanException(
        ArdestanErrorCategory.userError,
        'a project cannot be in a root directory, which has no '
        'project name',
        path: dir.absolute.path,
        nextAction: 'Choose a named project directory instead.',
      );
    }
    return parts.last;
  }

  /// Where the generated Arduino sketch goes:
  /// `<projectDir>/<projectName>`, as in Java's
  /// `getArduinoProjectDirectory()`.
  Directory get arduinoProjectDirectory =>
      Directory('${dir.path}/$projectName');

  /// Loads a project from its `.arp` file. The project directory is
  /// the file's parent directory. An empty file (Gson: null setting)
  /// yields default settings, as in Java.
  static Future<ArProject> load(String arpPath) async {
    final file = File(arpPath);
    final ProjectSettings setting;
    try {
      setting = ProjectSettings.fromJsonString(await file.readAsString());
    } catch (e) {
      throw wrapFileError(e, what: 'project file', path: arpPath);
    }
    return ArProject(
      dir: file.absolute.parent,
      setting: setting,
      projectFile: file.absolute,
    );
  }

  /// Creates a new project directory (if needed) with a `.arp` file
  /// named after it, and saves the settings. Convenience for the
  /// CLI/GUI "new project" flow; Java does this through its dialogs.
  ///
  /// Refuses to overwrite an existing `<dirname>.arp`: pointing
  /// "new project" at an existing project directory used to replace
  /// its board/port/PROGMEM settings with defaults, silently. The
  /// caller decides whether to [load] the existing project instead.
  static Future<ArProject> create(
    String dirPath, {
    ProjectSettings? setting,
  }) async {
    final dir = Directory(dirPath);
    await dir.create(recursive: true);
    final project = ArProject(dir: dir.absolute, setting: setting);
    final arpFile = File('${project.dir.path}/${project.projectName}.arp');
    if (await FileSystemEntity.type(arpFile.path, followLinks: false) !=
        FileSystemEntityType.notFound) {
      throw ArdestanException(
        ArdestanErrorCategory.userError,
        'a project file already exists there; creating a new '
        'project would overwrite its settings',
        path: arpFile.path,
        nextAction: 'Open the existing project, or choose a '
            'different directory for the new project.',
      );
    }
    project.projectFile = arpFile;
    await project.save();
    return project;
  }

  /// Writes the `.arp` file in the Java format (Gson, tab indent),
  /// atomically (temp sibling + rename, as Java's
  /// `AtomicFiles.writeUtf8` in ProjectSetting): a crash or failure
  /// mid-write keeps the previous project settings.
  /// A failed save throws an [ArdestanException] and leaves the
  /// in-memory setting untouched, so the caller can retry.
  Future<void> save() async {
    if (readOnly) {
      throw ArdestanException(
        ArdestanErrorCategory.userError,
        'this is a bundled example project and cannot be '
        'overwritten',
        path: dir.path,
        nextAction: 'Use Save As to save your own copy first.',
      );
    }
    final file = projectFile ??= File('${dir.path}/$projectName.arp');
    try {
      await writeFileAtomically(
          file.path, encodeJsonLikeGson(setting.toJson()));
    } catch (e) {
      throw ArdestanException(
        ArdestanErrorCategory.userError,
        'the project setting could not be saved',
        path: file.path,
        cause: e,
        nextAction: 'Check that the project directory is writable, '
            'then try again.',
      );
    }
  }

  /// Full paths of the `.ard` patch files in the project directory
  /// (not recursive), sorted by path.
  Future<List<String>> listPatches() async {
    final patches = <String>[];
    await for (final entity in dir.list()) {
      if (entity is File && entity.path.toLowerCase().endsWith('.ard')) {
        patches.add(entity.path);
      }
    }
    patches.sort();
    return patches;
  }
}
