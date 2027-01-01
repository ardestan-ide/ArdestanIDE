import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:ardestan/ardestan.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_settings.dart';
import 'app_state.dart';
import 'assets.dart';
import 'button_attachment.dart';
import 'dialogs.dart';
import 'editor_state.dart';
import 'image_import.dart';
import 'layers_pane.dart';
import 'open_in_file_manager.dart';
import 'patch_canvas.dart';
import 'pdf_viewer.dart';
import 'preferences_dialog.dart';
import 'serial_monitor.dart';
import 'text_editor.dart';
import 'tree_file_ops.dart';
import 'udo_wizard.dart';

part 'build_runner.dart';
part 'main_window_menus.dart';
part 'project_operations.dart';
part 'tab_management.dart';

/// Main IDE window: menu bar (File/Edit/Put/Project/Tools/Help,
/// mirroring Java MainWindow), left sidebar with Project
/// Explorer / Layers tabs, patch canvas in the center, console
/// at the bottom.
///
/// State lives in [AppState] (session/settings/layout) and its
/// [AppState.editor] (documents/project/console); this widget's
/// state keeps only widget resources and dialog orchestration
/// (see app_state.dart for the split).
class MainWindow extends StatefulWidget {
  const MainWindow({
    super.key,
    this.controller,
    this.helpNames,
    this.appState,
    this.pdfDocumentLoader,
  });

  /// Injectable for tests; normally created internally and the class
  /// database is loaded asynchronously.
  final EditorController? controller;
  final List<String>? helpNames;

  /// Injectable for tests (e.g. with in-memory settings); normally
  /// created from [controller]/[helpNames] and the persisted
  /// [AppSettings.instance].
  final AppState? appState;

  /// Injectable for tests; normally PDFium via pdfrx_engine
  /// (see pdf_viewer.dart).
  final PdfDocumentLoader? pdfDocumentLoader;

  @override
  State<MainWindow> createState() => _MainWindowState();
}

class _MainWindowState extends State<MainWindow> with WidgetsBindingObserver {
  late final AppState app;

  /// Document/project state (see [AppState.editor]).
  EditorController get c => app.editor;

  ArduinoCli get _cli => app.cli;

  /// Drives the active PDF tab's viewer from the Edit menu /
  /// zoom shortcuts (see pdf_viewer.dart).
  final PdfViewerController _pdfViewerController = PdfViewerController();

  final FocusNode _canvasFocus = FocusNode();
  final GlobalKey<PatchCanvasState> _canvasKey = GlobalKey<PatchCanvasState>();
  final ScrollController _consoleScroll = ScrollController();
  Timer? _watchdog;
  Timer? _windowSizeTimer;
  Size? _pendingWindowSize;
  late final SerialMonitorController _serialMonitor;

  /// Intercepts window close / OS exit requests so unsaved work
  /// gets the same prompt as File > Quit (H5). The desktop
  /// embedders route the X button through didRequestAppExit.
  AppLifecycleListener? _lifecycleListener;
  bool _exitRequestInProgress = false;
  int _lastConsoleCount = 0;

  // Ownership (L6): only dispose what this window created.
  late final bool _ownsAppState;
  late final bool _ownsEditor;

  // Project-operation serialization (M13/S1): a generation
  // token invalidates stale async work after project switch /
  // close, and a queue serializes registration/watchdog/refresh.
  int _projectGeneration = 0;
  Future<void> _projectOpTail = Future<void>.value();

  // Project-pane entry cache (M14), keyed by project + stamps.
  String? _entriesCacheKey;
  List<FileSystemEntity> _entriesCache = const [];

  // Arrow-nudge coalescing (M4).
  DateTime? _lastNudgeTime;
  int? _lastNudgeDocumentId;
  bool _missingProjectLogged = false;

  @override
  void initState() {
    super.initState();
    _ownsAppState = widget.appState == null;
    _ownsEditor = widget.appState == null && widget.controller == null;
    app =
        widget.appState ??
        AppState(
          editor: widget.controller ?? EditorController(db: ArClassDatabase()),
          settings: AppSettings.instance,
          helpNames: widget.helpNames ?? const <String>[],
        );
    HardwareKeyboard.instance.addHandler(_onKey);
    // Persist the window size (Java preferences) so the runner
    // can restore it next launch. Only for the real app state:
    // injected test states must not write the user's settings.
    if (_ownsAppState) {
      WidgetsBinding.instance.addObserver(this);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _recordWindowSize();
      });
    }
    _lifecycleListener = AppLifecycleListener(
      onExitRequested: _onExitRequested,
    );
    _serialMonitor = SerialMonitorController(log: c.log);
    c.addListener(_scrollConsole);
    _watchdog = Timer.periodic(
      const Duration(milliseconds: 1500),
      (_) => _watchdogTick(),
    );
    if (widget.helpNames == null && widget.appState == null) {
      ArdestanAssets.helpPatchNames().then((names) {
        if (mounted) app.helpNames = names;
      });
    }
    if (widget.controller == null && widget.appState == null) {
      // Sequenced startup (S1): class database first, then
      // reopen (which registers project classes into it), so
      // registration cannot be wiped by a late DB replacement.
      _startup();
    } else if (c.db.length == 0) {
      _loadClassDatabase();
    }
  }

  @override
  void didChangeMetrics() {
    if (!_ownsAppState || !mounted) return;
    // Debounce: a drag-resize emits a stream of metrics changes;
    // persist once it settles.
    final view = View.of(context);
    _pendingWindowSize = view.physicalSize / view.devicePixelRatio;
    _windowSizeTimer?.cancel();
    _windowSizeTimer = Timer(
      const Duration(milliseconds: 400),
      _flushWindowSize,
    );
  }

  void _recordWindowSize() {
    final view = View.of(context);
    final size = view.physicalSize / view.devicePixelRatio;
    app.settings.setWindowSize(size.width, size.height);
  }

  void _flushWindowSize() {
    final size = _pendingWindowSize;
    _pendingWindowSize = null;
    if (size != null) app.settings.setWindowSize(size.width, size.height);
  }

  @override
  void dispose() {
    _windowSizeTimer?.cancel();
    _flushWindowSize();
    if (_ownsAppState) WidgetsBinding.instance.removeObserver(this);
    _watchdog?.cancel();
    _lifecycleListener?.dispose();
    _serialMonitor.dispose();
    HardwareKeyboard.instance.removeHandler(_onKey);
    c.removeListener(_scrollConsole);
    _projectGeneration++;
    if (_ownsAppState) app.dispose();
    if (_ownsEditor) c.dispose();
    _canvasFocus.dispose();
    _consoleScroll.dispose();
    super.dispose();
  }

  Future<void> _startup() async {
    if (c.db.length == 0) await _loadClassDatabase();
    if (!mounted) return;
    _initArduinoCliAndFirstRun();
    await _reopenLastProject();
    if (!mounted) return;
  }

  Future<void> _loadClassDatabase() async {
    try {
      final db = await ArdestanAssets.loadClassDatabase();
      if (!mounted) return; // L6: no touching state after dispose.
      c.db = db;
      // Java logs nothing on class database load.
      c.touch(markDirty: false);
    } catch (e, st) {
      // Console only (no dialog at startup); stack trace to the
      // console/log only, never to a dialog (ERROR-HANDLING.md).
      c.log(
        'ERROR: ${describeError(e, action: 'Could not load the class database')}',
      );
      if (categorizeError(e) == ArdestanErrorCategory.programmingBug) {
        c.log('$st');
      }
    }
  }

  void _scrollConsole() {
    if (c.consoleLines.length == _lastConsoleCount) return;
    _lastConsoleCount = c.consoleLines.length;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_consoleScroll.hasClients) {
        _consoleScroll.jumpTo(_consoleScroll.position.maxScrollExtent);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: app,
      builder: (context, _) {
        return Title(
          title: c.windowTitle,
          color: Colors.black,
          child: Scaffold(
            body: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _menuBar(),
                const Divider(height: 1),
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _sidebarPane(),
                      MouseRegion(
                        cursor: SystemMouseCursors.resizeColumn,
                        child: GestureDetector(
                          onHorizontalDragUpdate: (details) =>
                              app.resizeExplorerBy(details.delta.dx),
                          onHorizontalDragEnd: (_) =>
                              app.persistExplorerWidth(),
                          child: Container(
                            width: 5,
                            color: const Color(0xFFD8DEDE),
                          ),
                        ),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _patchHeader(),
                            const Divider(height: 1),
                            Expanded(
                              child: !c.hasDocuments
                                  ? Container(
                                      color: Colors.white,
                                      alignment: Alignment.center,
                                      child: Text(
                                        c.project == null
                                            ? 'no active project.'
                                            : 'no patch open.',
                                        style: const TextStyle(
                                          color: Color(0xFF808080),
                                        ),
                                      ),
                                    )
                                  : c.active.isAttachment
                                  ? AttachmentTabView(
                                      key: ValueKey(c.active.id),
                                      button: c.active.attachmentButton!,
                                      data: c.active.attachmentData,
                                      controller: _pdfViewerController,
                                      loader: widget.pdfDocumentLoader,
                                      stateKey: c.active.id,
                                    )
                                  : c.active.isText
                                  ? TextEditorView(
                                      key: ValueKey(c.active.id),
                                      initialText: c.active.text,
                                      onChanged: c.setActiveText,
                                    )
                                  : LayoutBuilder(
                                      builder: (context, constraints) {
                                        app.canvasSize = constraints.biggest;
                                        return Focus(
                                          focusNode: _canvasFocus,
                                          autofocus: true,
                                          child: PatchCanvas(
                                            key: _canvasKey,
                                            controller: c,
                                            focusNode: _canvasFocus,
                                            onOpenHelp: _openHelpPatch,
                                            onEditCommentDialog:
                                                _editCommentDialog,
                                            onInsertImage: (patchPos) =>
                                                _insertImage(at: patchPos),
                                            onInsertButtonImage: (patchPos) =>
                                                _insertButton(
                                                  ArPatchButton.kindImage,
                                                  at: patchPos,
                                                ),
                                            onInsertButtonPdf: (patchPos) =>
                                                _insertButton(
                                                  ArPatchButton.kindPdf,
                                                  at: patchPos,
                                                ),
                                            onOpenButton: _openButton,
                                          ),
                                        );
                                      },
                                    ),
                            ),
                            MouseRegion(
                              cursor: SystemMouseCursors.resizeRow,
                              child: GestureDetector(
                                onVerticalDragUpdate: (details) =>
                                    app.resizeInfoBy(details.delta.dy),
                                onVerticalDragEnd: (_) =>
                                    app.persistInfoHeight(),
                                child: Container(
                                  height: 5,
                                  color: const Color(0xFFD8DEDE),
                                ),
                              ),
                            ),
                            _console(),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
