part of 'main_window.dart';

/// The first-run setup steps (Java `ArduinoCLIBackground._firstExec`):
/// update the core index, then install the default `arduino:avr`
/// platforms so Select Board is not empty on a fresh machine.
/// [onStep] is called with each step's command name before it runs,
/// so the caller can name the failing step in its retry dialog.
/// Throws whatever the failing step throws; retrying the whole
/// sequence is safe (install is idempotent).
Future<void> runFirstRunSetup(
  ArduinoCli cli, {
  void Function(String line)? onOutput,
  void Function(String step)? onStep,
}) async {
  onStep?.call('update-index');
  await cli.updateCoreIndex(onOutput: onOutput);
  onStep?.call('core install arduino:avr');
  onOutput?.call('installing the arduino:avr platforms...');
  await cli.installCore('arduino:avr', onOutput: onOutput);
}

/// arduino-cli execution: first-run core index update, board / port
/// selection, board and library managers, and Build / Upload.
extension _BuildRunner on _MainWindowState {
  /// Bundled arduino-cli (Java ships it) + first-run core index
  /// update and `arduino:avr` platform install with retry, as in
  /// Java ArdestanIDE firstExec (`ArduinoCLIBackground._firstExec`:
  /// update index, then install the default AVR platforms, so
  /// Select Board is not empty on a fresh machine).
  Future<void> _initArduinoCliAndFirstRun() async {
    if (app.settings.arduinoCliPath == null) {
      final bundled = await BundledArduinoCli.bundledArduinoCliPath();
      if (bundled != null && mounted) {
        app.useBundledArduinoCli(bundled);
      }
    }
    if (app.settings.firstRunDone) return;
    while (mounted) {
      // Which step failed, for the retry dialog. Retry redoes
      // both steps, as in Java (install is idempotent).
      var step = 'update-index';
      try {
        // Shares the busy flag with Build/managers (S3).
        c.setBusy(true);
        try {
          await runFirstRunSetup(
            _cli,
            onOutput: c.log,
            onStep: (s) => step = s,
          );
        } finally {
          c.setBusy(false);
        }
        app.settings.firstRunDone = true;
        return;
      } catch (e) {
        if (!mounted) return;
        final retry = await showConfirmDialog(
          context,
          title: 'Ardestan IDE',
          message:
              "Failed to perform the '$step' command. "
              'Make sure you are connected to the Internet.\n'
              '${describeError(e, action: 'Could not complete the first-run setup')}',
          confirmLabel: 'Retry',
        );
        if (!retry) {
          app.settings.firstRunDone = true;
          return;
        }
      }
    }
  }

  // ---------------------------------------------------------------
  // Tools (arduino-cli)

  /// Console form of a build/tool failure. A missing arduino-cli
  /// arrives as an [ArduinoCliException] wrapping the
  /// [ProcessException], so [describeError] already names the
  /// executable and the Preferences next action (the old code
  /// special-cased [ProcessException] here and printed the
  /// literal text `$app.arduinoCliPath`).
  String _cliError(Object e) => 'ERROR: ${describeError(e)}';

  Future<T?> _runCli<T>(String label, Future<T> Function() action) async {
    if (c.busy) {
      c.log('the previous command is still being processed.');
      return null;
    }
    c.setBusy(true);
    c.log('> $label');
    try {
      final result = await action();
      // Java ArduinoCLIBackground progress phrases.
      c.log('done.');
      return result;
    } catch (e) {
      c.log('error!');
      c.log(_cliError(e));
      return null;
    } finally {
      c.setBusy(false);
    }
  }

  Future<bool> _saveProjectSettingsQuietly() async {
    final project = c.project;
    if (project == null) return false;
    try {
      await project.save();
      return true;
    } catch (e) {
      c.log(
        'warning: ${describeError(e, action: 'Could not save project setting')}',
      );
      return false;
    }
  }

  /// Apply a board/port selection, reverting the in-memory
  /// setting when saving fails (L3).
  Future<bool> _applyProjectSetting(
    ArProject project,
    void Function() change,
  ) async {
    final previous = ProjectSettings(
      boardName: project.setting.boardName,
      fqbn: project.setting.fqbn,
      portName: project.setting.portName,
      usePROGMEMforConnections: project.setting.usePROGMEMforConnections,
      usePROGMEMforOutlets: project.setting.usePROGMEMforOutlets,
    );
    change();
    if (await _saveProjectSettingsQuietly()) return true;
    project.setting = previous;
    c.touch(markDirty: false);
    return false;
  }

  Future<void> _selectBoard() async {
    final boards = await _runCli(
      'arduino-cli board listall',
      () => _cli.listAllBoards(),
    );
    if (boards == null || !mounted) return;
    if (boards.isEmpty) {
      await _message(
        'Board',
        'No boards found. Install a board core first '
            '(Tools > Board Manager, after Tools > Update Core Index).',
      );
      return;
    }
    final picked = await showListPickerDialog(
      context,
      title: 'Select the Arduino device',
      frameLabel: 'Board(s)',
      initialSelectedId: c.project?.setting.fqbn,
      items: boards
          .map((b) => PickerItem(id: b.fqbn, label: b.name, detail: b.fqbn))
          .toList(),
    );
    if (picked == null) return;
    final project = c.project;
    if (project == null) {
      await _message(
        'Board',
        'No project is open; board "${picked.label}" was not saved.',
      );
      return;
    }
    final saved = await _applyProjectSetting(project, () {
      project.setting.boardName = picked.label;
      project.setting.fqbn = picked.id;
    });
    if (!saved) return;
    c.log('Board:${picked.label} (FQBN: ${picked.id}) was selected.');
    c.touch(markDirty: false);
  }

  Future<void> _selectPort() async {
    if (c.project == null) {
      await _message(
        'Port',
        'No project is open. Open a project file or create a new '
            'one first.',
      );
      return;
    }
    final ports = await _runCli(
      'arduino-cli board list',
      () => _cli.listPorts(),
    );
    if (ports == null || !mounted) return;
    if (ports.isEmpty) {
      await _message('Port', 'No serial ports detected.');
      return;
    }
    final picked = await showListPickerDialog(
      context,
      title: 'Select the Arduino port',
      frameLabel: 'Port(s)',
      initialSelectedId: c.project?.setting.portName,
      items: ports
          .map(
            (p) => PickerItem(
              id: p.address,
              label: p.address,
              detail: <String>[
                if (p.protocolLabel.isNotEmpty) p.protocolLabel,
                if (p.boards.isNotEmpty) p.boards.map((b) => b.name).join(', '),
              ].join(' - '),
            ),
          )
          .toList(),
    );
    if (picked == null) return;
    final project = c.project;
    if (project == null) {
      await _message(
        'Port',
        'No project is open; port "${picked.id}" was not saved.',
      );
      return;
    }
    final saved = await _applyProjectSetting(project, () {
      project.setting.portName = picked.id;
      // Java: when no board is selected yet, selecting a port also
      // selects its matching board.
      if ((project.setting.fqbn == null || project.setting.fqbn!.isEmpty)) {
        for (final port in ports) {
          if (port.address == picked.id && port.boards.isNotEmpty) {
            project.setting.boardName = port.boards.first.name;
            project.setting.fqbn = port.boards.first.fqbn;
          }
        }
      }
    });
    if (!saved) return;
    c.log(
      'port:${picked.id} (${project.setting.boardName ?? ''}, '
      'FQBN=${project.setting.fqbn ?? ''}) was selected.',
    );
    c.touch(markDirty: false);
  }

  Future<void> _selectConnectedBoard() async {
    if (c.project == null) {
      await _message(
        'Select Connected Board',
        'No project is open. Open a project file or create a new '
            'one first.',
      );
      return;
    }
    final ports = await _runCli(
      'arduino-cli board list',
      () => _cli.listPorts(),
    );
    if (ports == null || !mounted) return;
    final items = <PickerItem>[];
    final byId = <String, ({PortInfo port, BoardInfo board})>{};
    for (final port in ports) {
      for (final board in port.boards) {
        final id = '${port.address}|${board.fqbn}';
        byId[id] = (port: port, board: board);
        items.add(
          PickerItem(
            id: id,
            label: board.name,
            detail: '${port.address} - ${board.fqbn}',
          ),
        );
      }
    }
    if (items.isEmpty) {
      await _message(
        'Select Connected Board',
        'No connected board was detected on any port.',
      );
      return;
    }
    final picked = await showListPickerDialog(
      context,
      title: 'Select Connected Board',
      items: items,
    );
    if (picked == null) return;
    final project = c.project;
    if (project == null) {
      await _message(
        'Select Connected Board',
        'No project is open; the selection was not saved.',
      );
      return;
    }
    final chosen = byId[picked.id]!;
    final saved = await _applyProjectSetting(project, () {
      project.setting.portName = chosen.port.address;
      project.setting.boardName = chosen.board.name;
      project.setting.fqbn = chosen.board.fqbn;
    });
    if (!saved) return;
    // One combined line, as in Java selectConnectedBoard.
    c.log(
      'Board:${chosen.board.name} (FQBN: ${chosen.board.fqbn}) '
      '@ ${chosen.port.address} was selected.',
    );
    c.touch(markDirty: false);
  }

  Future<void> _boardManager() async {
    if (c.busy) {
      c.log('the previous command is still being processed.');
      return;
    }
    c.setBusy(true);
    try {
      await showManagerDialog(
        context,
        title: 'Board Manager',
        log: c.log,
        search: (keyword) async {
          final cores = await _cli.searchCore(keyword);
          return cores
              .map(
                (core) => PickerItem(
                  id: core.id,
                  label: core.name.isEmpty ? core.id : core.name,
                  detail:
                      '${core.name} (${core.id}, '
                      'version=${core.latest ?? core.installed ?? ''})'
                      '${core.installed != null ? ' - installed ${core.installed}' : ''}',
                ),
              )
              .toList();
        },
        install: (item) => _cli.installCore(item.id, onOutput: c.log),
        listInstalled: () async {
          final cores = await _cli.listInstalledCores();
          return cores
              .map(
                (core) => PickerItem(
                  id: core.id,
                  label: core.name.isEmpty ? core.id : core.name,
                  detail:
                      '${core.id} - installed ${core.installed ?? ''}'
                      '${core.latest != null ? ' - latest ${core.latest}' : ''}',
                ),
              )
              .toList();
        },
        uninstall: (item) => _cli.uninstallCore(item.id, onOutput: c.log),
        upgrade: (item) async {
          final cores = await _cli.listInstalledCores();
          for (final core in cores) {
            if (core.id == item.id &&
                core.installed != null &&
                core.installed == core.latest) {
              await _message(
                'Board Manager',
                'The latest version is already installed.',
              );
              return;
            }
          }
          await _cli.upgradeCore(item.id, onOutput: c.log);
        },
      );
    } finally {
      c.setBusy(false);
    }
  }

  Future<void> _libraryManager() async {
    if (c.busy) {
      c.log('the previous command is still being processed.');
      return;
    }
    c.setBusy(true);
    try {
      await showManagerDialog(
        context,
        title: 'Library Manager',
        log: c.log,
        installedTabLabel: 'Uninstall',
        versionSelection: true,
        search: (keyword) async {
          final results = await _cli.searchLibrary(keyword);
          return results
              .map(
                (lib) => PickerItem(
                  id: lib.name,
                  label: lib.name,
                  detail:
                      '${lib.name} (${lib.versions.length} version(s) '
                      'found)\n${lib.fullInfo}',
                  versions: lib.versions,
                ),
              )
              .toList();
        },
        install: (item) => _cli.installLibrary(item.id, onOutput: c.log),
        installVersion: (item, version) =>
            _cli.installLibrary(item.id, version: version, onOutput: c.log),
        listInstalled: () async {
          final libs = await _cli.listInstalledLibraries();
          return libs
              .map(
                (lib) => PickerItem(
                  id: lib.name,
                  label: lib.name,
                  detail: 'installed ${lib.version ?? ''}',
                ),
              )
              .toList();
        },
        uninstall: (item) => _cli.uninstallLibrary(item.id, onOutput: c.log),
      );
    } finally {
      c.setBusy(false);
    }
  }

  // ---------------------------------------------------------------
  // Build

  Future<void> _build({required bool upload}) async {
    // Include the uncommitted inline edit in the dirty check
    // and in what is generated (H1).
    _commitInlineEditing();
    final project = c.project;
    if (project == null) {
      await _message(
        'Build',
        'No project is open. Create or open a project first '
            '(Project > New Project / Open Project).',
      );
      return;
    }
    if (!c.hasDocuments) {
      await _message('Build', 'No patch is open.');
      return;
    }
    if (c.active.isText) {
      // Never generate from a text tab's empty placeholder
      // program (H9).
      await _message(
        'Build',
        'Build operates on a patch. Switch to a patch tab first.',
      );
      return;
    }
    final doc = c.active;
    final setting = project.setting;
    if (setting.fqbn == null || setting.fqbn!.isEmpty) {
      await _message(
        'Build',
        'No Arduino board is selected.\n'
            'Please select one from the menu (Tools > Board).',
      );
      return;
    }
    if (upload && (setting.portName == null || setting.portName!.isEmpty)) {
      await _message(
        'Build and Upload',
        'No port is selected.\n'
            'Please select one from the menu (Tools > Port).',
      );
      return;
    }
    final isHelpPatch =
        doc.displayName != null ||
        (doc.patchPath?.toLowerCase().endsWith('.arh') ?? false);
    if (doc.patchPath == null && !isHelpPatch) {
      await _message(
        'Build',
        'this patch is not saved yet. Save the patch to compile.',
      );
      return;
    }
    if (doc.dirty && !isHelpPatch) {
      await _message(
        'Build',
        'The patch is modified but not saved yet. '
            'Save the patch to compile.',
      );
      return;
    }
    // Patch name must not collide with a built-in object name.
    final patchBase = doc.patchName
        .replaceAll(RegExp(r'\.(ard|arh).*$'), '')
        .trim();
    final builtin = c.db[patchBase];
    if (builtin != null && !builtin.isSubpatch && !builtin.isUserDefined) {
      await _message(
        'Build',
        'The patch name "$patchBase" conflicts with a built-in '
            'object name.',
      );
      return;
    }
    if (c.busy) {
      c.log('the previous command is still being processed.');
      return;
    }

    // Capture everything the build uses (S3): switching tabs /
    // project or editing during the awaits must not change
    // what is built relative to what was checked.
    final programSnapshot = ArProgram.fromJsonString(
      doc.program.toJsonString(),
    );
    final patchName = doc.patchName;
    final fqbn = setting.fqbn!;
    final boardName = setting.boardName;
    final portName = setting.portName;
    final settingSnapshot = ProjectSettings(
      boardName: setting.boardName,
      fqbn: setting.fqbn,
      portName: setting.portName,
      usePROGMEMforConnections: setting.usePROGMEMforConnections,
      usePROGMEMforOutlets: setting.usePROGMEMforOutlets,
    );
    c.setBusy(true);
    try {
      await _registerProjectClasses();
      final sketchDir = project.arduinoProjectDirectory.path;
      c.log('building the patch: $patchName.........done.');
      // Java cleanArduinoDirectory: remove old generated files.
      final sketchDirectory = Directory(sketchDir);
      if (await sketchDirectory.exists()) {
        await for (final entity in sketchDirectory.list()) {
          if (entity is File) await entity.delete();
        }
      }
      final generator = ArduinoSourceCodeGenerator(
        classDb: c.db,
        assetsDir: await ArdestanAssets.generatorAssetsDir(),
        setting: settingSnapshot,
      );
      await generator.generateToDirectory(
        programSnapshot,
        sketchDir,
        sketchName: project.projectName,
      );
      c.log(
        'generated the arduino source files inside the arduino project folder.',
      );

      c.log(
        'building the arduino project... '
        '(board:$boardName, fqbn:$fqbn)',
      );
      await _cli.compile(fqbn: fqbn, sketchDir: sketchDir, onOutput: c.log);
      c.log('done.');

      if (upload) {
        c.log('uploading the arduino project... (port:$portName)');
        var serialClosed = false;
        try {
          await _serialMonitor.closeForUpload();
          serialClosed = true;
        } catch (e) {
          // No pending reopen must survive a failed close (S3).
          _serialMonitor.cancelPendingReopen();
          c.log(
            'warning: ${describeError(e, action: 'Could not close the serial monitor for upload')}',
          );
        }
        try {
          await _cli.upload(
            fqbn: fqbn,
            port: portName!,
            sketchDir: sketchDir,
            onOutput: c.log,
          );
        } finally {
          if (serialClosed) await _serialMonitor.reopenAfterUpload();
        }
        c.log('done.');
      }
    } catch (e, st) {
      // The patch itself is never modified by a failed build;
      // only the generated sketch directory may be partially
      // cleaned/regenerated (ERROR-HANDLING.md).
      c.log('error!');
      c.log(_cliError(e));
      if (categorizeError(e) == ArdestanErrorCategory.programmingBug) {
        c.log('$st');
      }
      if (e is ArPatchCircularReferenceException) {
        await _message(
          'Build',
          describeError(e, action: 'Build failed', path: patchName),
        );
      }
    } finally {
      c.setBusy(false);
    }
  }
}
