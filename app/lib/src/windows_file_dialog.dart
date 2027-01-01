import 'dart:ffi';
import 'dart:io';

import 'package:ardestan/ardestan.dart';
import 'package:ffi/ffi.dart';

/// Native Windows common file dialogs via comdlg32, no plugin
/// (plugins would require Developer Mode symlink support).

final class _OpenFileName extends Struct {
  @Uint32()
  external int lStructSize;
  external Pointer<Void> hwndOwner;
  external Pointer<Void> hInstance;
  external Pointer<Utf16> lpstrFilter;
  external Pointer<Utf16> lpstrCustomFilter;
  @Uint32()
  external int nMaxCustFilter;
  @Uint32()
  external int nFilterIndex;
  external Pointer<Utf16> lpstrFile;
  @Uint32()
  external int nMaxFile;
  external Pointer<Utf16> lpstrFileTitle;
  @Uint32()
  external int nMaxFileTitle;
  external Pointer<Utf16> lpstrInitialDir;
  external Pointer<Utf16> lpstrTitle;
  @Uint32()
  external int flags;
  @Uint16()
  external int nFileOffset;
  @Uint16()
  external int nFileExtension;
  external Pointer<Utf16> lpstrDefExt;
  @IntPtr()
  external int lCustData;
  external Pointer<Void> lpfnHook;
  external Pointer<Utf16> lpTemplateName;
  external Pointer<Void> pvReserved;
  @Uint32()
  external int dwReserved;
  @Uint32()
  external int flagsEx;
}

typedef _GetFileNameNative = Int32 Function(Pointer<_OpenFileName>);
typedef _GetFileNameDart = int Function(Pointer<_OpenFileName>);

/// A native dialog failed (as opposed to the user cancelling).
class WindowsFileDialogException implements Exception {
  const WindowsFileDialogException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The foreground window as dialog owner (S6), so the common
/// dialog is modal to the app window instead of unowned.
Pointer<Void> _ownerWindow() {
  try {
    final user32 = DynamicLibrary.open('user32.dll');
    final getForeground = user32
        .lookupFunction<Pointer<Void> Function(), Pointer<Void> Function()>(
          'GetForegroundWindow',
        );
    return getForeground();
  } catch (_) {
    return nullptr;
  }
}

int _commDlgExtendedError() {
  try {
    final comdlg = DynamicLibrary.open('comdlg32.dll');
    final fn = comdlg.lookupFunction<Uint32 Function(), int Function()>(
      'CommDlgExtendedError',
    );
    return fn();
  } catch (_) {
    return 0;
  }
}

Pointer<Utf16> _filterString(String label, List<String> extensions) {
  final parts = <String>[];
  if (extensions.isNotEmpty) {
    final pattern = extensions.map((e) => '*.$e').join(';');
    parts.addAll(['$label ($pattern)', pattern]);
  }
  parts.addAll(['All files (*.*)', '*.*']);
  final units = <int>[];
  for (final part in parts) {
    units.addAll(part.codeUnits);
    units.add(0);
  }
  units.add(0);
  final ptr = calloc<Uint16>(units.length);
  for (var i = 0; i < units.length; i++) {
    ptr[i] = units[i];
  }
  return ptr.cast<Utf16>();
}

String? _show({
  required bool save,
  required String title,
  required String label,
  required List<String> extensions,
  String? initialDirectory,
  String? suggestedName,
}) {
  final comdlg = DynamicLibrary.open('comdlg32.dll');
  final fn = comdlg.lookupFunction<_GetFileNameNative, _GetFileNameDart>(
    save ? 'GetSaveFileNameW' : 'GetOpenFileNameW',
  );
  const bufferSize = 32768;
  final ofn = calloc<_OpenFileName>();
  final fileBuffer = calloc<Uint16>(bufferSize);
  final filter = _filterString(label, extensions);
  final titlePtr = title.toNativeUtf16();
  final dirPtr = initialDirectory?.toNativeUtf16();
  final defExtPtr = extensions.isEmpty
      ? null
      : extensions.first.toNativeUtf16();
  try {
    if (suggestedName != null && suggestedName.isNotEmpty) {
      final units = suggestedName.codeUnits;
      for (var i = 0; i < units.length && i < bufferSize - 1; i++) {
        fileBuffer[i] = units[i];
      }
    }
    ofn.ref
      ..hwndOwner = _ownerWindow()
      ..lStructSize = sizeOf<_OpenFileName>()
      ..lpstrFilter = filter
      ..nFilterIndex = 1
      ..lpstrFile = fileBuffer.cast<Utf16>()
      ..nMaxFile = bufferSize
      ..lpstrInitialDir = dirPtr ?? nullptr
      ..lpstrTitle = titlePtr
      ..lpstrDefExt = defExtPtr ?? nullptr
      // OFN_NOCHANGEDIR | OFN_PATHMUSTEXIST |
      // open: OFN_FILEMUSTEXIST, save: OFN_OVERWRITEPROMPT
      ..flags = 0x00000008 | 0x00000800 | (save ? 0x00000002 : 0x00001000);
    final ok = fn(ofn);
    if (ok == 0) {
      // Distinguish cancel (extended error 0) from failure
      // (M17/S6), e.g. a bad initial directory.
      final error = _commDlgExtendedError();
      if (error != 0) {
        throw WindowsFileDialogException(
          'common dialog error 0x${error.toRadixString(16)}',
        );
      }
      return null;
    }
    return fileBuffer.cast<Utf16>().toDartString();
  } finally {
    calloc.free(ofn);
    calloc.free(fileBuffer);
    calloc.free(filter);
    calloc.free(titlePtr);
    if (dirPtr != null) calloc.free(dirPtr);
    if (defExtPtr != null) calloc.free(defExtPtr);
  }
}

String? windowsOpenFileDialog({
  required String title,
  required String label,
  List<String> extensions = const [],
  String? initialDirectory,
}) => _show(
  save: false,
  title: title,
  label: label,
  extensions: extensions,
  initialDirectory: initialDirectory,
);

String? windowsSaveFileDialog({
  required String title,
  required String label,
  List<String> extensions = const [],
  String? initialDirectory,
  String? suggestedName,
}) => _show(
  save: true,
  title: title,
  label: label,
  extensions: extensions,
  initialDirectory: initialDirectory,
  suggestedName: suggestedName,
);

final class _Guid extends Struct {
  @Uint32()
  external int data1;
  @Uint16()
  external int data2;
  @Uint16()
  external int data3;
  @Array(8)
  external Array<Uint8> data4;
}

/// The user's Documents folder via SHGetKnownFolderPath
/// (FOLDERID_Documents), honouring OneDrive redirection.
/// Falls back to %USERPROFILE%\Documents.
String? windowsDocumentsDirectory() {
  try {
    final shell32 = DynamicLibrary.open('shell32.dll');
    final ole32 = DynamicLibrary.open('ole32.dll');
    final getKnown = shell32
        .lookupFunction<
          Int32 Function(
            Pointer<_Guid>,
            Uint32,
            Pointer<Void>,
            Pointer<Pointer<Utf16>>,
          ),
          int Function(
            Pointer<_Guid>,
            int,
            Pointer<Void>,
            Pointer<Pointer<Utf16>>,
          )
        >('SHGetKnownFolderPath');
    final coTaskMemFree = ole32
        .lookupFunction<
          Void Function(Pointer<Void>),
          void Function(Pointer<Void>)
        >('CoTaskMemFree');
    final guid = calloc<_Guid>();
    final out = calloc<Pointer<Utf16>>();
    try {
      // {FDD39AD0-238F-46AF-ADB4-6C854F69C04D}
      guid.ref
        ..data1 = 0xFDD39AD0
        ..data2 = 0x238F
        ..data3 = 0x46AF;
      const tail = [0xAD, 0xB4, 0x6C, 0x85, 0x4F, 0x69, 0xC0, 0x4D];
      for (var i = 0; i < 8; i++) {
        guid.ref.data4[i] = tail[i];
      }
      if (getKnown(guid, 0, nullptr, out) == 0 && out.value != nullptr) {
        final path = out.value.toDartString();
        coTaskMemFree(out.value.cast<Void>());
        if (path.isNotEmpty) return path;
      }
    } finally {
      calloc.free(guid);
      calloc.free(out);
    }
  } catch (e) {
    // Allowed fallback (ERROR-HANDLING.md): fall through to the
    // environment-based path, with a console note.
    stderr.writeln(
      'warning: ${describeError(e, action: 'Could not query the Windows Documents folder, using the environment-based path instead')}',
    );
  }
  return null;
}

final class _BrowseInfo extends Struct {
  external Pointer<Void> hwndOwner;
  external Pointer<Void> pidlRoot;
  external Pointer<Utf16> pszDisplayName;
  external Pointer<Utf16> lpszTitle;
  @Uint32()
  external int ulFlags;
  external Pointer<Void> lpfn;
  @IntPtr()
  external int lParam;
  @Int32()
  external int iImage;
}

String? windowsDirectoryDialog({
  required String title,
  String? initialDirectory,
}) {
  final shell32 = DynamicLibrary.open('shell32.dll');
  final ole32 = DynamicLibrary.open('ole32.dll');
  final browse = shell32
      .lookupFunction<
        Pointer<Void> Function(Pointer<_BrowseInfo>),
        Pointer<Void> Function(Pointer<_BrowseInfo>)
      >('SHBrowseForFolderW');
  // SHGetPathFromIDListEx takes an explicit buffer size, so a
  // >MAX_PATH folder path returns instead of failing (S6);
  // SHGetPathFromIDListW is MAX_PATH-bound. Fall back to the
  // old entry point only if Ex is unavailable.
  int Function(Pointer<Void>, Pointer<Utf16>, int, int)? getPathEx;
  try {
    getPathEx = shell32
        .lookupFunction<
          Int32 Function(Pointer<Void>, Pointer<Utf16>, Uint32, Uint32),
          int Function(Pointer<Void>, Pointer<Utf16>, int, int)
        >('SHGetPathFromIDListEx');
  } catch (_) {
    getPathEx = null;
  }
  final getPath = shell32
      .lookupFunction<
        Int32 Function(Pointer<Void>, Pointer<Utf16>),
        int Function(Pointer<Void>, Pointer<Utf16>)
      >('SHGetPathFromIDListW');
  final coTaskMemFree = ole32
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('CoTaskMemFree');
  final info = calloc<_BrowseInfo>();
  final displayName = calloc<Uint16>(260);
  final titlePtr = title.toNativeUtf16();
  final initialPtr = initialDirectory?.toNativeUtf16();
  // BFFM_INITIALIZED callback selects the initial folder:
  // SendMessageW(hwnd, BFFM_SETSELECTIONW=WM_USER+103, TRUE, path).
  NativeCallable<IntPtr Function(Pointer<Void>, Uint32, IntPtr, IntPtr)>?
  callback;
  if (initialPtr != null) {
    final user32 = DynamicLibrary.open('user32.dll');
    final sendMessage = user32
        .lookupFunction<
          IntPtr Function(Pointer<Void>, Uint32, IntPtr, IntPtr),
          int Function(Pointer<Void>, int, int, int)
        >('SendMessageW');
    callback =
        NativeCallable<
          IntPtr Function(Pointer<Void>, Uint32, IntPtr, IntPtr)
        >.isolateLocal((Pointer<Void> hwnd, int msg, int wParam, int lParam) {
          if (msg == 1) {
            // BFFM_INITIALIZED
            sendMessage(hwnd, 0x0400 + 103, 1, initialPtr.address);
          }
          return 0;
        }, exceptionalReturn: 0);
  }
  try {
    info.ref
      ..hwndOwner = _ownerWindow()
      ..pszDisplayName = displayName.cast<Utf16>()
      ..lpszTitle = titlePtr
      ..lpfn = callback?.nativeFunction.cast<Void>() ?? nullptr
      // BIF_RETURNONLYFSDIRS | BIF_NEWDIALOGSTYLE
      ..ulFlags = 0x00000001 | 0x00000040;
    final pidl = browse(info);
    if (pidl == nullptr) return null;
    const pathBufferSize = 32768;
    final pathBuffer = calloc<Uint16>(pathBufferSize);
    try {
      final ok = getPathEx != null
          ? getPathEx(pidl, pathBuffer.cast<Utf16>(), pathBufferSize, 0)
          : getPath(pidl, pathBuffer.cast<Utf16>());
      if (ok == 0) {
        throw const WindowsFileDialogException(
          'the selected folder path could not be returned',
        );
      }
      return pathBuffer.cast<Utf16>().toDartString();
    } finally {
      calloc.free(pathBuffer);
      coTaskMemFree(pidl);
    }
  } finally {
    callback?.close();
    if (initialPtr != null) calloc.free(initialPtr);
    calloc.free(info);
    calloc.free(displayName);
    calloc.free(titlePtr);
  }
}
