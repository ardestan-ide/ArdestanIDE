part of 'main_window.dart';

/// Document tabs and file actions (new / open / save / export /
/// close, unsaved-changes prompts), Put / edit actions, help
/// patches, and the tab header / console widgets.
/// One filename policy for patches (M9), applied at Save As and
/// consistent with open/duplicate/help names: `Metro.ard`,
/// `metro-1.ard`, `arithmetic operators.arh` and Japanese names
/// are all valid; separators, control characters, empty stems
/// and Windows reserved names are not.
bool isValidPatchFilename(String base) {
  final lower = base.toLowerCase();
  if (!lower.endsWith('.ard') && !lower.endsWith('.arh')) return false;
  final stem = base.substring(0, base.length - 4);
  if (stem.trim().isEmpty || stem.startsWith('.')) return false;
  if (base.contains(RegExp(r'[/\\<>:"|?*\x00-\x1f]'))) return false;
  if (base.endsWith(' ') || base.endsWith('.')) return false;
  const reserved = {
    'con',
    'prn',
    'aux',
    'nul',
    'com1',
    'com2',
    'com3',
    'com4',
    'com5',
    'com6',
    'com7',
    'com8',
    'com9',
    'lpt1',
    'lpt2',
    'lpt3',
    'lpt4',
    'lpt5',
    'lpt6',
    'lpt7',
    'lpt8',
    'lpt9',
  };
  return !reserved.contains(stem.toLowerCase());
}

extension _TabManagement on _MainWindowState {
  // ---------------------------------------------------------------
  // Small helpers

  Future<void> _message(String title, String message) async {
    c.log(message);
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  /// Commit any uncommitted inline edit before a document-level
  /// action (save / save-as / export / build / edit-menu / tab
  /// switch / discard prompt), so the action sees the text the
  /// user typed instead of the pre-edit program (H1/H2).
  void _commitInlineEditing() => _canvasKey.currentState?.commitEditing();

  /// Save / Don't Save / Cancel for the given dirty documents
  /// (all open documents when [only] is null). Returns true when
  /// the caller may proceed (saved or discarded), false on Cancel
  /// or when a save did not complete.
  Future<bool> _resolveUnsavedChanges([List<PatchDocument>? only]) async {
    // An uncommitted inline edit is unsaved work: commit first
    // so the dirty check (and any Save) includes it (H2).
    _commitInlineEditing();
    final dirty = (only ?? c.documents).where((d) => d.dirty).toList();
    if (dirty.isEmpty) return true;
    if (!mounted) return false;
    final choice = await showSaveChangesDialog(
      context,
      fileNames: dirty.map((d) => d.patchName).toList(),
    );
    switch (choice) {
      case SaveChangesChoice.cancel:
        return false;
      case SaveChangesChoice.dontSave:
        return true;
      case SaveChangesChoice.save:
        for (final doc in dirty) {
          final index = c.documents.indexOf(doc);
          if (index < 0) continue;
          _activateDocument(index);
          await _savePatch();
          if (doc.dirty) return false;
        }
        return true;
    }
  }

  Future<bool> _confirmDiscardIfDirty() => _resolveUnsavedChanges();

  /// Close [doc] by identity: indices captured before the async
  /// unsaved-changes prompt / Save-As can shift (e.g. Save As
  /// onto another open tab removes it), which used to close the
  /// wrong tab or nothing at all (H4).
  Future<void> _closeDocument(PatchDocument doc) async {
    _commitInlineEditing();
    if (!await _resolveUnsavedChanges([doc])) return;
    final index = c.documents.indexOf(doc);
    if (index < 0) return;
    c.closeDocument(index);
    c.log('patch closed');
  }

  void _activateDocument(int index) {
    _commitInlineEditing();
    c.activateDocument(index);
    // Canvas focus only for patch tabs (L5).
    if (!c.active.isText) _canvasFocus.requestFocus();
  }

  /// External-change guard before overwriting (M20): returns
  /// true when the save may proceed. Reload discards the local
  /// tab content in favour of disk and cancels the save.
  Future<bool> _confirmExternalOverwrite(PatchDocument doc) async {
    c.checkExternalChanges();
    if (!doc.externalChanged || doc.patchPath == null) return true;
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('File changed on disk'),
        content: Text(
          '${doc.patchName} was changed outside Ardestan since '
          'it was opened. Overwrite the external version, or '
          'reload it and discard your local changes?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop('cancel'),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop('reload'),
            child: const Text('Reload'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop('overwrite'),
            child: const Text('Overwrite'),
          ),
        ],
      ),
    );
    if (choice == 'overwrite') return true;
    if (choice == 'reload') {
      try {
        if (doc.isText) {
          final content = await File(doc.patchPath!).readAsString();
          doc.text = content;
          doc.savedText = content;
          doc.dirty = false;
          doc.diskContentHash = EditorController.contentHash(content);
        } else {
          doc.program = await ArProgram.loadFile(doc.patchPath!);
          doc.savedSnapshot = doc.program.toJsonString();
          doc.dirty = false;
          doc.diskContentHash = EditorController.contentHash(
            await File(doc.patchPath!).readAsString(),
          );
        }
        doc.externalChanged = false;
        c.touch(markDirty: false);
        c.log('reloaded ${doc.patchPath}');
      } catch (e) {
        await _message(
          'Reload',
          describeError(e, action: 'Could not reload', path: doc.patchPath),
        );
      }
    }
    return false;
  }

  String get _initialDir => c.project?.dir.path ?? Directory.current.path;

  /// Java Put placement: current mouse position, or (0,0) when the
  /// mouse is outside the canvas.
  Offset get _putPosition =>
      _canvasKey.currentState?.lastMousePatch ?? Offset.zero;

  // ---------------------------------------------------------------
  // File actions

  Future<void> _newPatch() async {
    if (c.project == null) {
      await _message(
        'New Patch',
        'No project is open. Open a project file or create a new '
            'one first.',
      );
      return;
    }
    _commitInlineEditing();
    c.newPatch();
  }

  Future<void> _openPatchPath(String path) async {
    _commitInlineEditing();
    final existing = c.indexOfPath(path);
    if (existing >= 0) {
      _activateDocument(existing);
      return;
    }
    final project = c.project;
    if (project != null &&
        !EditorController.isPathInside(path, project.dir.path) &&
        !path.toLowerCase().endsWith('.arh')) {
      await _message(
        'Open Patch',
        "Can't load the selected file. Please move the file to the "
            'project directory first.',
      );
      return;
    }
    try {
      final program = await ArProgram.loadFile(path);
      c.loadProgram(program, path);
      c.log(
        'opened $path '
        '(${program.instances.length} objects, '
        '${program.connections.length} connections, '
        '${program.comments.length} comments)',
      );
    } catch (e) {
      await _message(
        'Open Patch',
        describeError(e, action: 'Could not open patch', path: path),
      );
    }
  }

  /// Saving onto a path another open tab holds replaces that
  /// tab. If it has unsaved changes, ask first; returns the
  /// other document to close after a successful write, or null
  /// when there is none. [approved] is false when the user
  /// cancels, in which case the save must not happen (H4).
  Future<({bool approved, PatchDocument? replace})> _confirmReplaceOpenTab(
    String path,
    PatchDocument doc,
  ) async {
    PatchDocument? other;
    for (final d in c.documents) {
      if (d.patchPath != null &&
          EditorController.pathKey(d.patchPath!) ==
              EditorController.pathKey(path) &&
          !identical(d, doc)) {
        other = d;
      }
    }
    if (other == null) return (approved: true, replace: null);
    if (!other.dirty) return (approved: true, replace: other);
    final ok = await showConfirmDialog(
      context,
      title: 'Save',
      message:
          'Another tab for "${other.patchName}" has unsaved '
          'changes. Saving here will discard those changes and '
          'close that tab. Continue?',
      confirmLabel: 'Discard and Save',
    );
    return (approved: ok, replace: ok ? other : null);
  }

  Future<void> _savePatch() async {
    if (!c.hasDocuments) return;
    _commitInlineEditing();
    final doc = c.active;
    if (doc.isText) {
      final path = doc.patchPath;
      if (path == null) return;
      if (!await _confirmExternalOverwrite(doc)) return;
      // Capture the exact text written; edits during the write
      // must stay dirty (H7).
      final text = doc.text;
      try {
        // Atomic (temp sibling + rename, as Java's
        // TextProgramEditorPanel.save): a crash mid-write keeps
        // the previous file instead of leaving it truncated.
        await writeFileAtomically(path, text);
        c.markTextSaved(savedText: text, document: doc);
        c.log('saved $path');
      } catch (e) {
        await _message(
          'Save',
          describeError(e, action: 'Could not save file', path: path),
        );
      }
      return;
    }
    final path = doc.patchPath;
    if (path == null) {
      await _savePatchAs();
      return;
    }
    if (!await _confirmExternalOverwrite(doc)) return;
    // Directly saving a help (.arh) file needs the same
    // confirmation Save As has (M9).
    if (path.toLowerCase().endsWith('.arh') && mounted) {
      final ok = await showConfirmDialog(
        context,
        title: 'Save',
        message:
            'This is a help file. Do you really want to '
            'create/overwrite?',
        confirmLabel: 'Save',
      );
      if (!ok) return;
    }
    final replace = await _confirmReplaceOpenTab(path, doc);
    if (!replace.approved) return;
    // Snapshot synchronously with the write call: saveFile
    // encodes the program when invoked, so this snapshot is
    // exactly what reaches disk (H7).
    final snapshot = doc.program.toJsonString();
    try {
      await doc.program.saveFile(path);
      if (replace.replace != null) {
        c.closeDocumentById(replace.replace!.id);
      }
      c.markSaved(path, snapshot: snapshot, document: doc);
      c.log('saved $path');
    } catch (e) {
      // markSaved runs only after a successful write, so a failed
      // save keeps the document dirty (ERROR-HANDLING.md).
      await _message(
        'Save',
        describeError(e, action: 'Could not save patch', path: path),
      );
      return;
    }
    // A refresh failure after a successful save is not a save
    // failure (L3); _refreshProjectPatches logs its own warning.
    await _refreshProjectPatches();
  }

  String _untitledName() {
    final project = c.project;
    if (project == null) return 'untitled.ard';
    for (var n = 0; ; n++) {
      final name = n == 0 ? 'untitled.ard' : 'untitled$n.ard';
      if (!File('${project.dir.path}/$name').existsSync()) return name;
    }
  }

  Future<void> _savePatchAs() async {
    if (!c.hasDocuments) return;
    _commitInlineEditing();
    final doc = c.active;
    if (doc.isText) {
      await _message(
        'Save As',
        'Use the User-defined Object Wizard to rename this file.',
      );
      return;
    }
    final isHelp = doc.displayName != null;
    final path = await showPathDialog(
      context,
      title: 'Save As',
      label: 'Patch file path (.ard / .arh)',
      initial:
          doc.patchPath ??
          '$_initialDir/${isHelp ? doc.patchName.replaceAll(' (help)', '') : _untitledName()}',
      confirmLabel: 'Save',
      kind: PathDialogKind.saveFile,
      extensions: const ['ard', 'arh'],
    );
    if (path == null || path.isEmpty) return;
    final base = path.split(RegExp(r'[/\\]')).last;
    if (!isValidPatchFilename(base)) {
      await _message(
        'Save As',
        'Invalid filename for an Ardestan patch: use a name '
            'ending in .ard or .arh, without path separators or '
            'reserved names.',
      );
      return;
    }
    if (base.endsWith('.arh') && mounted) {
      final ok = await showConfirmDialog(
        context,
        title: 'Save As',
        message:
            'This is a help file. Do you really want to '
            'create/overwrite?',
        confirmLabel: 'Save',
      );
      if (!ok) return;
    }
    if (!mounted) return;
    final replace = await _confirmReplaceOpenTab(path, doc);
    if (!replace.approved) return;
    final snapshot = doc.program.toJsonString();
    try {
      await doc.program.saveFile(path);
      if (replace.replace != null) {
        c.closeDocumentById(replace.replace!.id);
      }
      c.markSaved(path, snapshot: snapshot, document: doc);
      c.log('saved $path');
    } catch (e) {
      await _message(
        'Save As',
        describeError(e, action: 'Could not save patch', path: path),
      );
      return;
    }
    await _refreshProjectPatches();
  }

  Future<void> _exportPdf() async {
    if (!c.hasDocuments) return;
    _commitInlineEditing();
    if (c.active.isText) {
      await _message(
        'Export as PDF',
        'Export as PDF operates on a patch. Switch to a patch '
            'tab first.',
      );
      return;
    }
    final doc = c.active;
    final suggested = doc.patchPath != null
        ? doc.patchPath!.replaceAll(RegExp(r'\.(ard|arh)$'), '.pdf')
        : '$_initialDir/untitled.pdf';
    final path = await showPathDialog(
      context,
      title: 'Export as PDF...',
      label: 'PDF file path',
      initial: suggested,
      confirmLabel: 'Export',
      kind: PathDialogKind.saveFile,
      extensions: const ['pdf'],
    );
    if (path == null || path.isEmpty) return;
    try {
      await PatchPdfGenerator.writePdf(doc.program, path, title: doc.patchName);
      c.log('exported PDF: $path');
    } catch (e) {
      await _message(
        'Export as PDF',
        describeError(e, action: 'Could not export PDF', path: path),
      );
    }
  }

  Future<void> _closePatch() async {
    if (!c.hasDocuments) return;
    await _closeDocument(c.active);
  }

  Future<void> _closeAll() async {
    _commitInlineEditing();
    if (!await _confirmDiscardIfDirty()) return;
    c.resetDocuments();
  }

  // ---------------------------------------------------------------
  // Put / edit actions

  Future<void> _putObjectBox([String initial = '', Offset? at]) async {
    if (!c.hasDocuments || c.active.isText) return;
    _canvasKey.currentState?.startNewObject(at ?? _putPosition, initial);
  }

  Future<void> _putCommentBox([Offset? at]) async {
    if (!c.hasDocuments || c.active.isText) return;
    _commitInlineEditing();
    c.addComment('Enter your text here.', at ?? _putPosition);
  }

  Future<void> _editCommentDialog(int index, ArComment comment) async {
    final result = await showCommentBoxDialog(context, initial: comment);
    if (result == null) return;
    // Resolve by identity after the modal (S4).
    final resolved = c.program.comments.indexWhere(
      (cm) => identical(cm, comment),
    );
    if (resolved < 0) {
      c.log('warning: comment edit discarded: the comment no longer exists');
      return;
    }
    c.editComment(
      resolved,
      text: result.comment,
      fontName: result.fontName,
      fontSize: result.fontSize,
      r: result.r,
      g: result.g,
      b: result.b,
    );
  }

  // ---------------------------------------------------------------
  // Help

  static const _operatorHelp = <String, String>{
    '+': 'arithmetic operators',
    '-': 'arithmetic operators',
    '*': 'arithmetic operators',
    '/': 'arithmetic operators',
    '%': 'arithmetic operators',
    '==': 'relational operators',
    '!=': 'relational operators',
    '<': 'relational operators',
    '<=': 'relational operators',
    '>': 'relational operators',
    '>=': 'relational operators',
    '&&': 'logical operators',
    '||': 'logical operators',
  };

  Future<void> _openHelpPatch(String name) async {
    _commitInlineEditing();
    final helpName = _operatorHelp[name] ?? name;
    if (!ArdestanAssets.isSafeHelpName(helpName)) {
      await _message(
        'Help',
        'no help file for the object: $name can be found.',
      );
      return;
    }
    try {
      // Project / UDO folder help files first (Java), then bundled.
      final project = c.project;
      if (project != null) {
        for (final candidate in <String>[
          '${project.dir.path}/$helpName.arh',
          '${project.dir.path}/$helpName/$helpName.arh',
        ]) {
          final file = File(candidate);
          if (await file.exists()) {
            c.loadHelpProgram(await ArProgram.loadFile(candidate), helpName);
            return;
          }
        }
      }
      if (!app.helpNames.contains(helpName)) {
        await _message(
          'Help',
          'no help file for the object: $name can be found.',
        );
        return;
      }
      final program = await ArdestanAssets.loadHelpPatch(helpName);
      c.loadHelpProgram(program, helpName);
    } catch (e) {
      // Dialog keeps the Java wording; the cause goes to the
      // console in policy format (ERROR-HANDLING.md).
      c.log(
        describeError(e, action: 'Could not open help patch', path: helpName),
      );
      await _message(
        'Help',
        'no help file for the object: $name can be found.',
      );
    }
  }

  /// Help > List All Objects: open the bundled
  /// 'list all objects.arh' patch (all 45 built-in objects)
  /// as a help tab, like the original Java behaviour.
  Future<void> _listAllObjectsPatch() => _openHelpPatch('list all objects');

  Future<void> _searchObjects() async {
    // Searchable class list from the live class database,
    // size persisted in dialogSizes.
    final stored = app.settings.dialogSizes['listAllObjects'];
    final result = await showListAllObjectsDialog(
      context,
      classNames: c.db.classNames,
      initialSize: (stored != null && stored.length >= 2)
          ? Size(stored[0], stored[1])
          : null,
    );
    if (result == null || !mounted) return;
    app.settings.setDialogSize(
      'listAllObjects',
      result.size.width,
      result.size.height,
    );
    switch (result.action) {
      case ObjectListAction.openHelp:
        await _openHelpPatch(result.className);
      case ObjectListAction.insert:
        if (!c.active.isText && c.hasDocuments) {
          final pos =
              _canvasKey.currentState?.lastMousePatch ?? const Offset(40, 40);
          _canvasKey.currentState?.startNewObject(pos, result.className);
        }
    }
  }

  Widget _patchHeader() {
    return Container(
      color: const Color(0xFFF2F4F4),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (var i = 0; i < c.documents.length; i++) _patchTab(i),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
        ],
      ),
    );
  }

  Widget _patchTab(int index) {
    final doc = c.documents[index];
    final active = index == c.activeIndex;
    // Drag data is the document id, not a build-time index, and
    // the reorder commits inline editing and keeps the active
    // document active (H3).
    return DragTarget<int>(
      onAcceptWithDetails: (details) {
        _commitInlineEditing();
        c.reorderDocument(details.data, doc.id);
      },
      // Immediate drag (Java DnDTabbedPane), not long-press.
      builder: (context, candidate, rejected) => Draggable<int>(
        data: doc.id,
        feedback: Material(
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: Text(doc.patchName),
          ),
        ),
        child: InkWell(
          onTap: () => _activateDocument(index),
          child: Container(
            padding: const EdgeInsets.only(
              left: 10,
              right: 2,
              top: 4,
              bottom: 4,
            ),
            decoration: BoxDecoration(
              color: active ? Colors.white : const Color(0xFFE2E6E6),
              border: Border(
                right: const BorderSide(color: Color(0xFFC8CECE)),
                top: BorderSide(
                  color: active ? const Color(0xFF2046F0) : Colors.transparent,
                  width: 2,
                ),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${doc.patchName}${doc.dirty ? ' *' : ''}',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: active ? FontWeight.bold : FontWeight.normal,
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close, size: 14),
                  tooltip: 'Close',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 22,
                    minHeight: 22,
                  ),
                  onPressed: () => _closeDocument(doc),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _console() {
    return SizedBox(
      height: app.infoHeight,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            color: const Color(0xFFE8ECEC),
            child: Row(
              children: [
                for (final (index, label) in [
                  (0, 'Console'),
                  (1, 'Serial Monitor'),
                ])
                  InkWell(
                    onTap: () => app.infoTab = index,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 4,
                      ),
                      color: app.infoTab == index
                          ? Colors.white
                          : const Color(0xFFE8ECEC),
                      child: Text(
                        label,
                        style: TextStyle(
                          fontWeight: app.infoTab == index
                              ? FontWeight.bold
                              : FontWeight.normal,
                        ),
                      ),
                    ),
                  ),
                if (c.busy) ...[
                  const SizedBox(width: 12),
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ],
                const Spacer(),
                if (app.infoTab == 0)
                  TextButton(
                    onPressed: c.clearConsole,
                    child: const Text('clear'),
                  ),
              ],
            ),
          ),
          Expanded(
            // IndexedStack keeps the serial panel's state (send
            // field, checkboxes, selection) across tab switches
            // (M11).
            child: IndexedStack(
              index: app.infoTab,
              children: [
                Container(
                  color: Colors.white,
                  child: ListView.builder(
                    controller: _consoleScroll,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    itemCount: c.consoleLines.length,
                    itemBuilder: (context, index) => SelectableText(
                      c.consoleLines[index],
                      style: const TextStyle(
                        fontFamily: 'Courier New',
                        fontFamilyFallback: ['Courier', 'monospace'],
                        fontSize: 14,
                        height: 1.3,
                      ),
                    ),
                  ),
                ),
                SerialMonitorPanel(
                  controller: _serialMonitor,
                  portName: () => c.project?.setting.portName,
                  log: c.log,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
