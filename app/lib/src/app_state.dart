import 'dart:ui';

import 'package:ardestan/ardestan.dart';
import 'package:flutter/foundation.dart';

import 'app_settings.dart';
import 'editor_state.dart';

/// Session state for one main window: the single holder the window
/// listens to.
///
/// Responsibilities are split three ways, and this class is the
/// seam between them:
///
///  * [editor] ([EditorController]) owns document/project state:
///    open tabs and their undo/selection/view state, the open
///    project, the console, the clipboard and the class database.
///  * [settings] ([AppSettings]) owns persisted preferences
///    (settings.json): last folders/project, arduino-cli path and
///    additional URLs, layout sizes, recent projects.
///  * [AppState] itself owns the remaining per-window session
///    state that used to be scattered fields on `_MainWindowState`:
///    tool configuration mirrored from [settings], help-patch
///    names, layout sizes, the selected info tab, the last canvas
///    size, and the project-class registry/watchdog stamps.
///
/// `_MainWindowState` keeps only widget resources (focus node,
/// canvas key, scroll controller, watchdog timer, serial monitor)
/// and dialog/menu orchestration. It rebuilds from this notifier
/// alone: editor changes are forwarded here, so part-file
/// extensions mutate state through [editor]/[AppState] methods
/// instead of calling `setState`/`_refresh`.
class AppState extends ChangeNotifier {
  AppState({
    required this.editor,
    required this.settings,
    List<String> helpNames = const <String>[],
  }) : _helpNames = List<String>.of(helpNames),
       _arduinoCliPath = settings.arduinoCliPath ?? 'arduino-cli',
       _additionalUrls = settings.additionalUrls,
       _explorerWidth = settings.explorerWidth.clamp(120.0, 480.0),
       _infoHeight = settings.infoHeight.clamp(80.0, 600.0) {
    editor.addListener(_forwardEditorChange);
  }

  /// Document/project/console/clipboard state.
  final EditorController editor;

  /// Persisted preferences.
  final AppSettings settings;

  void _forwardEditorChange() => notifyListeners();

  @override
  void dispose() {
    editor.removeListener(_forwardEditorChange);
    super.dispose();
  }

  // ---------------------------------------------------------------
  // Tool configuration (mirrored from settings; Preferences edits
  // go through [updateToolSettings], which persists them)

  String _arduinoCliPath;
  List<String> _additionalUrls;

  String get arduinoCliPath => _arduinoCliPath;
  List<String> get additionalUrls => _additionalUrls;

  ArduinoCli get cli =>
      ArduinoCli(executable: _arduinoCliPath, additionalUrls: _additionalUrls);

  /// Adopts the bundled arduino-cli path for this session only
  /// (not persisted, as before: only a Preferences edit persists).
  void useBundledArduinoCli(String path) {
    _arduinoCliPath = path;
    notifyListeners();
  }

  /// Applies a Preferences edit and persists it.
  void updateToolSettings({
    required String arduinoCliPath,
    required List<String> additionalUrls,
  }) {
    _arduinoCliPath = arduinoCliPath;
    _additionalUrls = additionalUrls;
    settings.arduinoCliPath = _arduinoCliPath;
    settings.additionalUrls = _additionalUrls;
    notifyListeners();
  }

  // ---------------------------------------------------------------
  // Help patches

  List<String> _helpNames;
  List<String> get helpNames => _helpNames;

  set helpNames(List<String> names) {
    _helpNames = names;
    notifyListeners();
  }

  // ---------------------------------------------------------------
  // Layout (persisted on drag end, as before)

  double _explorerWidth;
  double _infoHeight;
  int _infoTab = 0;
  int _sidebarTab = 0;

  double get explorerWidth => _explorerWidth;
  double get infoHeight => _infoHeight;

  /// 0 = Project Explorer, 1 = Layers. Session-only (not
  /// persisted): the window always opens on the project tree,
  /// as before the Layers tab existed.
  int get sidebarTab => _sidebarTab;

  set sidebarTab(int index) {
    if (_sidebarTab == index) return;
    _sidebarTab = index;
    notifyListeners();
  }

  /// 0 = Console, 1 = Serial Monitor.
  int get infoTab => _infoTab;

  set infoTab(int index) {
    if (_infoTab == index) return;
    _infoTab = index;
    notifyListeners();
  }

  void resizeExplorerBy(double dx) {
    _explorerWidth = (_explorerWidth + dx).clamp(120.0, 480.0);
    notifyListeners();
  }

  void persistExplorerWidth() => settings.explorerWidth = _explorerWidth;

  void resizeInfoBy(double dy) {
    _infoHeight = (_infoHeight - dy).clamp(80.0, 600.0);
    notifyListeners();
  }

  void persistInfoHeight() => settings.infoHeight = _infoHeight;

  /// Last laid-out canvas size, for centering Put/zoom actions.
  /// Written during layout, so it deliberately does not notify.
  Size canvasSize = const Size(800, 600);

  // ---------------------------------------------------------------
  // Project class registry / watchdog bookkeeping. The classes
  // themselves live in [EditorController.db]; these track which
  // ones came from the open project (so they can be unregistered
  // on close/reload) and the file stamps the watchdog compares.

  final Set<String> projectClassNames = <String>{};
  Map<String, String> projectFileStamps = <String, String>{};

  /// The class database / project file list changed outside the
  /// editor's own notifications (project classes re-registered,
  /// UDO created/updated, watchdog reload): rebuild menus/panes.
  void projectClassesChanged() => notifyListeners();
}
