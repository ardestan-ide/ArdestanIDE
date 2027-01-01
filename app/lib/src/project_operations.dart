part of 'main_window.dart';

/// Project lifecycle (new / open / close / settings, reopening the
/// last project), project class registration and watchdog,
/// user-defined objects, and the project explorer pane.

/// Files shown under a UDO directory in the project tree (Java
/// FileTreePanel.buildUserDefinedObjectNode): only the related
/// files, grouped by extension in .aud, .h, .hpp, .cpp, .arh
/// order; unrelated files and subdirectories are omitted.
/// Within a group, case-insensitive name order (Java uses
/// filesystem order; the tree sort elsewhere is case-insensitive).
List<File> udoTreeChildren(Directory dir) {
  const extensions = ['.aud', '.h', '.hpp', '.cpp', '.arh'];
  final files = dir.listSync().whereType<File>().toList();
  return [
    for (final ext in extensions)
      ...(files.where((f) => f.path.toLowerCase().endsWith(ext)).toList()
        ..sort((a, b) => a.path.toLowerCase().compareTo(b.path.toLowerCase()))),
  ];
}

extension _ProjectOperations on _MainWindowState {
  /// Reopens the project that was open when the app last ran.
  Future<void> _reopenLastProject() async {
    final path = app.settings.lastProjectPath;
    if (path == null) return;
    final generation = _projectGeneration;
    if (!await File(path).exists()) {
      c.log('last project not found, starting empty: $path');
      app.settings.lastProjectPath = null;
      return;
    }
    ArProject? adopted;
    try {
      final project = await ArProject.load(path);
      // The user opened/closed a project meanwhile: do not adopt
      // the stale one over it (S1).
      if (!mounted || generation != _projectGeneration || c.project != null) {
        return;
      }
      await _adoptProject(project);
      adopted = project;
      final mainPatch = '${project.dir.path}/${project.projectName}.ard';
      if (await File(mainPatch).exists()) {
        c.loadProgram(await ArProgram.loadFile(mainPatch), mainPatch);
        c.log('opened main patch $mainPatch');
      }
    } catch (e) {
      c.log(
        describeError(e, action: 'Could not reopen last project', path: path),
      );
      // Only forget the last project when it never opened; a
      // main-patch failure after adoption keeps it (S1).
      if (adopted == null) app.settings.lastProjectPath = null;
    }
  }

  Future<void> _newUserDefinedObject() async {
    _commitInlineEditing();
    final project = c.project;
    if (project != null && project.readOnly) {
      await _message(
        'New User-Defined Object',
        'This is a bundled example project (read-only). '
            'Save a patch with Save As into your own project '
            'first.',
      );
      return;
    }
    if (project == null) {
      await _message(
        'New User-Defined Object',
        'No project is open. Open a project file or create a new '
            'one first.',
      );
      return;
    }
    final info = await showUdoWizardDialog(context, isUpdate: false);
    if (info == null || !mounted) return;
    // A built-in (or other project) class of the same name would
    // silently shadow the new UDO (M15).
    final existingClass = c.db[info.className];
    if (existingClass != null) {
      await _message(
        'New User-Defined Object',
        'An object named "${info.className}" already exists'
            '${existingClass.isUserDefined || existingClass.isSubpatch ? ' in this project' : ' as a built-in object'}; '
            'choose another name.',
      );
      return;
    }
    final dir = Directory('${project.dir.path}/${info.className}');
    if (await dir.exists()) {
      await _message(
        'New User-Defined Object',
        'The directory already exists: ${dir.path}',
      );
      return;
    }
    // Create in a temp directory, then rename into place (M15):
    // a midway failure leaves no partial directory wedging the
    // name against retry.
    final tmpDir = Directory(
      '${project.dir.path}/.${info.className}.tmp-${DateTime.now().microsecondsSinceEpoch}',
    );
    try {
      await tmpDir.create(recursive: true);
      await File(
        '${tmpDir.path}/${info.className}.aud',
      ).writeAsString(encodeJsonLikeGson(info.toJson()));
      await File(
        '${tmpDir.path}/${info.headerFilename}',
      ).writeAsString(udoHeaderTemplate(info));
      await File(
        '${tmpDir.path}/${info.cppFilename}',
      ).writeAsString(udoCppTemplate(info));
      await File(
        '${tmpDir.path}/${info.className}.arh',
      ).writeAsString(udoHelpPatchJson(info));
      await tmpDir.rename(dir.path);
      await _registerProjectClasses();
      app.projectFileStamps = _scanProjectStamps();
      app.projectClassesChanged();
      c.log('created user-defined object: ${info.className}');
    } catch (e) {
      try {
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      } catch (_) {
        // Best-effort cleanup; the create error is reported below.
      }
      await _message(
        'New User-Defined Object',
        describeError(
          e,
          action: 'Could not create user-defined object',
          path: info.className,
        ),
      );
    }
  }

  Future<void> _updateUserDefinedObject(String audPath) async {
    _commitInlineEditing();
    final ArClassInfo existing;
    try {
      existing = await ArClassInfo.loadUserDefinedFile(audPath);
    } catch (e) {
      await _message(
        'User-defined Object Wizard',
        describeError(
          e,
          action: 'Could not load user-defined object',
          path: audPath,
        ),
      );
      return;
    }
    if (!mounted) return;
    final info = await showUdoWizardDialog(
      context,
      initial: existing,
      isUpdate: true,
    );
    if (info == null || !mounted) return;
    try {
      final oldDir = File(audPath).parent;
      var dir = oldDir;
      if (info.className != existing.className &&
          c.db[info.className] != null &&
          !app.projectClassNames.contains(info.className)) {
        await _message(
          'User-defined Object Wizard',
          'An object named "${info.className}" already exists; '
              'choose another name.',
        );
        return;
      }
      if (info.className != existing.className) {
        final ok = await showConfirmDialog(
          context,
          title: 'User-defined Object Wizard',
          message:
              'The object name has changed. Rename the directory '
              'and files from ${existing.className} to '
              '${info.className}?',
          confirmLabel: 'Rename',
        );
        if (!ok) return;
        final targetDir = Directory('${oldDir.parent.path}/${info.className}');
        if (await targetDir.exists()) {
          await _message(
            'User-defined Object Wizard',
            'The directory already exists: ${targetDir.path}',
          );
          return;
        }
        dir = await oldDir.rename(targetDir.path);
        for (final ext in ['aud', 'arh']) {
          final inner = File('${dir.path}/${existing.className}.$ext');
          final target = File('${dir.path}/${info.className}.$ext');
          if (await inner.exists() && !await target.exists()) {
            await inner.rename(target.path);
          }
        }
        c.log(
          'warning: object renamed from ${existing.className} to '
          '${info.className}; open patches still using the old '
          'name will show it as unknown until edited',
        );
        // Open tabs inside the renamed directory follow it
        // instead of pointing at deleted paths (H6).
        c.repointDocumentsUnder(
          oldDir.path,
          dir.path,
          oldBase: existing.className,
          newBase: info.className,
        );
      }
      // Apply header/cpp filename changes to the files (M15):
      // the .aud must not point at non-existent names.
      for (final (oldName, newName) in <(String?, String?)>[
        (existing.headerFilename, info.headerFilename),
        (existing.cppFilename, info.cppFilename),
      ]) {
        if (oldName == null || newName == null || oldName == newName) {
          continue;
        }
        final oldFile = File('${dir.path}/$oldName');
        final newFile = File('${dir.path}/$newName');
        if (await newFile.exists()) {
          await _message(
            'User-defined Object Wizard',
            'Cannot rename $oldName to $newName: the file '
                'already exists. The .aud was not updated.',
          );
          return;
        }
        if (await oldFile.exists()) {
          await oldFile.rename(newFile.path);
          c.repointDocumentsUnder(oldFile.path, newFile.path);
        }
      }
      await File(
        '${dir.path}/${info.className}.aud',
      ).writeAsString(encodeJsonLikeGson(info.toJson()));
      await _registerProjectClasses();
      c.refreshInstanceInfo();
      app.projectFileStamps = _scanProjectStamps();
      app.projectClassesChanged();
    } catch (e) {
      await _message(
        'User-defined Object Wizard',
        describeError(
          e,
          action: 'Could not update user-defined object',
          path: info.className,
        ),
      );
    }
  }

  // ---------------------------------------------------------------
  // Project actions

  void _unregisterProjectClasses() {
    for (final name in app.projectClassNames) {
      c.db.removeClass(name);
    }
    app.projectClassNames.clear();
  }

  /// Serialize project async work (M13): registration, watchdog
  /// and refresh must not interleave unregister/register on the
  /// shared class database.
  Future<void> _serializedProjectOp(Future<void> Function() op) {
    final result = _projectOpTail.then((_) => op());
    _projectOpTail = result.then((_) {}, onError: (Object _) {});
    return result;
  }

  /// Register .ard subpatches and user-defined objects
  /// (project/name/name.aud, Java layout) in the project.
  Future<void> _registerProjectClasses() =>
      _serializedProjectOp(_registerProjectClassesNow);

  Future<void> _registerProjectClassesNow() async {
    final project = c.project;
    final generation = _projectGeneration;
    _unregisterProjectClasses();
    if (project == null) return;
    try {
      await for (final entity in project.dir.list()) {
        try {
          if (entity is File && entity.path.toLowerCase().endsWith('.ard')) {
            final info = await ArClassInfo.loadSubpatchFile(
              entity.path,
              db: c.db,
            );
            if (generation != _projectGeneration ||
                !identical(c.project, project)) {
              return; // Project switched meanwhile (M13).
            }
            final existing = c.db[info.className];
            if (existing != null && !existing.isSubpatch) {
              c.log(
                'warning: project subpatch "${info.className}" '
                'collides with an existing object and was not '
                'registered',
              );
              continue;
            }
            if (app.projectClassNames.contains(info.className)) {
              c.log(
                'warning: duplicate project class '
                '"${info.className}" ignored',
              );
              continue;
            }
            c.db.addClass(info);
            app.projectClassNames.add(info.className);
          } else if (entity is Directory) {
            final name = entity.path.split(RegExp(r'[/\\]')).last;
            final aud = File('${entity.path}/$name.aud');
            if (await aud.exists()) {
              final info = await ArClassInfo.loadUserDefinedFile(aud.path);
              if (generation != _projectGeneration ||
                  !identical(c.project, project)) {
                return;
              }
              final existing = c.db[info.className];
              if (existing != null && !existing.isUserDefined) {
                c.log(
                  'warning: user-defined object "${info.className}" '
                  'collides with an existing object and was not '
                  'registered',
                );
                continue;
              }
              if (app.projectClassNames.contains(info.className)) {
                c.log(
                  'warning: duplicate project class '
                  '"${info.className}" ignored',
                );
                continue;
              }
              c.db.addClass(info);
              app.projectClassNames.add(info.className);
            }
          }
        } catch (e) {
          c.log(
            'warning: ${describeError(e, action: 'Could not register project class', path: entity.path)}',
          );
        }
      }
    } catch (e) {
      c.log(
        'warning: ${describeError(e, action: 'Could not scan project directory', path: project.dir.path)}',
      );
    }
  }

  /// File stamps for the watchdog: mtime + size, so a same-mtime
  /// content replacement is still noticed (M13). Root .cpp/.h
  /// files are watched too.
  Map<String, String> _scanProjectStamps() {
    final project = c.project;
    final stamps = <String, String>{};
    if (project == null) return stamps;
    String stampOf(File file) {
      final stat = file.statSync();
      return '${stat.modified.microsecondsSinceEpoch}:${stat.size}';
    }

    try {
      for (final entity in project.dir.listSync()) {
        if (entity is File) {
          final lower = entity.path.toLowerCase();
          if (lower.endsWith('.ard') ||
              lower.endsWith('.arh') ||
              lower.endsWith('.cpp') ||
              lower.endsWith('.h') ||
              lower.endsWith('.hpp') ||
              lower.endsWith('.aud')) {
            stamps[entity.path] = stampOf(entity);
          }
        } else if (entity is Directory) {
          // Recursive: nested directories below a UDO dir are
          // watched too (M13).
          for (final sub in entity.listSync(recursive: true)) {
            if (sub is File) stamps[sub.path] = stampOf(sub);
          }
        }
      }
    } catch (_) {
      // Allowed silent catch (ERROR-HANDLING.md): the watchdog
      // polls this every 1.5 s and retries on the next tick;
      // logging a transient directory race would spam the console.
    }
    return stamps;
  }

  /// Java watchdog (1.5s): subpatch/UDO changes are picked up
  /// automatically and open boxes are re-evaluated. Also checks
  /// open files for external edits (M20).
  Future<void> _watchdogTick() async {
    if (c.project == null || c.busy) return;
    if (!c.project!.dir.existsSync()) {
      // Deleted project folder (M14): say so once instead of a
      // silently empty pane with the project still "open".
      if (!_missingProjectLogged) {
        _missingProjectLogged = true;
        c.log(
          'warning: the project directory no longer exists: '
          '${c.project!.dir.path}',
        );
        app.projectClassesChanged();
      }
      return;
    }
    _missingProjectLogged = false;
    c.checkExternalChanges();
    final stamps = _scanProjectStamps();
    var changed = stamps.length != app.projectFileStamps.length;
    if (!changed) {
      for (final entry in stamps.entries) {
        if (app.projectFileStamps[entry.key] != entry.value) {
          changed = true;
          break;
        }
      }
    }
    if (!changed) return;
    // Stamps are stored only after successful registration
    // (M13), so a failed registration is retried next tick.
    await _registerProjectClasses();
    await _refreshProjectPatches();
    c.refreshInstanceInfo();
    app.projectFileStamps = _scanProjectStamps();
    if (mounted) app.projectClassesChanged();
  }

  Future<void> _refreshProjectPatches() async {
    final project = c.project;
    if (project == null) return;
    try {
      final patches = await project.listPatches();
      // Do not resurrect a project closed/switched meanwhile
      // (M13).
      if (!identical(c.project, project)) return;
      c.setProject(project, patches);
    } catch (e) {
      c.log(
        'warning: ${describeError(e, action: 'Could not list project patches', path: project.dir.path)}',
      );
    }
  }

  Future<void> _adoptProject(ArProject project) async {
    _projectGeneration++;
    // Bundled examples live in a temp extraction: never record
    // them as recent / last project (they would reopen a stale
    // temp copy, or a deleted one, on next startup).
    if (!project.readOnly) {
      app.settings.addRecentProject(
        project.projectFile?.path ??
            '${project.dir.path}/${project.projectName}.arp',
      );
    }
    c.setProject(project, <String>[]);
    await _registerProjectClasses();
    app.projectFileStamps = _scanProjectStamps();
    await _refreshProjectPatches();
  }

  Future<void> _newProject() async {
    final dirPath = await showPathDialog(
      context,
      title: 'create a new project',
      label: 'New project directory',
      initial: '${Directory.current.path}/Project01',
      confirmLabel: 'Create',
      // A directory path, not a save-file (M17).
      kind: PathDialogKind.directory,
    );
    if (dirPath == null || dirPath.isEmpty) return;
    if (!await _confirmDiscardIfDirty()) return;
    final path = dirPath.replaceAll(
      RegExp(r'\.arp$', caseSensitive: false),
      '',
    );
    if (await Directory(path).exists()) {
      // The directory picker returns an existing folder; an
      // empty one is fine, a non-empty one is not (M17).
      final entries = await Directory(path).list().toList();
      if (entries.isNotEmpty) {
        await _message(
          'New Project',
          'The directory already exists and is not empty. '
              'Please choose another name.',
        );
        return;
      }
    }
    try {
      final project = await ArProject.create(path);
      c.resetDocuments();
      await _adoptProject(project);
    } catch (e) {
      await _message(
        'New Project',
        describeError(e, action: 'Could not create project', path: path),
      );
    }
  }

  Future<void> _openProjectDialog() async {
    final path = await showPathDialog(
      context,
      title: 'Open Project',
      label: 'Project file path (.arp)',
      initial: '$_initialDir/',
      confirmLabel: 'Open',
      extensions: const ['arp'],
    );
    if (path == null || path.isEmpty) return;
    try {
      // Load first: a failed open leaves the current project
      // untouched and does not prompt about unsaved changes.
      final project = await ArProject.load(path);
      if (!await _confirmDiscardIfDirty()) return;
      c.resetDocuments();
      await _adoptProject(project);
    } catch (e) {
      await _message(
        'Open Project',
        describeError(e, action: 'Could not open project', path: path),
      );
    }
  }

  Future<void> _openProjectPath(String path) async {
    try {
      final project = await ArProject.load(path);
      if (!await _confirmDiscardIfDirty()) return;
      c.resetDocuments();
      await _adoptProject(project);
    } catch (e) {
      await _message(
        'Open Project',
        describeError(e, action: 'Could not open project', path: path),
      );
    }
  }

  /// File > Examples: open a bundled sample project,
  /// closing the current one. Unsaved changes always prompt
  /// Save / Don't Save / Cancel first (as Close Project does);
  /// Cancel leaves the current project untouched. The example
  /// is read-only (help-like): Save routes to Save As.
  Future<void> _openExampleProject(String name) async {
    _commitInlineEditing();
    try {
      // Extract/load first: a failure leaves the current
      // project untouched and does not prompt.
      final example = await ArdestanAssets.extractExampleProject(name);
      if (!mounted) return;
      if (!await _confirmDiscardIfDirty()) return;
      c.resetDocuments();
      await _adoptProject(example.project);
      final first = example.firstPatch;
      if (first != null) {
        c.loadProgram(
          await ArProgram.loadFile(first),
          first,
          readOnly: true,
        );
      }
      c.log('opened example project: $name (read-only)');
    } catch (e) {
      await _message(
        'Examples',
        describeError(e, action: 'Could not open example', path: name),
      );
    }
  }

  /// Reveal [path] in Explorer/Finder/file manager. A failure
  /// (target gone, file manager missing) is a user/external-tool
  /// error: dialog + console via describeError.
  Future<void> _openInFileManager(String path) async {
    try {
      await openInFileManager(path);
    } catch (e) {
      await _message(
        openInFileManagerLabel(),
        describeError(
          e,
          action: 'Could not open in ${fileManagerName()}',
          path: path,
        ),
      );
    }
  }

  /// Project menu: open the project folder, selecting the .arp
  /// file where the OS allows it.
  Future<void> _openProjectFolderInFileManager() async {
    final project = c.project;
    if (project == null) return;
    await _openInFileManager(project.projectFile?.path ?? project.dir.path);
  }

  Future<void> _closeProject() async {
    final project = c.project;
    if (project == null) return;
    _commitInlineEditing();
    if (!await _confirmDiscardIfDirty()) return;
    final name = project.projectName;
    _projectGeneration++;
    c.resetDocuments();
    _unregisterProjectClasses();
    app.projectFileStamps = <String, String>{};
    c.setProject(null, <String>[]);
    // Explicitly closed: do not reopen on next startup.
    app.settings.lastProjectPath = null;
    c.log('project closed: $name');
  }

  Future<void> _projectSettings() async {
    _commitInlineEditing();
    final project = c.project;
    if (project != null && project.readOnly) {
      await _message(
        'Project Settings',
        'This is a bundled example project (read-only); its '
            'settings cannot be changed. Board/port can still '
            'be chosen from the Tools menu for building.',
      );
      return;
    }
    final initial = project?.setting ?? ProjectSettings();
    final result = await showProjectSettingsDialog(context, initial: initial);
    if (result == null) return;
    if (project == null) {
      await _message(
        'Project Settings',
        'No project is open. Open or create a project first; '
            'the setting was not saved.',
      );
      return;
    }
    final previous = project.setting;
    project.setting = result;
    try {
      await project.save();
      c.log(
        'project setting saved: board=${result.boardName}, '
        'fqbn=${result.fqbn}, port=${result.portName}',
      );
      c.touch(markDirty: false);
    } catch (e) {
      // Revert the in-memory setting: the UI must not show
      // values that were not saved (L3).
      project.setting = previous;
      c.touch(markDirty: false);
      await _message(
        'Project Settings',
        describeError(e, action: 'Could not save project setting'),
      );
    }
  }

  List<FileSystemEntity> _projectEntries() {
    final project = c.project;
    if (project == null) return const [];
    // Cache (M14): build runs on every notification (console
    // line, hover, serial chunk); synchronous listing there
    // made all of those pay filesystem IO. The key covers the
    // project, its patch list and the watchdog stamps.
    final cacheKey =
        '${project.dir.path}|${c.projectPatches.join(',')}|'
        '${app.projectFileStamps.length}|'
        '${app.projectFileStamps.values.join(',')}';
    if (_entriesCacheKey == cacheKey) return _entriesCache;
    final udos = <Directory>[];
    final ards = <File>[];
    final arhs = <File>[];
    try {
      for (final entity in project.dir.listSync()) {
        if (entity is Directory) {
          final name = entity.path.split(RegExp(r'[/\\]')).last;
          if (File('${entity.path}/$name.aud').existsSync()) {
            udos.add(entity);
          }
        } else if (entity is File) {
          final lower = entity.path.toLowerCase();
          if (lower.endsWith('.ard')) ards.add(entity);
          if (lower.endsWith('.arh')) arhs.add(entity);
        }
      }
    } catch (_) {
      // Allowed silent catch (ERROR-HANDLING.md): called while
      // building the project pane; a transient listing failure
      // shows an empty pane and the next rebuild retries.
    }
    int byName(FileSystemEntity a, FileSystemEntity b) =>
        a.path.toLowerCase().compareTo(b.path.toLowerCase());
    udos.sort(byName);
    ards.sort(byName);
    arhs.sort(byName);
    _entriesCacheKey = cacheKey;
    _entriesCache = [...udos, ...ards, ...arhs];
    return _entriesCache;
  }

  List<FileSystemEntity> _udoChildren(Directory entity) {
    try {
      return udoTreeChildren(entity);
    } catch (_) {
      // Directory deleted/unreadable between listing and build
      // (M14): show no children instead of throwing in build.
      return const [];
    }
  }

  Future<void> _openProjectEntry(String path) async {
    // Switching to a text tab / UDO wizard unmounts the canvas;
    // commit first so the edit is not disposed uncommitted (H2).
    _commitInlineEditing();
    final lower = path.toLowerCase();
    if (lower.endsWith('.ard')) {
      await _openPatchPath(path);
    } else if (lower.endsWith('.arh')) {
      final name = path
          .split(RegExp(r'[/\\]'))
          .last
          .replaceAll(RegExp(r'\.arh$'), '');
      try {
        c.loadHelpProgram(await ArProgram.loadFile(path), name);
      } catch (e) {
        await _message(
          'Help',
          describeError(e, action: 'Could not open help patch', path: path),
        );
      }
    } else if (lower.endsWith('.aud')) {
      await _updateUserDefinedObject(path);
    } else if (lower.endsWith('.cpp') ||
        lower.endsWith('.h') ||
        lower.endsWith('.hpp')) {
      try {
        final file = File(path);
        final size = await file.length();
        if (size > 2 * 1024 * 1024) {
          await _message(
            'Open',
            'The file is too large to edit here '
                '(${(size / 1024 / 1024).toStringAsFixed(1)} MB, '
                'limit 2 MB): $path',
          );
          return;
        }
        c.loadTextDocument(path, await file.readAsString());
      } catch (e) {
        await _message(
          'Open',
          describeError(e, action: 'Could not open file', path: path),
        );
      }
    }
  }

  Future<void> _treeContextMenu(
    Offset globalPos,
    FileSystemEntity entity, {
    bool isUdoFile = false,
  }) async {
    final chosen = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        Rect.fromPoints(globalPos, globalPos),
        Offset.zero & MediaQuery.sizeOf(context),
      ),
      items: [
        PopupMenuItem(value: 'reveal', child: Text(openInFileManagerLabel())),
        const PopupMenuDivider(),
        const PopupMenuItem(value: 'rename', child: Text('Rename')),
        const PopupMenuItem(value: 'duplicate', child: Text('Duplicate')),
        const PopupMenuItem(value: 'delete', child: Text('Delete')),
      ],
    );
    if (chosen == null || !mounted) return;
    if (chosen == 'reveal') {
      await _openInFileManager(entity.path);
      return;
    }
    if (c.project?.readOnly ?? false) {
      await _message(
        'Project',
        'This is a bundled example project (read-only): its '
            'files cannot be renamed, duplicated or deleted. '
            'Use Save As to make your own copy.',
      );
      return;
    }
    if (isUdoFile) {
      await _message(
        'Project',
        'Files inside a user-defined object directory cannot be '
            'renamed, duplicated or deleted individually. '
            'Use the User-defined Object Wizard.',
      );
      return;
    }
    _commitInlineEditing();
    final path = entity.path;
    final name = path.split(RegExp(r'[/\\]')).last;
    final parent = entity.parent.path;
    switch (chosen) {
      case 'rename':
        // Java (row 2): only .ard/.arh files; directories are
        // refused pointing at the UDO wizard, and the new name
        // is validated.
        if (entity is Directory) {
          await _message(
            'Rename',
            "Only a '.ard' file or '.arh' file can be renamed "
                'here (This is a directory).\n'
                "To rename a user-defined object, click its "
                "'.aud' file and use the User-defined Object "
                'Update Wizard.',
          );
          return;
        }
        if (!isValidArdFilename(name) && !isValidArhFilename(name)) {
          await _message(
            'Rename',
            "Only a '.ard' file or '.arh' file can be renamed "
                'here.\n'
                "To rename a user-defined object, click its "
                "'.aud' file and use the User-defined Object "
                'Update Wizard.',
          );
          return;
        }
        final input = await showTextDialog(
          context,
          title: 'Rename',
          label: 'New name',
          initial: name,
          confirmLabel: 'Rename',
        );
        if (input == null || input.trim().isEmpty) return;
        final newName = validatedNewFilename(input, name);
        if (newName == null) {
          await _message('Rename', 'Invalid filename for an Ardestan patch.');
          return;
        }
        if (newName == name) return;
        try {
          final newPath = '$parent/$newName';
          if (await FileSystemEntity.type(newPath) !=
              FileSystemEntityType.notFound) {
            await _message(
              'Rename',
              'The file: $newName already exists. '
                  'Use a different name.',
            );
            return;
          }
          await (entity as File).rename(newPath);
          c.repointDocumentsUnder(path, newPath);
          c.log('Renamed the file: $name to $newName');
          await _registerProjectClasses();
          await _refreshProjectPatches();
          app.projectFileStamps = _scanProjectStamps();
          app.projectClassesChanged();
        } catch (e) {
          await _message(
            'Rename',
            describeError(e, action: 'Renaming failed', path: path),
          );
        }
      case 'duplicate':
        // Java (row 1): ask for the new name, candidate
        // <stem>_2, _3, ...; UDO duplicate writes a fresh .aud
        // with the new class name and renamed cpp/header/help.
        final isDir = entity is Directory;
        if (!isDir && !isValidArdFilename(name) && !isValidArhFilename(name)) {
          await _message(
            'Duplicate',
            "This doesn't seem to be a valid Ardestan visual "
                'program file.',
          );
          return;
        }
        final candidate = duplicateCandidateName(
          parent,
          name,
          isDirectory: isDir,
        );
        final input = await showTextDialog(
          context,
          title: 'Duplicate',
          label: 'Input a New Filename',
          initial: candidate,
          confirmLabel: 'OK',
        );
        if (input == null || input.trim().isEmpty) return;
        try {
          if (isDir) {
            final newClassName = input.trim();
            if (!isValidUdoClassName(newClassName)) {
              await _message(
                'Duplicate',
                'Invalid name for a user-defined object.',
              );
              return;
            }
            await duplicateUdoDirectory(entity, parent, newClassName);
            c.log(
              'Duplicated the user-defined object directory: '
              '$name as $newClassName',
            );
          } else {
            final newName = validatedNewFilename(input, name);
            if (newName == null) {
              await _message(
                'Duplicate',
                'Invalid filename for an Ardestan patch.',
              );
              return;
            }
            final newPath = '$parent/$newName';
            if (await FileSystemEntity.type(newPath) !=
                FileSystemEntityType.notFound) {
              await _message(
                'Duplicate',
                'The file: $newName already exists. '
                    'Use a different name.',
              );
              return;
            }
            await (entity as File).copy(newPath);
            c.log('Duplicated the file: $name as $newName');
          }
          await _registerProjectClasses();
          await _refreshProjectPatches();
          app.projectFileStamps = _scanProjectStamps();
          app.projectClassesChanged();
        } catch (e) {
          await _message(
            'Duplicate',
            e is ArdestanUserInputException
                ? e.message
                : describeError(e, action: 'Duplication failed', path: path),
          );
        }
      case 'delete':
        // Open tabs at/under the path (a UDO directory's inner
        // text/help tabs included) close with the delete; dirty
        // ones lose unsaved changes, which the confirmation
        // must name (H6).
        final openDocs = c.documentsAtOrUnder(path);
        final dirtyDocs = openDocs.where((d) => d.dirty).toList();
        final message = StringBuffer('Delete $name?');
        if (dirtyDocs.isNotEmpty) {
          message.write(
            '\n\nUnsaved changes in '
            '${dirtyDocs.map((d) => d.patchName).join(', ')} '
            'will be lost.',
          );
        } else if (openDocs.isNotEmpty) {
          message.write(
            '\n\nOpen tab(s) '
            '${openDocs.map((d) => d.patchName).join(', ')} '
            'will be closed.',
          );
        }
        final ok = await showConfirmDialog(
          context,
          title: 'Delete',
          message: message.toString(),
          confirmLabel: 'Delete',
        );
        if (!ok) return;
        try {
          // Delete first: a failed delete leaves the open tabs
          // (and any unsaved changes in them) untouched.
          await entity.delete(recursive: entity is Directory);
          for (final doc in openDocs) {
            c.closeDocumentById(doc.id);
          }
          await _registerProjectClasses();
          await _refreshProjectPatches();
          app.projectFileStamps = _scanProjectStamps();
          app.projectClassesChanged();
        } catch (e) {
          await _message(
            'Delete',
            describeError(e, action: 'Could not delete', path: path),
          );
        }
    }
  }

  Widget _treeTile(String path, {double indent = 8, bool isUdoFile = false}) {
    final name = path.split(RegExp(r'[/\\]')).last;
    final isCurrent =
        c.patchPath != null &&
        EditorController.pathKey(path) ==
            EditorController.pathKey(c.patchPath!);
    return GestureDetector(
      onDoubleTap: () => _openProjectEntry(path),
      onSecondaryTapDown: (details) => _treeContextMenu(
        details.globalPosition,
        File(path),
        isUdoFile: isUdoFile,
      ),
      child: Container(
        color: isCurrent ? const Color(0xFFD6DEFF) : null,
        padding: EdgeInsets.only(left: indent, top: 3, bottom: 3, right: 4),
        child: Row(
          children: [
            Icon(
              name.endsWith('.ard')
                  ? Icons.account_tree_outlined
                  : name.endsWith('.arh')
                  ? Icons.help_outline
                  : Icons.description_outlined,
              size: 16,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                name,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: isCurrent ? FontWeight.bold : FontWeight.normal,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Left sidebar: Project Explorer / Layers tabs over the
  /// project tree and the current patch's layer list. The
  /// IndexedStack keeps both panes' state (tree expansion,
  /// layer scroll) across tab switches, as the Console /
  /// Serial Monitor tabs do.
  Widget _sidebarPane() {
    return SizedBox(
      width: app.explorerWidth,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            color: const Color(0xFFE8ECEC),
            child: Row(
              children: [
                for (final (index, label) in [
                  (0, 'Project Explorer'),
                  (1, 'Layers'),
                ])
                  Expanded(
                    child: Tooltip(
                      message: label,
                      child: InkWell(
                        onTap: () => app.sidebarTab = index,
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 5),
                          decoration: BoxDecoration(
                            color: app.sidebarTab == index
                                ? Colors.white
                                : const Color(0xFFE8ECEC),
                            border: Border(
                              top: BorderSide(
                                color: app.sidebarTab == index
                                    ? const Color(0xFF2046F0)
                                    : Colors.transparent,
                                width: 2,
                              ),
                            ),
                          ),
                          child: Text(
                            label,
                            textAlign: TextAlign.center,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: app.sidebarTab == index
                                  ? FontWeight.bold
                                  : FontWeight.normal,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: IndexedStack(
              index: app.sidebarTab,
              children: [
                _projectPane(),
                LayersPane(
                  controller: c,
                  onBeforeInteract: _commitInlineEditing,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _projectPane() {
    final project = c.project;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          color: const Color(0xFFE8ECEC),
          child: Text(
            project == null
                ? 'no active project.'
                : '${project.projectName}.arp',
            style: const TextStyle(fontWeight: FontWeight.bold),
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: project == null
              ? const SizedBox.shrink()
              : ListView(
                  children: [
                    for (final entity in _projectEntries())
                      if (entity is Directory)
                        ExpansionTile(
                          key: ValueKey<String>(entity.path),
                          dense: true,
                          tilePadding: const EdgeInsets.only(left: 8, right: 4),
                          title: GestureDetector(
                            onSecondaryTapDown: (details) => _treeContextMenu(
                              details.globalPosition,
                              entity,
                            ),
                            child: Text(
                              entity.path.split(RegExp(r'[/\\]')).last,
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                          children: [
                            for (final sub in _udoChildren(entity))
                              if (sub is File)
                                _treeTile(
                                  sub.path,
                                  indent: 28,
                                  isUdoFile: true,
                                ),
                          ],
                        )
                      else
                        _treeTile(entity.path),
                  ],
                ),
        ),
      ],
    );
  }
}
