part of 'main_window.dart';

/// Menu bar definition, keyboard shortcuts, and the File-menu
/// Preferences / Quit actions for [MainWindow].
extension _MainWindowMenus on _MainWindowState {
  // ---------------------------------------------------------------
  // UI

  MenuItemButton _item(
    String label,
    String? shortcut,
    Future<void> Function()? action, {
    bool enabled = true,
  }) {
    return MenuItemButton(
      onPressed: enabled && action != null ? () => action() : null,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label),
          if (shortcut != null) ...[
            const SizedBox(width: 32),
            Text(
              shortcut,
              style: const TextStyle(color: Colors.grey, fontSize: 12),
            ),
          ],
        ],
      ),
    );
  }

  MenuItemButton _syncItem(
    String label,
    String? shortcut,
    void Function()? action, {
    bool enabled = true,
  }) {
    return MenuItemButton(
      onPressed: enabled ? action : null,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label),
          if (shortcut != null) ...[
            const SizedBox(width: 32),
            Text(
              shortcut,
              style: const TextStyle(color: Colors.grey, fontSize: 12),
            ),
          ],
        ],
      ),
    );
  }

  /// Edit-menu action: commit inline editing first so Cut /
  /// Undo / Redo / Paste cannot orphan or retarget the live
  /// edit session (H1).
  void _editAction(void Function() action) {
    _commitInlineEditing();
    action();
  }

  Widget _menuBar() {
    final mod = Platform.isMacOS ? 'Cmd' : 'Ctrl';
    // Patch-oriented actions are disabled on a text tab, where
    // they would mutate the invisible placeholder program (H9).
    final patchActive = c.hasDocuments && !c.active.isText;
    // Print / Open Externally act on the active PDF tab's
    // embedded document, so they are enabled only there.
    final pdfActive = _pdfTabActive;
    return MenuBar(
      children: [
        SubmenuButton(
          menuChildren: [
            _item('New Patch', '$mod+N', _newPatch),
            const Divider(height: 1),
            // Recent / example projects open whole projects,
            // so they live in File (like Arduino IDE), nested
            // so they do not stretch the menu itself.
            SubmenuButton(
              menuChildren: [
                if (app.settings.recentProjects.isEmpty)
                  _item('(No Recent Projects)', null, null, enabled: false)
                else
                  for (final recent in app.settings.recentProjects)
                    _item(
                      recent.split(RegExp(r'[/\\]')).last,
                      null,
                      () => _openProjectPath(recent),
                    ),
              ],
              child: const Text('Recent Projects'),
            ),
            // Examples are grouped into category submenus
            // (Basic Tutorials / ARDX Compatible) so the
            // 30 projects do not form one long flat menu.
            SubmenuButton(
              menuChildren: [
                for (final category
                    in ArdestanAssets.exampleProjectCategories.entries)
                  SubmenuButton(
                    menuChildren: [
                      for (final name in category.value.keys)
                        _item(name, null, () => _openExampleProject(name)),
                    ],
                    child: Text(category.key),
                  ),
              ],
              child: const Text('Examples'),
            ),
            const Divider(height: 1),
            _item('Save', '$mod+S', _savePatch),
            _item('Save As', '$mod+Shift+S', _savePatchAs),
            _item('Export as PDF...', null, _exportPdf, enabled: patchActive),
            _item('Print PDF', '$mod+P', _printActivePdf, enabled: pdfActive),
            _item(
              'Open PDF Externally',
              null,
              _openActivePdfExternally,
              enabled: pdfActive,
            ),
            _item('Close', '$mod+W', _closePatch),
            _item('Close All', '$mod+Shift+W', _closeAll),
            const Divider(height: 1),
            _item('New User-Defined Object', null, _newUserDefinedObject),
            // Java: on macOS Preferences/Quit live in the OS app
            // menu, so File omits them (the Cmd+, / Cmd+Q
            // shortcuts below still work). Windows/Linux get a
            // separator before Preferences and before Quit.
            if (!Platform.isMacOS) ...[
              const Divider(height: 1),
              _item('Preferences', '$mod+,', _preferences),
              const Divider(height: 1),
              _item('Quit', '$mod+Q', _quit),
            ],
          ],
          child: const Text('File'),
        ),
        SubmenuButton(
          menuChildren: [
            _syncItem(
              'Select All',
              '$mod+A',
              () => _editAction(c.selectAll),
              enabled: patchActive,
            ),
            const Divider(height: 1),
            _syncItem(
              'Undo',
              '$mod+Z',
              () => _editAction(c.undo),
              enabled: patchActive && c.canUndo,
            ),
            _syncItem(
              'Redo',
              '$mod+Shift+Z',
              () => _editAction(c.redo),
              enabled: patchActive && c.canRedo,
            ),
            const Divider(height: 1),
            _syncItem(
              'Cut',
              '$mod+X',
              () => _editAction(c.cutSelected),
              enabled: patchActive && c.hasSelection,
            ),
            _syncItem(
              'Copy',
              '$mod+C',
              () => _editAction(c.copySelected),
              enabled: patchActive && c.hasSelection,
            ),
            _syncItem(
              'Paste',
              '$mod+V',
              () => _editAction(c.paste),
              enabled: patchActive && c.hasClipboard,
            ),
            _syncItem(
              'Delete',
              'Del',
              () => _editAction(c.deleteSelected),
              enabled: patchActive && c.hasSelection,
            ),
            _syncItem(
              'Duplicate',
              '$mod+D',
              () => _editAction(c.duplicateSelected),
              enabled:
                  patchActive &&
                  (c.selectedInstances.isNotEmpty ||
                      c.selectedComments.isNotEmpty ||
                      c.selectedImages.isNotEmpty ||
                      c.selectedButtons.isNotEmpty),
            ),
            const Divider(height: 1),
            _syncItem(
              'Bring to Front',
              '$mod+Shift+]',
              () => _editAction(
                () => c.applyZOrderToSelection(ZOrderAction.bringToFront),
              ),
              enabled: patchActive && c.hasSelection,
            ),
            _syncItem(
              'Bring Forward',
              '$mod+]',
              () => _editAction(
                () => c.applyZOrderToSelection(ZOrderAction.bringForward),
              ),
              enabled: patchActive && c.hasSelection,
            ),
            _syncItem(
              'Send Backward',
              '$mod+[',
              () => _editAction(
                () => c.applyZOrderToSelection(ZOrderAction.sendBackward),
              ),
              enabled: patchActive && c.hasSelection,
            ),
            _syncItem(
              'Send to Back',
              '$mod+Shift+[',
              () => _editAction(
                () => c.applyZOrderToSelection(ZOrderAction.sendToBack),
              ),
              enabled: patchActive && c.hasSelection,
            ),
            const Divider(height: 1),
            _syncItem(
              'Zoom In',
              '$mod+=',
              () => pdfActive
                  ? _pdfViewerController.zoomIn()
                  : c.zoomIn(
                      Offset(
                        app.canvasSize.width / 2,
                        app.canvasSize.height / 2,
                      ),
                    ),
              enabled: patchActive || pdfActive,
            ),
            _syncItem(
              'Zoom Out',
              '$mod+-',
              () => pdfActive
                  ? _pdfViewerController.zoomOut()
                  : c.zoomOut(
                      Offset(
                        app.canvasSize.width / 2,
                        app.canvasSize.height / 2,
                      ),
                    ),
              enabled: patchActive || pdfActive,
            ),
          ],
          child: const Text('Edit'),
        ),
        SubmenuButton(
          menuChildren: [
            _item('Object Box', '$mod+1', _putObjectBox, enabled: patchActive),
            _item(
              'Comment Box',
              '$mod+2',
              _putCommentBox,
              enabled: patchActive,
            ),
            _item(
              'Insert Image...',
              '$mod+3',
              _insertImage,
              enabled: patchActive,
            ),
            _item(
              'Insert Button (Image)...',
              null,
              () => _insertButton(ArPatchButton.kindImage),
              enabled: patchActive,
            ),
            _item(
              'Insert Button (PDF)...',
              null,
              () => _insertButton(ArPatchButton.kindPdf),
              enabled: patchActive,
            ),
          ],
          child: const Text('Put'),
        ),
        SubmenuButton(
          menuChildren: [
            _item(
              'Build',
              '$mod+B',
              () => _build(upload: false),
              enabled: patchActive,
            ),
            _item(
              'Build and Upload',
              '$mod+R',
              () => _build(upload: true),
              enabled: patchActive,
            ),
            const Divider(height: 1),
            _item('New Project', '$mod+Shift+N', _newProject),
            _item('Open Project', '$mod+O', _openProjectDialog),
            _item(
              'Close Project',
              null,
              _closeProject,
              enabled: c.project != null,
            ),
            _item(
              openProjectFolderLabel(),
              null,
              _openProjectFolderInFileManager,
              enabled: c.project != null,
            ),
            const Divider(height: 1),
            _item('Project Settings', null, _projectSettings),
          ],
          child: const Text('Project'),
        ),
        SubmenuButton(
          menuChildren: [
            _item('Board Manager', null, _boardManager),
            _item('Update Core Index', null, () async {
              await _runCli(
                'arduino-cli core update-index',
                () => _cli.updateCoreIndex(onOutput: c.log),
              );
            }),
            const Divider(height: 1),
            _item('Library Manager', null, _libraryManager),
            _item('Upgrade Libraries', null, () async {
              await _runCli(
                'arduino-cli lib upgrade',
                () => _cli.upgradeLibrary(onOutput: c.log),
              );
            }),
            _item('Update Library Index', null, () async {
              await _runCli(
                'arduino-cli lib update-index',
                () => _cli.updateLibraryIndex(onOutput: c.log),
              );
            }),
            const Divider(height: 1),
            _item('Select Connected Board', null, _selectConnectedBoard),
            _item('Port', null, _selectPort),
            _item('Board', null, _selectBoard),
          ],
          child: const Text('Tools'),
        ),
        SubmenuButton(
          menuChildren: [
            // Java: About is in the OS app menu on macOS.
            if (!Platform.isMacOS)
              _item('About', null, () => showArdestanAboutDialog(context)),
            _item('List All Objects', null, _listAllObjectsPatch),
            _item('Search Objects...', null, _searchObjects),
          ],
          child: const Text('Help'),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------
  // Keyboard shortcuts (Java accelerators; Ctrl = Cmd on macOS)

  bool _onKey(KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return false;
    if (!mounted) return false;
    // Don't steal keys from dialogs / text fields.
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return false;
    final keyboard = HardwareKeyboard.instance;
    // Platform menu-shortcut modifier only (Java
    // getMenuShortcutKeyMaskEx): Cmd on macOS, Ctrl elsewhere.
    // Ctrl+Tab tab cycling below is the one exception, kept on
    // both platforms.
    final mod = Platform.isMacOS
        ? keyboard.isMetaPressed
        : keyboard.isControlPressed;
    final shift = keyboard.isShiftPressed;
    final key = event.logicalKey;

    // Don't steal keys from dialogs / text fields, except
    // document-level shortcuts (Save / Build / Close / Quit /
    // tab cycling / Put), which have no text-editing meaning:
    // Ctrl+S inside the inline editor used to be swallowed
    // entirely (H1). Text keys (Ctrl+A/Z/X/C/V, Backspace,
    // arrows) stay native. The actions commit inline editing
    // first, so the typed text is included.
    final focusContext = FocusManager.instance.primaryFocus?.context;
    if (focusContext != null &&
        (focusContext.widget is EditableText ||
            focusContext.findAncestorWidgetOfExactType<EditableText>() !=
                null ||
            focusContext.findAncestorWidgetOfExactType<SelectableText>() !=
                null)) {
      final documentKeys = <LogicalKeyboardKey>{
        LogicalKeyboardKey.keyS,
        LogicalKeyboardKey.keyB,
        LogicalKeyboardKey.keyR,
        LogicalKeyboardKey.keyW,
        LogicalKeyboardKey.keyP,
        LogicalKeyboardKey.keyQ,
        LogicalKeyboardKey.keyN,
        LogicalKeyboardKey.keyO,
        LogicalKeyboardKey.comma,
        LogicalKeyboardKey.tab,
        LogicalKeyboardKey.digit1,
        LogicalKeyboardKey.digit2,
        LogicalKeyboardKey.digit3,
      };
      // Ctrl+Tab cycles tabs on macOS too, where Ctrl is not
      // the menu modifier.
      final tabCycle =
          keyboard.isControlPressed && key == LogicalKeyboardKey.tab;
      if ((!mod && !tabCycle) || !documentKeys.contains(key)) return false;
    }

    if (keyboard.isControlPressed && key == LogicalKeyboardKey.tab) {
      _commitInlineEditing();
      c.cycleDocument(shift ? -1 : 1);
      return true;
    }

    // Editing shortcuts must not act mid connection-drag (M7:
    // Backspace/Ctrl+Z deleted/undid the drag source, then the
    // release created a dangling cord).
    if ((_canvasKey.currentState?.isConnectionDragActive ?? false) &&
        (key == LogicalKeyboardKey.backspace ||
            key == LogicalKeyboardKey.delete ||
            (mod &&
                (key == LogicalKeyboardKey.keyZ ||
                    key == LogicalKeyboardKey.keyX)))) {
      return true;
    }

    if (!mod) {
      if (key == LogicalKeyboardKey.backspace ||
          key == LogicalKeyboardKey.delete) {
        if (c.hasSelection) {
          _editAction(c.deleteSelected);
          return true;
        }
      } else if (key == LogicalKeyboardKey.escape) {
        _editAction(c.clearSelection);
        return true;
      } else if (key == LogicalKeyboardKey.arrowLeft ||
          key == LogicalKeyboardKey.arrowRight ||
          key == LogicalKeyboardKey.arrowUp ||
          key == LogicalKeyboardKey.arrowDown) {
        if (c.hasSelection) {
          _commitInlineEditing();
          // Coalesce key-repeat nudges into one undo step (M4).
          final now = DateTime.now();
          final coalesce =
              _lastNudgeDocumentId == c.active.id &&
              _lastNudgeTime != null &&
              now.difference(_lastNudgeTime!) <
                  const Duration(milliseconds: 800);
          if (!coalesce) c.beginTransaction();
          _lastNudgeTime = now;
          _lastNudgeDocumentId = c.active.id;
          c.moveSelectedBy(
            Offset(
              key == LogicalKeyboardKey.arrowLeft
                  ? -1
                  : key == LogicalKeyboardKey.arrowRight
                  ? 1
                  : 0,
              key == LogicalKeyboardKey.arrowUp
                  ? -1
                  : key == LogicalKeyboardKey.arrowDown
                  ? 1
                  : 0,
            ),
          );
          return true;
        }
      }
      return false;
    }

    void run(Future<void> Function() action) {
      action();
    }

    if (key == LogicalKeyboardKey.keyN && shift) {
      run(_newProject);
    } else if (key == LogicalKeyboardKey.keyN) {
      run(_newPatch);
    } else if (key == LogicalKeyboardKey.keyO) {
      run(_openProjectDialog);
    } else if (key == LogicalKeyboardKey.keyS && shift) {
      run(_savePatchAs);
    } else if (key == LogicalKeyboardKey.keyS) {
      run(_savePatch);
    } else if (key == LogicalKeyboardKey.keyP) {
      // Print the active PDF tab's document; on other tabs
      // Ctrl+P keeps its previous (unhandled) behaviour.
      if (!_pdfTabActive) return false;
      run(_printActivePdf);
    } else if (key == LogicalKeyboardKey.keyW && shift) {
      run(_closeAll);
    } else if (key == LogicalKeyboardKey.keyW) {
      run(_closePatch);
    } else if (key == LogicalKeyboardKey.keyQ) {
      run(_quit);
    } else if (key == LogicalKeyboardKey.comma) {
      run(_preferences);
    } else if (key == LogicalKeyboardKey.keyA) {
      _editAction(c.selectAll);
    } else if (key == LogicalKeyboardKey.keyZ && shift) {
      _editAction(c.redo);
    } else if (key == LogicalKeyboardKey.keyZ) {
      _editAction(c.undo);
    } else if (key == LogicalKeyboardKey.keyX) {
      _editAction(c.cutSelected);
    } else if (key == LogicalKeyboardKey.keyC) {
      _editAction(c.copySelected);
    } else if (key == LogicalKeyboardKey.keyV) {
      _editAction(c.paste);
    } else if (key == LogicalKeyboardKey.equal) {
      // Java Zoom In accelerator is '=' only (no numpad '+').
      // On a PDF tab it zooms the PDF instead of the patch.
      if (_pdfTabActive) {
        _pdfViewerController.zoomIn();
      } else {
        c.zoomIn(Offset(app.canvasSize.width / 2, app.canvasSize.height / 2));
      }
    } else if (key == LogicalKeyboardKey.minus) {
      if (_pdfTabActive) {
        _pdfViewerController.zoomOut();
      } else {
        c.zoomOut(Offset(app.canvasSize.width / 2, app.canvasSize.height / 2));
      }
    } else if (key == LogicalKeyboardKey.digit1) {
      run(_putObjectBox);
    } else if (key == LogicalKeyboardKey.digit2) {
      run(_putCommentBox);
    } else if (key == LogicalKeyboardKey.digit3) {
      run(_insertImage);
    } else if (key == LogicalKeyboardKey.keyD) {
      _editAction(c.duplicateSelected);
    } else if (key == LogicalKeyboardKey.bracketRight && shift) {
      _editAction(() => c.applyZOrderToSelection(ZOrderAction.bringToFront));
    } else if (key == LogicalKeyboardKey.bracketRight) {
      _editAction(() => c.applyZOrderToSelection(ZOrderAction.bringForward));
    } else if (key == LogicalKeyboardKey.bracketLeft && shift) {
      _editAction(() => c.applyZOrderToSelection(ZOrderAction.sendToBack));
    } else if (key == LogicalKeyboardKey.bracketLeft) {
      _editAction(() => c.applyZOrderToSelection(ZOrderAction.sendBackward));
    } else if (key == LogicalKeyboardKey.keyB) {
      run(() => _build(upload: false));
    } else if (key == LogicalKeyboardKey.keyR) {
      run(() => _build(upload: true));
    } else {
      return false;
    }
    return true;
  }

  Future<void> _preferences() async {
    _commitInlineEditing();
    final result = await showDialog<({String cli, String urls})>(
      context: context,
      builder: (context) => PreferencesDialog(
        cliPath: app.arduinoCliPath,
        additionalUrls: app.additionalUrls.join('\n'),
      ),
    );
    if (result == null) return;
    final newUrls = parseAdditionalUrls(result.urls);
    final urlsChanged = newUrls.join('\n') != app.additionalUrls.join('\n');
    app.updateToolSettings(
      arduinoCliPath: result.cli.trim().isEmpty
          ? 'arduino-cli'
          : result.cli.trim(),
      additionalUrls: newUrls,
    );
    // No index update when nothing relevant changed (L3).
    if (!urlsChanged) return;
    await _message(
      'Preferences',
      'The list of the additional URLs has been updated. '
          'The core index will be updated now.',
    );
    await _runCli(
      'arduino-cli core update-index',
      () => _cli.updateCoreIndex(onOutput: c.log),
    );
  }

  Future<void> _quit() async {
    _commitInlineEditing();
    if (!await _resolveUnsavedChanges()) return;
    if (!mounted) return;
    final ok = await showConfirmDialog(
      context,
      title: 'Confirm Exit',
      message: 'Do you want to exit the Ardestan IDE?',
      confirmLabel: 'Yes',
    );
    if (ok) {
      await _closeSerialForExit();
      exit(0);
    }
  }

  Future<void> _closeSerialForExit() async {
    try {
      await _serialMonitor.setActive(false, null);
    } catch (e) {
      // Exit must not be blocked by a serial close failure; the
      // port is released by process exit. Console only
      // (ERROR-HANDLING.md: background failure).
      c.log(
        'warning: ${describeError(e, action: 'Could not close the serial port')}',
      );
    }
  }

  /// Window close (X button / Alt+F4 / OS close request, H5):
  /// run the same unsaved-changes flow as Quit. Returning
  /// [AppExitResponse.cancel] keeps the window open. No extra
  /// Confirm Exit dialog: closing the window already expressed
  /// the intent to exit.
  Future<AppExitResponse> _onExitRequested() async {
    if (_exitRequestInProgress) return AppExitResponse.cancel;
    _exitRequestInProgress = true;
    try {
      _commitInlineEditing();
      if (!await _resolveUnsavedChanges()) {
        return AppExitResponse.cancel;
      }
      await _closeSerialForExit();
      return AppExitResponse.exit;
    } finally {
      _exitRequestInProgress = false;
    }
  }
}
