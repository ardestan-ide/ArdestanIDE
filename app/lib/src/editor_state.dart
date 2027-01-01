import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:ardestan/ardestan.dart';
import 'package:flutter/foundation.dart';

import 'geometry.dart';

/// One open patch tab: program, file identity, selection, view and
/// undo history. Tabs keep their own state when switching.
class PatchDocument {
  PatchDocument({
    ArProgram? program,
    this.patchPath,
    this.displayName,
    this.isText = false,
    this.text = '',
    this.attachmentButton,
    this.attachmentData,
    this.attachmentSourceDocumentId,
    this.readOnly = false,
  }) : program = program ?? ArProgram();

  /// Text editor tab (.cpp/.h/.hpp), Java TextProgramEditorPanel.
  /// A button-attachment tab (see [attachmentButton]) also sets
  /// this: it is a non-patch tab, so every patch-editing guard
  /// keyed on [isText] (selection, menus, save, build) applies
  /// to it unchanged, and [isAttachment] only selects how the
  /// tab body is rendered.
  final bool isText;

  /// Button-attachment tab: a snapshot copy of the button and
  /// its embedded document, opened from a patch button (PDF
  /// buttons open here; image buttons open a popup instead).
  /// The snapshot is independent of the source patch, so
  /// editing/deleting the button afterwards does not change
  /// the open tab. Null on patch/text tabs.
  final ArPatchButton? attachmentButton;
  final ArAttachmentData? attachmentData;

  /// Document id of the patch the attachment tab was opened
  /// from, so opening the same button again switches to the
  /// existing tab instead of duplicating it.
  final int? attachmentSourceDocumentId;

  bool get isAttachment => attachmentButton != null;

  String text;
  String savedText = '';

  static int _nextId = 1;
  final int id = _nextId++;

  ArProgram program;

  /// Path of the open patch (.ard/.arh), null for a new unsaved patch.
  String? patchPath;

  /// Shown instead of the file name for help patches (not savable
  /// to their original location).
  String? displayName;

  /// Example-project patch: editable in memory (like a help
  /// patch) but Save must not overwrite it; it routes to
  /// Save As, which clears this flag via markSaved.
  bool readOnly;
  bool dirty = false;

  /// Program JSON at last save/load; dirty is derived from it.
  String? savedSnapshot;

  /// Hash of the file content as last loaded/saved by us, for
  /// detecting external edits (M20). Null when unknown (untitled
  /// or loaded without reading the file here).
  String? diskContentHash;

  /// The file on disk no longer matches [diskContentHash]:
  /// someone else changed (or deleted) it since load/save.
  bool externalChanged = false;

  final Set<String> selectedInstances = <String>{};
  final Set<int> selectedComments = <int>{};
  final Set<int> selectedImages = <int>{};
  final Set<int> selectedButtons = <int>{};
  int? selectedConnection;

  double zoom = 1.0;
  Offset pan = Offset.zero;

  final List<String> undoStack = <String>[];
  final List<String> redoStack = <String>[];

  String get patchName {
    final p = patchPath;
    if (p == null) return displayName ?? 'untitled.ard';
    return p.split(RegExp(r'[/\\]')).last;
  }

  bool get isPristineUntitled =>
      !isText &&
      patchPath == null &&
      displayName == null &&
      !dirty &&
      program.instances.isEmpty &&
      program.comments.isEmpty &&
      program.connections.isEmpty &&
      program.images.isEmpty &&
      program.buttons.isEmpty;
}

/// Document/project state: shared class database / project /
/// console / clipboard, plus one [PatchDocument] per open tab.
///
/// This is the document layer only. Session/settings/layout state
/// lives in `AppState` (app_state.dart), persisted preferences in
/// `AppSettings`, and widget resources/dialog orchestration in
/// `_MainWindowState`; the window listens to `AppState`, which
/// forwards this controller's notifications.
///
/// All mutations that should be undoable go through [mutate] (or an
/// explicit [beginTransaction] for drags), which snapshots the whole
/// program as JSON - patches are small, so this is simple and exact.
class EditorController extends ChangeNotifier {
  /// GUI connection caps (generated-code limits): at most 1024
  /// connections in a patch and at most 63 outgoing cords from
  /// one object. [addConnection] rejects additions beyond these;
  /// a loaded file that already exceeds them is left as-is.
  static const int maxConnections = 1024;
  static const int maxOutgoingCordsPerObject = 63;

  /// Console / undo caps (M18): a chatty board or a long session
  /// must not grow memory (and rebuild cost) without bound.
  static const int maxConsoleLines = 10000;
  static const int maxUndoDepth = 100;

  /// Canonical identity key for a file path (M9): separators
  /// unified, `.`/`..` resolved lexically, trailing slash
  /// dropped, and case folded on case-insensitive filesystems
  /// (Windows/macOS default), so `/tmp/proj/./main.ard` and
  /// `/TMP/PROJ/main.ard` are the same tab there.
  static String pathKey(String path, {bool? caseInsensitive}) {
    var p = path.replaceAll('\\', '/');
    final isAbsolute = p.startsWith('/') || RegExp(r'^[A-Za-z]:/').hasMatch(p);
    final drive = RegExp(r'^[A-Za-z]:').hasMatch(p) ? p.substring(0, 2) : '';
    if (drive.isNotEmpty) p = p.substring(2);
    final parts = <String>[];
    for (final part in p.split('/')) {
      if (part.isEmpty || part == '.') continue;
      if (part == '..') {
        if (parts.isNotEmpty && parts.last != '..') {
          parts.removeLast();
        } else if (!isAbsolute) {
          parts.add(part);
        }
      } else {
        parts.add(part);
      }
    }
    var key =
        '${drive.toUpperCase()}${isAbsolute ? '/' : ''}${parts.join('/')}';
    if (key.isEmpty) key = isAbsolute ? '/' : '.';
    final fold = caseInsensitive ?? (Platform.isWindows || Platform.isMacOS);
    return fold ? key.toLowerCase() : key;
  }

  /// True when [path] is [dir] itself or inside it, by canonical
  /// path segments -- `/tmp/proj2/x.ard` is NOT inside
  /// `/tmp/proj` (M9 prefix-containment bug).
  static bool isPathInside(String path, String dir) {
    final p = pathKey(path);
    final d = pathKey(dir);
    return p == d || p.startsWith(d.endsWith('/') ? d : '$d/');
  }

  /// Small stable content hash (FNV-1a) for external-change
  /// detection; not cryptographic, just change detection.
  static String contentHash(String content) {
    var hash = 0x811c9dc5;
    for (final unit in content.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    return '${content.length}:$hash';
  }

  EditorController({required this.db, ArProgram? program}) {
    // Java starts with no tab; a tab appears when a patch is
    // created or opened.
    if (program != null) {
      final doc = PatchDocument(program: program);
      doc.savedSnapshot = doc.program.toJsonString();
      documents.add(doc);
    }
  }

  /// Placeholder returned by [active] when no tab is open, so
  /// read-only delegations stay safe. Never shown as a tab.
  final PatchDocument _noDocument = PatchDocument();

  bool get hasDocuments => documents.isNotEmpty;

  ArClassDatabase db;

  /// Open patch tabs, in tab-bar order.
  final List<PatchDocument> documents = <PatchDocument>[];
  int activeIndex = 0;

  PatchDocument get active =>
      documents.isEmpty ? _noDocument : documents[activeIndex];

  // Active-document delegations, so callers keep a simple API.
  ArProgram get program => active.program;
  set program(ArProgram value) => active.program = value;
  String? get patchPath => active.patchPath;
  set patchPath(String? value) => active.patchPath = value;
  String? get displayName => active.displayName;
  set displayName(String? value) => active.displayName = value;
  bool get dirty => active.dirty;
  set dirty(bool value) => active.dirty = value;
  Set<String> get selectedInstances => active.selectedInstances;
  Set<int> get selectedComments => active.selectedComments;
  Set<int> get selectedImages => active.selectedImages;
  Set<int> get selectedButtons => active.selectedButtons;
  int? get selectedConnection => active.selectedConnection;
  set selectedConnection(int? value) => active.selectedConnection = value;
  double get zoom => active.zoom;
  set zoom(double value) => active.zoom = value;
  Offset get pan => active.pan;
  set pan(Offset value) => active.pan = value;

  ArProject? project;

  /// .ard files in the project directory (full paths).
  List<String> projectPatches = <String>[];

  final List<String> consoleLines = <String>[];
  bool busy = false;

  // Log notification coalescing (M18): a chatty board / cli can
  // call log() thousands of times in one event-loop turn; one
  // rebuild per turn is enough.
  bool _logNotifyScheduled = false;
  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  // Clipboard: deep copies plus connections internal to the copy.
  List<ArInstance> _clipInstances = <ArInstance>[];
  List<ArComment> _clipComments = <ArComment>[];
  List<ArConnection> _clipConnections = <ArConnection>[];
  List<ArPatchImage> _clipImages = <ArPatchImage>[];

  /// Embedded bytes for [_clipImages], keyed as in the source
  /// program; paste re-keys them into the target program,
  /// de-duplicating identical content already there.
  Map<String, ArImageData> _clipImageData = <String, ArImageData>{};
  List<ArPatchButton> _clipButtons = <ArPatchButton>[];

  /// Embedded documents for [_clipButtons], as [_clipImageData].
  Map<String, ArAttachmentData> _clipAttachmentData =
      <String, ArAttachmentData>{};

  /// Java `Clipboard.sequentialCopyTimes` plus its source editor:
  /// copy sets the count to 1; pasting into the same editor uses
  /// count * (12, 8) and increments, while the first paste into a
  /// different editor resets the count to 0 (offset (0, 0)) and
  /// makes that editor the source.
  int _sequentialPasteCount = 0;
  int? _clipboardSourceDocumentId;

  // Patch editing/selection state is meaningless on a text tab
  // (its [PatchDocument.program] is an unused placeholder), so
  // these report empty there and the editing operations below
  // no-op: a stray menu/keyboard action must not mutate an
  // invisible program (bug audit H9).
  bool get canUndo => !active.isText && active.undoStack.isNotEmpty;
  bool get canRedo => !active.isText && active.redoStack.isNotEmpty;
  bool get hasSelection =>
      !active.isText &&
      (selectedInstances.isNotEmpty ||
          selectedComments.isNotEmpty ||
          selectedImages.isNotEmpty ||
          selectedButtons.isNotEmpty ||
          selectedConnection != null);
  bool get hasClipboard =>
      _clipInstances.isNotEmpty ||
      _clipComments.isNotEmpty ||
      _clipImages.isNotEmpty ||
      _clipButtons.isNotEmpty;
  bool get anyDirty => documents.any((d) => d.dirty);

  void _updateDirty() => _updateDirtyFor(active);

  void _updateDirtyFor(PatchDocument doc) {
    if (doc.isText) {
      doc.dirty = doc.text != doc.savedText;
      return;
    }
    final saved = doc.savedSnapshot;
    doc.dirty = saved == null
        ? doc.program.instances.isNotEmpty ||
              doc.program.comments.isNotEmpty ||
              doc.program.connections.isNotEmpty ||
              doc.program.images.isNotEmpty ||
              doc.program.buttons.isNotEmpty
        : doc.program.toJsonString() != saved;
  }

  String get patchName {
    final p = patchPath;
    if (p == null) return displayName ?? 'untitled.ard';
    return p.split(RegExp(r'[/\\]')).last;
  }

  /// Window title: the application name, then the Java
  /// project/board/port format:
  /// `Ardestan-IDE — Project01.arp: Arduino UNO R4 WiFi@no
  /// port selected`.
  String get windowTitle {
    final proj = project;
    final setting = proj?.setting;
    final projectPart = proj == null
        ? 'no project selected yet'
        : (proj.projectFile?.path.split(RegExp(r'[/\\]')).last ??
              '${proj.projectName}.arp');
    final board = setting?.boardName;
    final port = setting?.portName;
    return 'Ardestan-IDE \u2014 $projectPart: '
        '${board ?? 'no board selected'}'
        '@${port ?? 'no port selected'}';
  }

  void log(String line) {
    for (final part in line.split('\n')) {
      // Java console: CR overwrites the current line.
      if (part.contains('\r')) {
        final segments = part.split('\r');
        if (consoleLines.isNotEmpty && segments.first.isEmpty) {
          consoleLines[consoleLines.length - 1] = segments.last;
        } else {
          consoleLines.add(segments.last);
        }
      } else {
        consoleLines.add(part);
      }
    }
    if (consoleLines.length > maxConsoleLines) {
      consoleLines.removeRange(0, consoleLines.length - maxConsoleLines);
    }
    if (!_logNotifyScheduled) {
      _logNotifyScheduled = true;
      scheduleMicrotask(() {
        _logNotifyScheduled = false;
        if (!_disposed) notifyListeners();
      });
    }
  }

  void clearConsole() {
    consoleLines.clear();
    notifyListeners();
  }

  void setBusy(bool value) {
    busy = value;
    notifyListeners();
  }

  // ---------------------------------------------------------------
  // Undo plumbing

  String _snapshot() => program.toJsonString();

  void _restore(String snapshot) {
    program = ArProgram.fromJsonString(snapshot);
    clearSelection(notify: false);
    _updateDirty();
    notifyListeners();
  }

  // Redo stack saved by [beginTransaction] so a drag that ends
  // where it started can restore it (M4: jitter ate redo). The
  // transaction is bound to its document: ending it while a
  // different tab is active (tab switch mid-drag) must roll
  // back the transaction's own tab, not compare/pop the active
  // tab's stacks.
  List<String>? _transactionRedoBackup;
  String? _transactionSnapshot;
  int? _transactionDocumentId;

  void _pushUndo(String snapshot) {
    active.undoStack.add(snapshot);
    if (active.undoStack.length > maxUndoDepth) {
      active.undoStack.removeRange(0, active.undoStack.length - maxUndoDepth);
    }
  }

  /// Push an undo snapshot without changing anything yet (drag start).
  /// Pair with [endTransaction]: a transaction that changed
  /// nothing is rolled back out of the undo stack and the redo
  /// stack it cleared is restored.
  void beginTransaction() {
    if (documents.isEmpty || active.isText) return;
    // A second begin for the same document with no change since
    // the first (arrow-key nudge burst, then a drag grab before
    // any movement) must not push a duplicate undo entry whose
    // undo is a visible no-op. A begin after a change (nudge,
    // then drag) starts a fresh transaction as before; the
    // earlier entry stays as its own undo step.
    if (_transactionDocumentId == active.id &&
        _transactionSnapshot == _snapshot()) {
      return;
    }
    _transactionDocumentId = active.id;
    _transactionSnapshot = _snapshot();
    _transactionRedoBackup = List<String>.of(active.redoStack);
    _pushUndo(_transactionSnapshot!);
    active.redoStack.clear();
  }

  /// Finish a [beginTransaction] drag. No-op change: drop the
  /// undo entry and restore redo (M4/M19).
  void endTransaction() {
    final snapshot = _transactionSnapshot;
    final redoBackup = _transactionRedoBackup;
    final documentId = _transactionDocumentId;
    _transactionSnapshot = null;
    _transactionRedoBackup = null;
    _transactionDocumentId = null;
    if (snapshot == null || documents.isEmpty) return;
    final doc = documents.where((d) => d.id == documentId).firstOrNull;
    if (doc == null || doc.isText) return;
    if (doc.program.toJsonString() == snapshot &&
        doc.undoStack.isNotEmpty &&
        doc.undoStack.last == snapshot) {
      doc.undoStack.removeLast();
      if (redoBackup != null) {
        doc.redoStack
          ..clear()
          ..addAll(redoBackup);
      }
      _updateDirtyFor(doc);
      notifyListeners();
    }
  }

  /// Run an undoable mutation, transactionally (M19): if
  /// [change] throws, the program is restored from the pre-change
  /// snapshot and the error propagates; if it changed nothing, no
  /// undo entry is added and redo is left intact.
  void mutate(void Function() change) {
    if (documents.isEmpty || active.isText) return;
    final before = _snapshot();
    try {
      change();
    } catch (_) {
      program = ArProgram.fromJsonString(before);
      clearSelection(notify: false);
      _updateDirty();
      notifyListeners();
      rethrow;
    }
    if (_snapshot() == before) {
      _updateDirty();
      notifyListeners();
      return;
    }
    _pushUndo(before);
    active.redoStack.clear();
    _updateDirty();
    notifyListeners();
  }

  /// Non-undoable change notification (e.g. mid-drag movement; the
  /// transaction was begun at drag start).
  void touch({bool markDirty = true}) {
    if (markDirty) _updateDirty();
    notifyListeners();
  }

  void undo() {
    if (active.isText || active.undoStack.isEmpty) return;
    active.redoStack.add(_snapshot());
    _restore(active.undoStack.removeLast());
  }

  void redo() {
    if (active.isText || active.redoStack.isEmpty) return;
    _pushUndo(_snapshot());
    _restore(active.redoStack.removeLast());
  }

  // ---------------------------------------------------------------
  // Patch / project lifecycle

  /// Open [newProgram] in a tab. If a tab for [path] is already
  /// open, switch to it instead of duplicating. A pristine untitled
  /// active tab is replaced rather than left behind.
  void loadProgram(
    ArProgram newProgram,
    String? path, {
    bool readOnly = false,
  }) {
    if (path != null) {
      final existing = indexOfPath(path);
      if (existing >= 0) {
        activateDocument(existing);
        return;
      }
    }
    final doc = PatchDocument(
      program: newProgram,
      patchPath: path,
      readOnly: readOnly,
    );
    doc.savedSnapshot = newProgram.toJsonString();
    if (path != null) doc.diskContentHash = _hashFileIfPresent(path);
    if (documents.isNotEmpty && active.isPristineUntitled) {
      documents[activeIndex] = doc;
    } else {
      documents.add(doc);
      activeIndex = documents.length - 1;
    }
    notifyListeners();
  }

  /// Open a help patch tab, or switch to it if already open.
  void loadHelpProgram(ArProgram newProgram, String name) {
    final label = '$name.arh (help)';
    final existing = documents.indexWhere((d) => d.displayName == label);
    if (existing >= 0) {
      activateDocument(existing);
      return;
    }
    loadProgram(newProgram, null);
    active.displayName = label;
    notifyListeners();
  }

  void loadTextDocument(String path, String content) {
    final existing = indexOfPath(path);
    if (existing >= 0) {
      activateDocument(existing);
      return;
    }
    final doc = PatchDocument(patchPath: path, isText: true, text: content);
    doc.savedText = content;
    doc.diskContentHash = contentHash(content);
    if (documents.isNotEmpty && active.isPristineUntitled) {
      documents[activeIndex] = doc;
    } else {
      documents.add(doc);
      activeIndex = documents.length - 1;
    }
    notifyListeners();
  }

  /// Open a button's embedded document in its own tab (PDF
  /// buttons), or switch to the tab already open for that
  /// button of the active patch. [button]/[data] are copied,
  /// so the tab is a snapshot (see
  /// [PatchDocument.attachmentButton]). The tab title is the
  /// file name, falling back to the button label.
  void openAttachmentTab(ArPatchButton button, ArAttachmentData? data) {
    final sourceId = documents.isEmpty ? null : active.id;
    final existing = documents.indexWhere(
      (d) =>
          d.isAttachment &&
          d.attachmentSourceDocumentId == sourceId &&
          d.attachmentButton!.id == button.id,
    );
    if (existing >= 0) {
      activateDocument(existing);
      return;
    }
    final title = button.fileName.isNotEmpty
        ? button.fileName
        : (button.label.isNotEmpty ? button.label : 'attachment');
    final doc = PatchDocument(
      displayName: title,
      isText: true,
      attachmentButton: ArPatchButton.fromJson(button.toJson()),
      attachmentData: data == null
          ? null
          : ArAttachmentData.fromJson(data.toJson()),
      attachmentSourceDocumentId: sourceId,
    );
    doc.savedText = doc.text;
    if (documents.isNotEmpty && active.isPristineUntitled) {
      documents[activeIndex] = doc;
    } else {
      documents.add(doc);
      activeIndex = documents.length - 1;
    }
    notifyListeners();
  }

  void setActiveText(String value) {
    if (!active.isText) return;
    active.text = value;
    active.dirty = value != active.savedText;
    notifyListeners();
  }

  /// Mark a text document saved. [savedText] must be the exact
  /// string that was written (captured before the write) and
  /// [document] the tab it was written from, so edits made while
  /// the write was in flight stay dirty instead of being marked
  /// clean without reaching disk (bug audit H7).
  void markTextSaved({String? savedText, PatchDocument? document}) {
    final doc = document ?? active;
    doc.savedText = savedText ?? doc.text;
    doc.dirty = doc.text != doc.savedText;
    doc.diskContentHash = contentHash(doc.savedText);
    doc.externalChanged = false;
    notifyListeners();
  }

  /// Re-evaluate every box in every tab against the class database
  /// (Java watchdog subpatchUpdated): port counts and validity.
  /// Connections whose ports no longer exist are dropped; that is
  /// a document change, so the tab is marked dirty (recomputed
  /// against its saved snapshot), listeners are notified, and
  /// each dropped connection is logged (bug audit H8).
  void refreshInstanceInfo() {
    var changed = false;
    for (final doc in documents) {
      if (doc.isText) continue;
      var docChanged = false;
      for (final instance in doc.program.instances) {
        final parsed = instanceFromBoxText(
          instance.boxText,
          db,
          x: instance.x,
          y: instance.y,
        );
        if (parsed.numOfInlets != instance.numOfInlets ||
            parsed.numOfOutlets != instance.numOfOutlets ||
            parsed.valid != instance.valid) {
          instance.numOfInlets = parsed.numOfInlets;
          instance.numOfOutlets = parsed.numOfOutlets;
          instance.valid = parsed.valid;
          docChanged = true;
        }
      }
      final removed = <ArConnection>[];
      // Name map: with >1024 connections a linear instanceByName
      // per cord would be quadratic in patch size.
      final byName = <String, ArInstance>{
        for (final i in doc.program.instances) i.instanceName: i,
      };
      doc.program.connections.removeWhere((conn) {
        final src = byName[conn.src];
        final dest = byName[conn.dest];
        final dangling =
            src == null ||
            dest == null ||
            conn.outletNo < 0 ||
            conn.outletNo >= src.numOfOutlets ||
            conn.inletNo < 0 ||
            conn.inletNo >= dest.numOfInlets;
        if (dangling) removed.add(conn);
        return dangling;
      });
      if (removed.isNotEmpty) {
        docChanged = true;
        // Connection indices shifted; a stored selection index
        // would point at a different cord.
        doc.selectedConnection = null;
        for (final conn in removed) {
          log(
            'warning: removed connection ${conn.src}[${conn.outletNo}]'
            ' -> ${conn.dest}[${conn.inletNo}] in ${doc.patchName}: '
            'the port no longer exists',
          );
        }
      }
      if (docChanged) {
        changed = true;
        _updateDirtyFor(doc);
      }
    }
    if (changed) notifyListeners();
  }

  static String? _hashFileIfPresent(String path) {
    try {
      final file = File(path);
      if (!file.existsSync()) return null;
      return contentHash(file.readAsStringSync());
    } catch (_) {
      // Unreadable right after a successful load is not expected;
      // external-change detection simply stays off for this tab.
      return null;
    }
  }

  /// Re-check every open file against disk (M20, called from the
  /// watchdog). A file changed/deleted by another program marks
  /// its tab [PatchDocument.externalChanged] and logs once per
  /// distinct on-disk content; saving then asks before
  /// overwriting. Returns true when a new external change was
  /// found.
  bool checkExternalChanges() {
    var found = false;
    for (final doc in documents) {
      final path = doc.patchPath;
      final known = doc.diskContentHash;
      if (path == null || known == null) continue;
      final current = _hashFileIfPresent(path);
      if (current == known) {
        if (doc.externalChanged) {
          doc.externalChanged = false;
          found = true;
        }
        continue;
      }
      if (!doc.externalChanged) {
        doc.externalChanged = true;
        found = true;
        log(
          current == null
              ? 'warning: ${doc.patchName} was deleted or became '
                    'unreadable on disk; saving will recreate it'
              : 'warning: ${doc.patchName} changed on disk outside '
                    'Ardestan; saving will ask before overwriting it',
        );
      }
    }
    if (found) notifyListeners();
    return found;
  }

  /// Index of the tab for [path], or -1. Identity is the
  /// canonical [pathKey], not the raw string (M9).
  int indexOfPath(String path) {
    final key = pathKey(path);
    return documents.indexWhere(
      (d) => d.patchPath != null && pathKey(d.patchPath!) == key,
    );
  }

  void activateDocument(int index) {
    if (index < 0 || index >= documents.length) return;
    if (index == activeIndex) return;
    activeIndex = index;
    notifyListeners();
  }

  /// Cycle tabs (Ctrl+Tab / Ctrl+Shift+Tab).
  void cycleDocument(int delta) {
    if (documents.length < 2) return;
    activateDocument((activeIndex + delta) % documents.length);
  }

  /// Close the tab at [index]. Closing the last tab leaves no
  /// tab, as in Java.
  void closeDocument(int index) {
    if (index < 0 || index >= documents.length) return;
    documents.removeAt(index);
    if (documents.isEmpty) {
      activeIndex = 0;
    } else if (activeIndex >= documents.length) {
      activeIndex = documents.length - 1;
    } else if (index < activeIndex) {
      activeIndex--;
    }
    notifyListeners();
  }

  /// Close the tab with [id], if still open. Identity-based, so
  /// index shifts from earlier closes/prompts cannot close the
  /// wrong tab (bug audit H4/H6).
  void closeDocumentById(int id) {
    final index = documents.indexWhere((d) => d.id == id);
    if (index >= 0) closeDocument(index);
  }

  /// Move the tab with [movedId] to the position of the tab with
  /// [targetId] (tab-bar drag reorder). The previously active
  /// document stays active: reordering must not switch documents
  /// underneath a live inline edit (bug audit H3).
  void reorderDocument(int movedId, int targetId) {
    if (movedId == targetId) return;
    final from = documents.indexWhere((d) => d.id == movedId);
    final to = documents.indexWhere((d) => d.id == targetId);
    if (from < 0 || to < 0) return;
    final activeId = documents.isEmpty ? null : active.id;
    final moved = documents.removeAt(from);
    documents.insert(to, moved);
    if (activeId != null) {
      activeIndex = documents.indexWhere((d) => d.id == activeId);
    }
    notifyListeners();
  }

  static String _normalizePath(String path) {
    var normalized = path.replaceAll('\\', '/');
    while (normalized.length > 1 && normalized.endsWith('/')) {
      normalized = normalized.substring(0, normalized.length - 1);
    }
    return normalized;
  }

  /// Open documents whose file is [path] itself or inside the
  /// directory [path] (UDO directory delete/rename, H6).
  List<PatchDocument> documentsAtOrUnder(String path) {
    return documents.where((d) {
      final docPath = d.patchPath;
      return docPath != null && isPathInside(docPath, path);
    }).toList();
  }

  /// Repoint open documents at/under [oldPath] to [newPath]
  /// (directory rename). When [oldBase]/[newBase] are given, an
  /// inner file named `<oldBase>.aud`/`.arh` (renamed with its
  /// UDO directory) is repointed to the new base name too.
  void repointDocumentsUnder(
    String oldPath,
    String newPath, {
    String? oldBase,
    String? newBase,
  }) {
    final base = _normalizePath(oldPath);
    var changed = false;
    for (final doc in documentsAtOrUnder(oldPath)) {
      final normalized = _normalizePath(doc.patchPath!);
      var suffix = normalized.substring(base.length);
      if (oldBase != null && newBase != null) {
        for (final ext in ['aud', 'arh']) {
          if (suffix == '/$oldBase.$ext') suffix = '/$newBase.$ext';
        }
      }
      doc.patchPath = '${_normalizePath(newPath)}$suffix';
      changed = true;
    }
    if (changed) notifyListeners();
  }

  /// New untitled patch in a new tab. Always creates a tab, even
  /// when the active tab is a pristine untitled patch (Java
  /// TabbedCodeEditorPane).
  void newPatch() {
    final doc = PatchDocument();
    doc.savedSnapshot = doc.program.toJsonString();
    documents.add(doc);
    activeIndex = documents.length - 1;
    notifyListeners();
  }

  /// Discard all tabs, leaving no tab (Java closeAllPanes).
  void resetDocuments() {
    documents.clear();
    activeIndex = 0;
    notifyListeners();
  }

  /// Mark a patch document saved to [path]. [snapshot] must be
  /// the program JSON captured before the write and [document]
  /// the tab written from, so edits made while the write was in
  /// flight (or after switching tabs) stay dirty (H7).
  ///
  /// Another tab holding the same path would now duplicate this
  /// one: a clean duplicate is closed, but a dirty one is never
  /// discarded silently here (H4) -- the caller must prompt and
  /// close it explicitly first; if it is still open it is kept
  /// and a warning is logged.
  void markSaved(String path, {String? snapshot, PatchDocument? document}) {
    final doc = document ?? active;
    final other = documents.indexWhere(
      (d) =>
          d.patchPath != null &&
          pathKey(d.patchPath!) == pathKey(path) &&
          !identical(d, doc),
    );
    if (other >= 0) {
      if (documents[other].dirty) {
        log(
          'warning: another tab with unsaved changes is still open '
          'for $path; it was not closed',
        );
      } else {
        final activeId = documents.isEmpty ? null : active.id;
        documents.removeAt(other);
        if (activeId != null) {
          final index = documents.indexWhere((d) => d.id == activeId);
          // When the removed duplicate was itself the active tab
          // (saving another tab over its path), it is gone: fall
          // back to the saved document instead of leaving
          // activeIndex pointing past the end of the list, which
          // made every `active` access throw a RangeError.
          activeIndex = index >= 0
              ? index
              : documents.indexWhere((d) => identical(d, doc));
          if (activeIndex < 0) activeIndex = 0;
        }
      }
    }
    doc.patchPath = path;
    doc.displayName = null;
    doc.readOnly = false;
    doc.savedSnapshot = snapshot ?? doc.program.toJsonString();
    doc.diskContentHash = _hashFileIfPresent(path);
    doc.externalChanged = false;
    _updateDirtyFor(doc);
    notifyListeners();
  }

  void setProject(ArProject? newProject, List<String> patches) {
    project = newProject;
    projectPatches = patches;
    notifyListeners();
  }

  // ---------------------------------------------------------------
  // Selection

  void clearSelection({bool notify = true}) {
    selectedInstances.clear();
    selectedComments.clear();
    selectedImages.clear();
    selectedButtons.clear();
    selectedConnection = null;
    if (notify) notifyListeners();
  }

  void selectInstance(String name, {bool additive = false}) {
    if (active.isText) return;
    if (!additive) clearSelection(notify: false);
    selectedInstances.add(name);
    notifyListeners();
  }

  void toggleInstance(String name) {
    if (active.isText) return;
    if (!selectedInstances.remove(name)) selectedInstances.add(name);
    notifyListeners();
  }

  void selectComment(int index, {bool additive = false}) {
    if (active.isText) return;
    if (!additive) clearSelection(notify: false);
    selectedComments.add(index);
    notifyListeners();
  }

  void toggleComment(int index) {
    if (active.isText) return;
    if (!selectedComments.remove(index)) selectedComments.add(index);
    notifyListeners();
  }

  void selectImage(int index, {bool additive = false}) {
    if (active.isText) return;
    if (!additive) clearSelection(notify: false);
    selectedImages.add(index);
    notifyListeners();
  }

  void toggleImage(int index) {
    if (active.isText) return;
    if (!selectedImages.remove(index)) selectedImages.add(index);
    notifyListeners();
  }

  void selectButton(int index, {bool additive = false}) {
    if (active.isText) return;
    if (!additive) clearSelection(notify: false);
    selectedButtons.add(index);
    notifyListeners();
  }

  void toggleButton(int index) {
    if (active.isText) return;
    if (!selectedButtons.remove(index)) selectedButtons.add(index);
    notifyListeners();
  }

  void selectConnection(int? index) {
    if (active.isText) return;
    clearSelection(notify: false);
    selectedConnection = index;
    notifyListeners();
  }

  void selectAll() {
    if (active.isText) return;
    selectedInstances
      ..clear()
      ..addAll(program.instances.map((i) => i.instanceName));
    selectedComments
      ..clear()
      ..addAll(List<int>.generate(program.comments.length, (i) => i));
    selectedImages
      ..clear()
      ..addAll(List<int>.generate(program.images.length, (i) => i));
    selectedButtons
      ..clear()
      ..addAll(List<int>.generate(program.buttons.length, (i) => i));
    selectedConnection = null;
    notifyListeners();
  }

  // ---------------------------------------------------------------
  // Editing operations

  /// Add an object box from its text (Put > Object Box).
  ArInstance addObject(String boxText, Offset at) {
    // Text tab: return the would-be box unadded (H9).
    final instance = instanceFromBoxText(
      boxText,
      db,
      x: at.dx.round(),
      y: at.dy.round(),
    );
    instance.instanceName = generateInstanceName(
      program,
      instance.className.isEmpty ? 'invalid_object' : instance.className,
    );
    // Stored width follows the measured box width, as Java's
    // draw-time updateDrawParameters + setWidth does, so the
    // saved w matches what either editor renders. Height stays
    // the stored 16. Loaded boxes are not touched (no churn on
    // open/save); only creation/edit syncs w.
    instance.w = PatchGeometry.boxSize(instance).width.round();
    mutate(() => program.instances.add(instance));
    selectInstance(instance.instanceName);
    return instance;
  }

  ArComment addComment(String text, Offset at) {
    final comment = ArComment(
      x: at.dx.round(),
      y: at.dy.round(),
      comment: text,
    );
    if (active.isText) return comment;
    mutate(() => program.comments.add(comment));
    selectComment(program.comments.length - 1);
    return comment;
  }

  /// Place an imported image. [at] is the top-left corner in
  /// patch coordinates, or the centre when [center] is true
  /// (menu insert places at the canvas centre; the canvas
  /// context menu places at the click). [width]/[height] are
  /// the display size in patch units. Identical embedded
  /// content already in the patch is reused, not duplicated
  /// (see [ArProgram.addImageData]). Undoable; the new image
  /// becomes the selection.
  ArPatchImage addImage({
    required ArImageData data,
    required Offset at,
    required int width,
    required int height,
    bool center = false,
  }) {
    final image = ArPatchImage(
      id: program.generateImageId(),
      x: (center ? at.dx - width / 2 : at.dx).round(),
      y: (center ? at.dy - height / 2 : at.dy).round(),
      w: width,
      h: height,
    );
    if (active.isText) return image;
    mutate(() {
      image.data = program.addImageData(data);
      program.images.add(image);
    });
    selectImage(program.images.length - 1);
    return image;
  }

  /// Place a button annotation embedding [data] (an image or
  /// PDF document). [at] is the top-left corner in patch
  /// coordinates, or the centre when [center] is true (menu
  /// insert places at the canvas centre; the canvas context
  /// menu places at the click). Default size 200x28.
  /// Identical embedded content already in the patch is
  /// reused, not duplicated (see
  /// [ArProgram.addAttachmentData]). Undoable; the new button
  /// becomes the selection.
  ArPatchButton addButton({
    required ArAttachmentData data,
    required String kind,
    required String label,
    required String fileName,
    required Offset at,
    bool center = false,
  }) {
    final button = ArPatchButton(
      id: program.generateButtonId(),
      x: (center ? at.dx - 100 : at.dx).round(),
      y: (center ? at.dy - 14 : at.dy).round(),
      w: 200,
      h: 28,
      label: label,
      kind: kind,
      fileName: fileName,
    );
    if (active.isText) return button;
    mutate(() {
      button.data = program.addAttachmentData(data);
      program.buttons.add(button);
    });
    selectButton(program.buttons.length - 1);
    return button;
  }

  /// Apply a layer-order operation (Bring to Front / Send to
  /// Back / Bring Forward / Send Backward) to the current
  /// selection -- any mix of object boxes, comments, images,
  /// buttons and a selected wire. Undoable; a no-op (already
  /// at the
  /// front/back) adds no undo entry. Selection is kept.
  void applyZOrderToSelection(ZOrderAction action) {
    if (active.isText || !hasSelection) return;
    final refs = <ArLayerRef>[
      for (var i = 0; i < program.instances.length; i++)
        if (selectedInstances.contains(program.instances[i].instanceName))
          (kind: ArLayerKind.instance, index: i),
      for (final index in selectedComments)
        (kind: ArLayerKind.comment, index: index),
      for (final index in selectedImages)
        (kind: ArLayerKind.image, index: index),
      for (final index in selectedButtons)
        (kind: ArLayerKind.button, index: index),
      if (selectedConnection != null)
        (kind: ArLayerKind.connection, index: selectedConnection!),
    ];
    mutate(() => program.applyZOrder(refs, action));
  }

  // ---------------------------------------------------------------
  // Layers tab: the current patch's elements front-to-back,
  // selection shared with the canvas, drag-and-drop reorder.

  /// Every drawable element of the active patch, frontmost
  /// first (the Layers tab's top-to-bottom order): effective z
  /// descending, with the kind/index tie-breaks of
  /// [ArProgram.layerOrder]. Empty on a text tab / with no tab
  /// open, where there is no patch to list.
  List<ArLayerItem> get layerItemsFrontToBack {
    if (documents.isEmpty || active.isText) return const <ArLayerItem>[];
    return program.layerOrder().reversed.toList();
  }

  /// Whether [ref] is in the canvas selection. Object boxes
  /// are selected by instance name, so two boxes sharing a
  /// name (only possible in a hand-edited file) both report
  /// selected, exactly as on the canvas.
  bool isLayerSelected(ArLayerRef ref) {
    if (documents.isEmpty || active.isText) return false;
    return switch (ref.kind) {
      ArLayerKind.instance =>
        ref.index >= 0 &&
            ref.index < program.instances.length &&
            selectedInstances.contains(
              program.instances[ref.index].instanceName,
            ),
      ArLayerKind.comment => selectedComments.contains(ref.index),
      ArLayerKind.image => selectedImages.contains(ref.index),
      ArLayerKind.button => selectedButtons.contains(ref.index),
      ArLayerKind.connection => selectedConnection == ref.index,
    };
  }

  /// Select [ref] from the Layers tab, keeping the canvas
  /// selection in sync (both views read the same selection
  /// sets). A plain click replaces the selection, as on the
  /// canvas; with [toggle] (Shift-click) the element is added
  /// to / removed from the selection instead -- for a wire,
  /// toggling sets/clears the single selected connection
  /// without touching the rest, mirroring how a wire selected
  /// on the canvas coexists with Shift-selected boxes.
  /// Out-of-range refs (the patch changed under the list) are
  /// ignored.
  void selectLayer(ArLayerRef ref, {bool toggle = false}) {
    if (documents.isEmpty || active.isText) return;
    switch (ref.kind) {
      case ArLayerKind.instance:
        if (ref.index < 0 || ref.index >= program.instances.length) return;
        final name = program.instances[ref.index].instanceName;
        if (toggle) {
          toggleInstance(name);
        } else {
          selectInstance(name);
        }
      case ArLayerKind.comment:
        if (ref.index < 0 || ref.index >= program.comments.length) return;
        if (toggle) {
          toggleComment(ref.index);
        } else {
          selectComment(ref.index);
        }
      case ArLayerKind.image:
        if (ref.index < 0 || ref.index >= program.images.length) return;
        if (toggle) {
          toggleImage(ref.index);
        } else {
          selectImage(ref.index);
        }
      case ArLayerKind.button:
        if (ref.index < 0 || ref.index >= program.buttons.length) return;
        if (toggle) {
          toggleButton(ref.index);
        } else {
          selectButton(ref.index);
        }
      case ArLayerKind.connection:
        if (ref.index < 0 || ref.index >= program.connections.length) return;
        if (toggle) {
          selectedConnection = selectedConnection == ref.index
              ? null
              : ref.index;
          notifyListeners();
        } else {
          selectConnection(ref.index);
        }
    }
  }

  /// One-line readable label for a Layers row: the object box
  /// text, the image id, the comment text, a button's
  /// `Button: <label>`, or a wire's
  /// `src[outlet] -> dest[inlet]`. Whitespace runs (including
  /// newlines in comments) collapse to single spaces; empty
  /// text falls back to a placeholder naming the kind, so a
  /// row is never blank.
  String layerLabel(ArLayerItem item) {
    String oneLine(String text) => text.replaceAll(RegExp(r'\s+'), ' ').trim();
    return switch (item.kind) {
      ArLayerKind.instance => () {
        final instance = item.instance;
        final text = oneLine(instance?.boxText ?? '');
        if (text.isNotEmpty) return text;
        final name = oneLine(instance?.instanceName ?? '');
        return name.isEmpty ? '(empty object)' : name;
      }(),
      ArLayerKind.image => () {
        final id = oneLine(item.image?.id ?? '');
        return id.isEmpty ? '(unnamed image)' : id;
      }(),
      ArLayerKind.comment => () {
        final text = oneLine(item.comment?.comment ?? '');
        return text.isEmpty ? '(empty comment)' : text;
      }(),
      ArLayerKind.button => () {
        final label = oneLine(item.button?.label ?? '');
        return label.isEmpty ? 'Button: (unnamed)' : 'Button: $label';
      }(),
      ArLayerKind.connection => () {
        final conn = item.connection;
        if (conn == null) return '(wire)';
        final src = conn.src.isEmpty ? '?' : conn.src;
        final dest = conn.dest.isEmpty ? '?' : conn.dest;
        return '$src[${conn.outletNo}] -> $dest[${conn.inletNo}]';
      }(),
    };
  }

  /// Apply a Layers-tab drag-and-drop reorder: [frontToBack]
  /// is the new top-to-bottom order of every element.
  /// Undoable and dirty-tracking through [mutate]; the z
  /// values are normalized (see [ArProgram.reorderLayers]).
  /// Dropping back in place, or a stale list that no longer
  /// names every element, changes nothing and adds no undo
  /// entry. The selection is kept (element indices do not
  /// move). Returns true when the order changed.
  bool reorderLayers(List<ArLayerRef> frontToBack) {
    if (documents.isEmpty || active.isText) return false;
    var changed = false;
    mutate(() => changed = program.reorderLayers(frontToBack));
    return changed;
  }

  /// Re-parse an edited box text, keeping name and position. Drops
  /// connections whose port no longer exists.
  void editInstanceText(String instanceName, String newText) {
    if (active.isText) return;
    final old = program.instanceByName(instanceName);
    if (old == null) return;
    final parsed = instanceFromBoxText(newText, db, x: old.x, y: old.y);
    // Same stored-width sync as addObject.
    parsed.w = PatchGeometry.boxSize(parsed).width.round();
    mutate(() {
      old
        ..className = parsed.className
        ..w = parsed.w
        ..h = parsed.h
        ..numOfInlets = parsed.numOfInlets
        ..numOfOutlets = parsed.numOfOutlets
        ..args = parsed.args
        ..valid = parsed.valid
        ..boxText = parsed.boxText;
      program.connections.removeWhere(
        (c) =>
            (c.src == instanceName && c.outletNo >= old.numOfOutlets) ||
            (c.dest == instanceName && c.inletNo >= old.numOfInlets),
      );
    });
  }

  void editComment(
    int index, {
    required String text,
    required String fontName,
    required double fontSize,
    required int r,
    required int g,
    required int b,
  }) {
    if (active.isText) return;
    if (index < 0 || index >= program.comments.length) return;
    mutate(() {
      final c = program.comments[index];
      c.comment = text;
      c.fontName = fontName;
      c.fontSize = fontSize;
      c.r = r;
      c.g = g;
      c.b = b;
    });
  }

  /// Move all selected boxes/comments by [delta] (patch units).
  /// Caller begins a transaction at drag start.
  void moveSelectedBy(Offset delta) {
    if (active.isText) return;
    if (delta == Offset.zero) return;
    for (final i in program.instances) {
      if (selectedInstances.contains(i.instanceName)) {
        i.x += delta.dx.round();
        i.y += delta.dy.round();
      }
    }
    for (final index in selectedComments) {
      if (index >= 0 && index < program.comments.length) {
        program.comments[index].x += delta.dx.round();
        program.comments[index].y += delta.dy.round();
      }
    }
    for (final index in selectedImages) {
      if (index >= 0 && index < program.images.length) {
        program.images[index].x += delta.dx.round();
        program.images[index].y += delta.dy.round();
      }
    }
    for (final index in selectedButtons) {
      if (index >= 0 && index < program.buttons.length) {
        program.buttons[index].x += delta.dx.round();
        program.buttons[index].y += delta.dy.round();
      }
    }
    touch();
  }

  /// Add a cord. Rejects (returns false, no mutation, no undo
  /// entry): a text tab, a missing source/destination, a
  /// negative or out-of-range outlet/inlet port, an exact
  /// duplicate cord (same source outlet to same destination
  /// inlet -- double-firing protection; a self-cord is allowed
  /// by design, the framework caps call depth), a cord that would take
  /// the patch past [maxConnections] total connections, and a
  /// cord that would take the source object past
  /// [maxOutgoingCordsPerObject] outgoing cords. Every rejection
  /// logs its specific reason to the console in the Java wording
  /// (VisualProgramEditManager.finishConnecting), since the
  /// canvas caller ignores the return value.
  bool addConnection(String src, int outletNo, String dest, int inletNo) {
    if (active.isText) return false;
    final srcInstance = program.instanceByName(src);
    final destInstance = program.instanceByName(dest);
    if (srcInstance == null || destInstance == null) return false;
    // Port numbers are 0-7 in the framework (Java MAX_PORT_NO).
    if (outletNo < 0 ||
        outletNo >= srcInstance.numOfOutlets ||
        outletNo > 7 ||
        inletNo < 0 ||
        inletNo >= destInstance.numOfInlets ||
        inletNo > 7) {
      log(
        'Connection out of range: outlet $outletNo -> inlet $inletNo. '
        'The cord was not added.',
      );
      return false;
    }
    if (program.connections.length >= maxConnections) {
      log(
        'Too many connections: the framework supports at most '
        '$maxConnections connections. The cord was not added.',
      );
      return false;
    }
    final duplicate = program.connections.any(
      (c) =>
          c.src == src &&
          c.outletNo == outletNo &&
          c.dest == dest &&
          c.inletNo == inletNo,
    );
    if (duplicate) {
      log(
        'Duplicate connection: the same cord already exists. '
        'The cord was not added.',
      );
      return false;
    }
    final outgoing = program.connections.where((c) => c.src == src).length;
    if (outgoing >= maxOutgoingCordsPerObject) {
      log(
        'Too many connections from one object: the framework supports '
        'at most $maxOutgoingCordsPerObject outgoing cords per object. '
        'The cord was not added.',
      );
      return false;
    }
    mutate(
      () => program.connections.add(ArConnection(src, outletNo, dest, inletNo)),
    );
    return true;
  }

  void deleteSelected() {
    if (active.isText) return;
    if (!hasSelection) return;
    mutate(() {
      if (selectedConnection != null &&
          selectedConnection! >= 0 &&
          selectedConnection! < program.connections.length) {
        program.connections.removeAt(selectedConnection!);
      }
      if (selectedInstances.isNotEmpty) {
        program.instances.removeWhere(
          (i) => selectedInstances.contains(i.instanceName),
        );
        program.connections.removeWhere(
          (c) =>
              selectedInstances.contains(c.src) ||
              selectedInstances.contains(c.dest),
        );
      }
      if (selectedComments.isNotEmpty) {
        final keep = <ArComment>[];
        for (var i = 0; i < program.comments.length; i++) {
          if (!selectedComments.contains(i)) keep.add(program.comments[i]);
        }
        program.comments = keep;
      }
      if (selectedImages.isNotEmpty) {
        final keep = <ArPatchImage>[];
        for (var i = 0; i < program.images.length; i++) {
          if (!selectedImages.contains(i)) keep.add(program.images[i]);
        }
        program.images = keep;
        // Embedded entries left unreferenced are pruned on
        // save (ArProgram.toJson); they stay in memory so
        // undo/redo and re-paste keep working.
      }
      if (selectedButtons.isNotEmpty) {
        final keep = <ArPatchButton>[];
        for (var i = 0; i < program.buttons.length; i++) {
          if (!selectedButtons.contains(i)) keep.add(program.buttons[i]);
        }
        program.buttons = keep;
        // Unreferenced attachmentData pruned on save, as above.
      }
    });
    clearSelection();
  }

  // ---------------------------------------------------------------
  // Bent wires (bend points + jump symbol). Display-only; all
  // undoable through mutate / the drag transaction, and the
  // JSON undo snapshot / clipboard copy carries points+jump.

  ArConnection? _connectionAtIndex(int index) =>
      (index >= 0 && index < program.connections.length)
      ? program.connections[index]
      : null;

  /// Route a cord orthogonally: vertical out of the outlet to
  /// the mid height, horizontal, vertical into the inlet (two
  /// bend points; none when the ports already share an x).
  /// Replaces any existing bend points.
  void makeConnectionOrthogonal(int index) {
    if (active.isText) return;
    final conn = _connectionAtIndex(index);
    if (conn == null) return;
    final src = program.instanceByName(conn.src);
    final dest = program.instanceByName(conn.dest);
    if (src == null || dest == null) return;
    final points = orthogonalWirePoints(
      PatchGeometry.toWirePoint(PatchGeometry.outletCenter(src, conn.outletNo)),
      PatchGeometry.toWirePoint(PatchGeometry.inletCenter(dest, conn.inletNo)),
    );
    mutate(() => conn.points = points);
  }

  /// Back to a straight cord (clear the bend points; the jump
  /// symbol setting is kept).
  void straightenConnection(int index) {
    if (active.isText) return;
    final conn = _connectionAtIndex(index);
    if (conn == null || conn.points.isEmpty) return;
    mutate(() => conn.points = <ArWirePoint>[]);
  }

  /// Add a bend point at [at] (patch coordinates), projected
  /// onto the nearest segment of the cord so the wire does not
  /// jump. Returns the new point's index, or null.
  int? addBendPoint(int index, Offset at) {
    if (active.isText) return null;
    final conn = _connectionAtIndex(index);
    if (conn == null) return null;
    final src = program.instanceByName(conn.src);
    final dest = program.instanceByName(conn.dest);
    if (src == null || dest == null) return null;
    final hit = PatchGeometry.projectionOnPolyline(
      at,
      PatchGeometry.wirePoints(conn, src, dest),
    );
    if (hit == null) return null;
    mutate(
      () =>
          conn.points.insert(hit.segment, PatchGeometry.toWirePoint(hit.point)),
    );
    return hit.segment;
  }

  void deleteBendPoint(int index, int pointIndex) {
    if (active.isText) return;
    final conn = _connectionAtIndex(index);
    if (conn == null || pointIndex < 0 || pointIndex >= conn.points.length) {
      return;
    }
    mutate(() => conn.points.removeAt(pointIndex));
  }

  /// Toggle the jump symbol (hop over crossed cords) on a cord.
  void toggleConnectionJump(int index) {
    if (active.isText) return;
    final conn = _connectionAtIndex(index);
    if (conn == null) return;
    mutate(() => conn.jump = !conn.jump);
  }

  // ---------------------------------------------------------------
  // Clipboard

  static ArInstance _copyInstance(ArInstance i) =>
      ArInstance.fromJson(i.toJson());
  static ArComment _copyComment(ArComment c) => ArComment.fromJson(c.toJson());
  static ArConnection _copyConnection(ArConnection c) =>
      ArConnection.fromJson(c.toJson());
  static ArPatchImage _copyImage(ArPatchImage image) =>
      ArPatchImage.fromJson(image.toJson());
  static ArImageData _copyImageData(ArImageData data) =>
      ArImageData.fromJson(data.toJson());
  static ArPatchButton _copyButton(ArPatchButton button) =>
      ArPatchButton.fromJson(button.toJson());
  static ArAttachmentData _copyAttachmentData(ArAttachmentData data) =>
      ArAttachmentData.fromJson(data.toJson());

  /// Copy the selected boxes/comments/images/buttons (with
  /// their embedded data). A connection-only (or empty)
  /// selection copies nothing and leaves the previous
  /// clipboard untouched (M8). Returns true when copied.
  bool copySelected() {
    if (active.isText) return false;
    if (selectedInstances.isEmpty &&
        selectedComments.isEmpty &&
        selectedImages.isEmpty &&
        selectedButtons.isEmpty) {
      return false;
    }
    _sequentialPasteCount = 1;
    _clipboardSourceDocumentId = active.id;
    _clipInstances = program.instances
        .where((i) => selectedInstances.contains(i.instanceName))
        .map(_copyInstance)
        .toList();
    _clipComments = <ArComment>[
      for (final index in selectedComments)
        if (index >= 0 && index < program.comments.length)
          _copyComment(program.comments[index]),
    ];
    _clipConnections = program.connections
        .where(
          (c) =>
              selectedInstances.contains(c.src) &&
              selectedInstances.contains(c.dest),
        )
        .map(_copyConnection)
        .toList();
    _clipImages = <ArPatchImage>[
      for (final index in selectedImages)
        if (index >= 0 && index < program.images.length)
          _copyImage(program.images[index]),
    ];
    _clipImageData = <String, ArImageData>{
      for (final image in _clipImages)
        if (program.imageData[image.data] != null)
          image.data: _copyImageData(program.imageData[image.data]!),
    };
    _clipButtons = <ArPatchButton>[
      for (final index in selectedButtons)
        if (index >= 0 && index < program.buttons.length)
          _copyButton(program.buttons[index]),
    ];
    _clipAttachmentData = <String, ArAttachmentData>{
      for (final button in _clipButtons)
        if (program.attachmentData[button.data] != null)
          button.data: _copyAttachmentData(
            program.attachmentData[button.data]!,
          ),
    };
    notifyListeners();
    return true;
  }

  /// Duplicate the selection in place, offset by (12, 8) like
  /// a first paste, without disturbing the clipboard. A
  /// connection-only selection cannot duplicate (the copy
  /// would be a duplicate cord). Returns true when duplicated.
  bool duplicateSelected() {
    if (active.isText) return false;
    if (selectedInstances.isEmpty &&
        selectedComments.isEmpty &&
        selectedImages.isEmpty &&
        selectedButtons.isEmpty) {
      return false;
    }
    final savedInstances = _clipInstances;
    final savedComments = _clipComments;
    final savedConnections = _clipConnections;
    final savedImages = _clipImages;
    final savedImageData = _clipImageData;
    final savedButtons = _clipButtons;
    final savedAttachmentData = _clipAttachmentData;
    final savedCount = _sequentialPasteCount;
    final savedSource = _clipboardSourceDocumentId;
    try {
      if (!copySelected()) return false;
      paste();
      return true;
    } finally {
      _clipInstances = savedInstances;
      _clipComments = savedComments;
      _clipConnections = savedConnections;
      _clipImages = savedImages;
      _clipImageData = savedImageData;
      _clipButtons = savedButtons;
      _clipAttachmentData = savedAttachmentData;
      _sequentialPasteCount = savedCount;
      _clipboardSourceDocumentId = savedSource;
      notifyListeners();
    }
  }

  void cutSelected() {
    if (active.isText) return;
    // Connection-only cut deletes the cord but keeps the
    // clipboard (copySelected no-ops then, M8).
    copySelected();
    deleteSelected();
  }

  /// Paste with the Java sequential copy offset: (12, 8) times the
  /// sequential-paste count, which copy sets to 1, each paste
  /// increments, and the first paste into a different editor
  /// resets to 0 (see [_sequentialPasteCount]). Pasted boxes get
  /// fresh instance names and internal connections are remapped.
  /// When [at] is given (context-menu paste), the pasted group is
  /// placed so its top-left corner lands at [at] (patch coords);
  /// the count/source update still applies.
  void paste({Offset? at}) {
    if (active.isText) return;
    if (!hasClipboard) return;
    // The connection caps [addConnection] enforces apply to
    // paste too: pasting a large group into a patch used to
    // sail past 1024 total / 63-per-object cords and produce a
    // patch the generator then rejects, with no hint at paste
    // time. Pasted boxes are new instances, so the per-object
    // count is the clipboard's own outgoing count per source.
    if (program.connections.length + _clipConnections.length > maxConnections) {
      log(
        'paste not done: it would take the patch to '
        '${program.connections.length + _clipConnections.length} '
        'connections (limit $maxConnections)',
      );
      return;
    }
    final cordsPerSource = <String, int>{};
    for (final c in _clipConnections) {
      final count = (cordsPerSource[c.src] ?? 0) + 1;
      if (count > maxOutgoingCordsPerObject) {
        log(
          'paste not done: a pasted object would have more than '
          '$maxOutgoingCordsPerObject outgoing cords '
          '(limit $maxOutgoingCordsPerObject per object)',
        );
        return;
      }
      cordsPerSource[c.src] = count;
    }
    if (_clipboardSourceDocumentId != active.id) {
      _sequentialPasteCount = 0;
      _clipboardSourceDocumentId = active.id;
    }
    var dx = 12.0 * _sequentialPasteCount;
    var dy = 8.0 * _sequentialPasteCount;
    _sequentialPasteCount++;
    if (at != null) {
      double? minX;
      double? minY;
      for (final i in _clipInstances) {
        minX = minX == null || i.x < minX ? i.x.toDouble() : minX;
        minY = minY == null || i.y < minY ? i.y.toDouble() : minY;
      }
      for (final cm in _clipComments) {
        minX = minX == null || cm.x < minX ? cm.x.toDouble() : minX;
        minY = minY == null || cm.y < minY ? cm.y.toDouble() : minY;
      }
      for (final image in _clipImages) {
        minX = minX == null || image.x < minX ? image.x.toDouble() : minX;
        minY = minY == null || image.y < minY ? image.y.toDouble() : minY;
      }
      for (final button in _clipButtons) {
        minX = minX == null || button.x < minX ? button.x.toDouble() : minX;
        minY = minY == null || button.y < minY ? button.y.toDouble() : minY;
      }
      if (minX != null && minY != null) {
        dx = at.dx - minX;
        dy = at.dy - minY;
      }
    }
    final nameMap = <String, String>{};
    final newInstances = <ArInstance>[];
    // Names must be generated against program + already-pasted boxes.
    final scratch = ArProgram(instances: <ArInstance>[...program.instances]);
    for (final clip in _clipInstances) {
      final copy = _copyInstance(clip);
      copy.x += dx.round();
      copy.y += dy.round();
      final base = copy.className.isEmpty ? 'invalid_object' : copy.className;
      copy.instanceName = generateInstanceName(scratch, base);
      scratch.instances.add(copy);
      nameMap[clip.instanceName] = copy.instanceName;
      newInstances.add(copy);
    }
    final newComments = _clipComments.map((c) {
      final copy = _copyComment(c);
      copy.x += dx.round();
      copy.y += dy.round();
      return copy;
    }).toList();
    final newConnections = _clipConnections
        .where((c) => nameMap.containsKey(c.src) && nameMap.containsKey(c.dest))
        .map(
          (c) => ArConnection(
            nameMap[c.src]!,
            c.outletNo,
            nameMap[c.dest]!,
            c.inletNo,
            // Bend points move with the pasted group (same
            // rounded offset the boxes get); jump is kept.
            points: [
              for (final p in c.points)
                ArWirePoint(p.x + dx.round(), p.y + dy.round()),
            ],
            jump: c.jump,
            z: c.z,
          ),
        )
        .toList();

    // Pasted images get fresh placement ids; their embedded
    // data is re-keyed into this program inside the mutation,
    // reusing an identical entry already here (dedupe) instead
    // of storing a second copy.
    final newImages = <ArPatchImage>[];
    final imageScratch = ArProgram(images: <ArPatchImage>[...program.images]);
    for (final clip in _clipImages) {
      final copy = _copyImage(clip);
      copy.x += dx.round();
      copy.y += dy.round();
      copy.id = imageScratch.generateImageId();
      imageScratch.images.add(copy);
      newImages.add(copy);
    }

    // Pasted buttons likewise: fresh ids, embedded documents
    // re-keyed with de-duplication.
    final newButtons = <ArPatchButton>[];
    final buttonScratch = ArProgram(
      buttons: <ArPatchButton>[...program.buttons],
    );
    for (final clip in _clipButtons) {
      final copy = _copyButton(clip);
      copy.x += dx.round();
      copy.y += dy.round();
      copy.id = buttonScratch.generateButtonId();
      buttonScratch.buttons.add(copy);
      newButtons.add(copy);
    }

    final commentStart = program.comments.length;
    final imageStart = program.images.length;
    final buttonStart = program.buttons.length;
    mutate(() {
      program.instances.addAll(newInstances);
      program.comments.addAll(newComments);
      program.connections.addAll(newConnections);
      for (final image in newImages) {
        final data = _clipImageData[image.data];
        if (data != null) {
          image.data = program.addImageData(_copyImageData(data));
        }
        program.images.add(image);
      }
      for (final button in newButtons) {
        final data = _clipAttachmentData[button.data];
        if (data != null) {
          button.data = program.addAttachmentData(_copyAttachmentData(data));
        }
        program.buttons.add(button);
      }
    });
    clearSelection(notify: false);
    selectedInstances.addAll(newInstances.map((i) => i.instanceName));
    selectedComments.addAll(
      List<int>.generate(newComments.length, (i) => commentStart + i),
    );
    selectedImages.addAll(
      List<int>.generate(newImages.length, (i) => imageStart + i),
    );
    selectedButtons.addAll(
      List<int>.generate(newButtons.length, (i) => buttonStart + i),
    );
    notifyListeners();
  }

  // ---------------------------------------------------------------
  // View

  void setZoom(double value, {Offset? aroundScreenPoint}) {
    if (active.isText) return;
    final clamped = value.clamp(0.05, 20.0);
    if (aroundScreenPoint != null && zoom != 0) {
      // Keep the patch point under the cursor stationary.
      final patchPoint = (aroundScreenPoint - pan) / zoom;
      pan = aroundScreenPoint - patchPoint * clamped;
    }
    zoom = clamped;
    notifyListeners();
  }

  void zoomIn([Offset? center]) =>
      setZoom(zoom * math.sqrt2, aroundScreenPoint: center);
  void zoomOut([Offset? center]) =>
      setZoom(zoom / math.sqrt2, aroundScreenPoint: center);

  /// Keep the view within the program bounds (Java scroll range),
  /// including boxes at negative coordinates (M6: pan used to be
  /// clamped to <= 0, making them unreachable and snapping
  /// zoom-around-cursor pan back to 0).
  void clampPan(Size viewSize) {
    if (!viewSize.width.isFinite ||
        !viewSize.height.isFinite ||
        viewSize.width <= 0 ||
        viewSize.height <= 0 ||
        !zoom.isFinite ||
        zoom <= 0) {
      return;
    }
    var minX = 0.0;
    var minY = 0.0;
    var maxX = 0.0;
    var maxY = 0.0;
    for (final i in program.instances) {
      minX = math.min(minX, i.x.toDouble());
      minY = math.min(minY, i.y.toDouble());
      maxX = math.max(maxX, i.x + i.w.toDouble());
      maxY = math.max(maxY, i.y + i.h.toDouble());
    }
    for (final cm in program.comments) {
      minX = math.min(minX, cm.x.toDouble());
      minY = math.min(minY, cm.y.toDouble());
      maxX = math.max(maxX, cm.x + 200.0);
      maxY = math.max(maxY, cm.y + 60.0);
    }
    for (final image in program.images) {
      minX = math.min(minX, image.x.toDouble());
      minY = math.min(minY, image.y.toDouble());
      maxX = math.max(
        maxX,
        image.x + (image.w > 0 ? image.w.toDouble() : 100.0),
      );
      maxY = math.max(
        maxY,
        image.y + (image.h > 0 ? image.h.toDouble() : 100.0),
      );
    }
    for (final button in program.buttons) {
      minX = math.min(minX, button.x.toDouble());
      minY = math.min(minY, button.y.toDouble());
      maxX = math.max(
        maxX,
        button.x + (button.w > 0 ? button.w.toDouble() : 200.0),
      );
      maxY = math.max(
        maxY,
        button.y + (button.h > 0 ? button.h.toDouble() : 28.0),
      );
    }
    for (final conn in program.connections) {
      for (final point in conn.points) {
        if (!point.x.isFinite || !point.y.isFinite) continue;
        minX = math.min(minX, point.x);
        minY = math.min(minY, point.y);
        maxX = math.max(maxX, point.x);
        maxY = math.max(maxY, point.y);
      }
    }
    // Scroll range: the two edge-aligned pans for the content
    // plus the same 40-unit margin the scroll bars use --
    // left/top margin at the view's left/top edge, and
    // right/bottom margin at the view's right/bottom edge.
    // The range also includes pan 0, the view a patch opens
    // with, so content placed away from the origin (including
    // at negative coordinates, M6) stays reachable by
    // scrolling from there. It must not extend a view-size
    // beyond either edge: that let a patch be scrolled almost
    // entirely off-screen into blank canvas while the scroll
    // bar thumb sat clamped at its end (scroll overflow).
    // When the content fits the view the edge-aligned pans
    // swap order; the hull of the three values is then every
    // pan that keeps the whole patch visible, plus pan 0.
    double clampAxis(double panValue, double view, double min, double max) {
      final startEdgePan = -(min - 40) * zoom;
      final endEdgePan = view - (max + 40) * zoom;
      final low = math.min(0.0, math.min(startEdgePan, endEdgePan));
      final high = math.max(0.0, math.max(startEdgePan, endEdgePan));
      return panValue.clamp(low, high);
    }

    pan = Offset(
      clampAxis(pan.dx, viewSize.width, minX, maxX),
      clampAxis(pan.dy, viewSize.height, minY, maxY),
    );
  }

  void panBy(Offset delta) {
    pan += delta;
    notifyListeners();
  }
}
