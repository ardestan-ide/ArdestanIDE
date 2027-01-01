import 'dart:io';

/// "Open in Explorer / Finder" support: reveal a file (selected,
/// where the OS allows it) or open a folder in the OS file
/// manager. Command construction is pure and unit-tested; the
/// actual launch is a detached process so the IDE never waits
/// on Explorer/Finder (explorer.exe even exits non-zero on
/// success, so its exit code must not be treated as failure).

/// Display name of the OS file manager for menu labels.
String fileManagerName([String? operatingSystem]) {
  switch (operatingSystem ?? Platform.operatingSystem) {
    case 'windows':
      return 'Explorer';
    case 'macos':
      return 'Finder';
    default:
      return 'File Manager';
  }
}

/// Menu label, e.g. "Open Project Folder in Explorer".
String openProjectFolderLabel([String? operatingSystem]) =>
    'Open Project Folder in ${fileManagerName(operatingSystem)}';

/// Menu label for revealing one file/folder from the tree.
String openInFileManagerLabel([String? operatingSystem]) =>
    'Open in ${fileManagerName(operatingSystem)}';

/// The command that reveals [path] in the file manager.
///
/// - Windows: `explorer.exe /select,<file>` selects the file;
///   a folder is opened directly.
/// - macOS: `open -R <file>` reveals and selects it in Finder;
///   a folder is opened directly.
/// - Linux/other: `xdg-open` cannot select a file portably, so
///   the containing folder is opened for a file.
({String executable, List<String> arguments}) fileManagerCommand(
  String path, {
  required bool isDirectory,
  String? operatingSystem,
}) {
  switch (operatingSystem ?? Platform.operatingSystem) {
    case 'windows':
      return (
        executable: 'explorer.exe',
        arguments: isDirectory ? [path] : ['/select,$path'],
      );
    case 'macos':
      return (
        executable: 'open',
        arguments: isDirectory ? [path] : ['-R', path],
      );
    default:
      return (
        executable: 'xdg-open',
        arguments: [isDirectory ? path : File(path).parent.path],
      );
  }
}

/// Reveal [path] in the OS file manager. Throws
/// [FileSystemException] if the target does not exist and
/// [ProcessException] if the file manager cannot be started;
/// callers report via describeError (ERROR-HANDLING.md:
/// user error / external tool, dialog + console).
Future<void> openInFileManager(String path) async {
  final type = await FileSystemEntity.type(path);
  if (type == FileSystemEntityType.notFound) {
    throw FileSystemException('the file or folder does not exist', path);
  }
  final command = fileManagerCommand(
    path,
    isDirectory: type == FileSystemEntityType.directory,
  );
  await Process.start(
    command.executable,
    command.arguments,
    mode: ProcessStartMode.detached,
  );
}
