import 'dart:io';

import 'package:flutter/material.dart';

import 'app_settings.dart';
import 'common_dialogs.dart';
import 'windows_file_dialog.dart';

enum PathDialogKind { openFile, saveFile, directory }

String _basename(String path) =>
    path.split(RegExp(r'[/\\]')).where((e) => e.isNotEmpty).lastOrNull ?? '';

/// Parent folder of [path] (M17: `C:\file.ard` -> `C:\`,
/// `/file.ard` -> `/`, bare `file.ard` -> '').
String parentFolderOf(String path) {
  var trimmed = path;
  while (trimmed.length > 1 &&
      (trimmed.endsWith('/') || trimmed.endsWith('\\'))) {
    trimmed = trimmed.substring(0, trimmed.length - 1);
  }
  final idx = trimmed.lastIndexOf(RegExp(r'[/\\]'));
  if (idx < 0) return '';
  if (idx == 0) return trimmed.substring(0, 1); // root '/'
  final parent = trimmed.substring(0, idx);
  // Drive root: 'C:' is drive-relative; the folder is 'C:\'.
  if (RegExp(r'^[A-Za-z]:$').hasMatch(parent)) return '$parent\\';
  return parent;
}

String _parentFolder(String path) => parentFolderOf(path);

/// The user's Documents folder (first dialog ever).
String? _documentsFolder() {
  if (Platform.isWindows) {
    final known = windowsDocumentsDirectory();
    if (known != null && Directory(known).existsSync()) return known;
    final profile = Platform.environment['USERPROFILE'];
    if (profile != null) {
      final docs = '$profile\\Documents';
      if (Directory(docs).existsSync()) return docs;
    }
    return null;
  }
  final home = Platform.environment['HOME'];
  if (home != null) {
    final docs = '$home/Documents';
    if (Directory(docs).existsSync()) return docs;
    return home;
  }
  return null;
}

/// Initial folder for a dialog (M17): the folder of the
/// caller-supplied [initial] path when it exists (Save As starts
/// in the project folder), else the last folder used in any
/// dialog (persisted), else Documents the very first time.
String? _dialogInitialFolder(String initial, PathDialogKind kind) {
  if (initial.isNotEmpty) {
    final candidate = kind == PathDialogKind.directory
        ? initial
        : _parentFolder(initial);
    if (candidate.isNotEmpty && Directory(candidate).existsSync()) {
      return candidate;
    }
    if (Directory(initial).existsSync()) return initial;
  }
  return AppSettings.instance.lastDialogFolder ?? _documentsFolder();
}

void _rememberDialogFolder(String? chosenPath, PathDialogKind kind) {
  if (chosenPath == null || chosenPath.isEmpty) return;
  final folder = kind == PathDialogKind.directory
      ? chosenPath
      : _parentFolder(chosenPath);
  if (folder.isNotEmpty && Directory(folder).existsSync()) {
    AppSettings.instance.lastDialogFolder = folder;
  }
}

/// Native OS file dialog (Explorer style on Windows via comdlg32).
/// On other platforms it falls back to a path text entry.
/// Returns the chosen path, or null when cancelled.
Future<String?> showPathDialog(
  BuildContext context, {
  required String title,
  required String label,
  String initial = '',
  String? hint,
  String confirmLabel = 'Open',
  PathDialogKind kind = PathDialogKind.openFile,
  List<String> extensions = const <String>[],
}) async {
  if (!Platform.isWindows) {
    // Text-entry fallback (M17): no trimming (spaces in folder
    // names survive), the folder is remembered, and a missing
    // open target is reported instead of failing downstream.
    final result = await showTextDialog(
      context,
      title: title,
      label: label,
      initial: initial,
      hint: hint,
      confirmLabel: confirmLabel,
      trimInput: false,
    );
    if (result == null || result.isEmpty) return result;
    if (kind == PathDialogKind.openFile && !File(result).existsSync()) {
      if (context.mounted) {
        await showConfirmDialog(
          context,
          title: title,
          message: 'The file does not exist: $result',
          confirmLabel: 'OK',
        );
      }
      return null;
    }
    _rememberDialogFolder(result, kind);
    return result;
  }
  final dir = _dialogInitialFolder(initial, kind);
  String? result;
  try {
    switch (kind) {
      case PathDialogKind.openFile:
        result = windowsOpenFileDialog(
          title: title,
          label: label,
          extensions: extensions,
          initialDirectory: dir,
        );
      case PathDialogKind.saveFile:
        var path = windowsSaveFileDialog(
          title: title,
          label: label,
          extensions: extensions,
          initialDirectory: dir,
          suggestedName: _basename(initial),
        );
        if (path != null &&
            extensions.isNotEmpty &&
            !extensions.any((e) => path!.toLowerCase().endsWith('.$e'))) {
          path = '$path.${extensions.first}';
          // The native overwrite prompt ran on the un-appended
          // name (M17): confirm before overwriting the
          // extension-appended file.
          if (File(path).existsSync() && context.mounted) {
            final ok = await showConfirmDialog(
              context,
              title: title,
              message: '$path already exists. Overwrite it?',
              confirmLabel: 'Overwrite',
            );
            if (!ok) return null;
          }
        }
        result = path;
      case PathDialogKind.directory:
        result = windowsDirectoryDialog(title: title, initialDirectory: dir);
    }
  } on WindowsFileDialogException catch (e) {
    // A dialog error is not a cancel (M17/S6).
    if (context.mounted) {
      await showConfirmDialog(
        context,
        title: title,
        message: 'The file dialog failed: ${e.message}',
        confirmLabel: 'OK',
      );
    }
    return null;
  }
  _rememberDialogFolder(result, kind);
  return result;
}
