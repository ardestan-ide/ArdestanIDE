/// Project-tree Rename / Duplicate rules, aligned with Java
/// `FileTreePanel` + `DuplicateFileDialog` / `DuplicateUDODirDialog`
/// (SPEC-DIVERGENCES-20261231 rows 1-2).
///
/// Java behaviour:
///  * Duplicate asks for the new name in a dialog; the candidate is
///    `<stem>_2`, `_3`, ... (first free). A UDO directory duplicate
///    creates a fresh `.aud` with the new class name and default
///    derived header/cpp/init/trigger/struct names, and copies the
///    cpp/header/help files with identifiers renamed
///    (`ARClassInfo.copyCppAndHeaderFiles` / `copyHelpFile`).
///  * Rename only accepts `.ard`/`.arh` files; directories are
///    refused with a message pointing at the UDO wizard. The new
///    name is validated (bare object name, or a matching valid
///    `.ard`/`.arh` filename; no separators, `..`, spaces or
///    uppercase).
library;

import 'dart:io';

import 'package:ardestan/ardestan.dart';

import 'udo_wizard.dart';

/// Java `ARNameVerifier.isValidArdFilename` / `isValidArhFilename`:
/// a valid object name plus the extension.
bool isValidArdFilename(String name) =>
    name.endsWith('.ard') &&
    isValidUdoClassName(name.substring(0, name.length - 4));

bool isValidArhFilename(String name) =>
    name.endsWith('.arh') &&
    isValidUdoClassName(name.substring(0, name.length - 4));

/// Java `FileTreePanel.validatedNewFilename`: accepts a bare object
/// name (the source extension is appended) or a full valid filename
/// of the same kind as [srcFilename]; anything else returns null.
String? validatedNewFilename(String input, String srcFilename) {
  final name = input.trim();
  final srcIsArd = isValidArdFilename(srcFilename);
  final srcIsArh = isValidArhFilename(srcFilename);
  if (isValidUdoClassName(name)) {
    if (srcIsArd) return '$name.ard';
    if (srcIsArh) return '$name.arh';
    return null;
  }
  if (srcIsArd && isValidArdFilename(name)) return name;
  if (srcIsArh && isValidArhFilename(name)) return name;
  return null;
}

/// Java `DuplicateFileDialog` candidate: `<stem>_2<ext>`, `_3`, ...
/// first name that does not exist in [parentPath]. For a UDO
/// directory, pass the class name with no extension; the candidate
/// is the bare new class name.
String duplicateCandidateName(
  String parentPath,
  String srcName, {
  required bool isDirectory,
}) {
  final dot = srcName.lastIndexOf('.');
  final stem = !isDirectory && dot > 0 ? srcName.substring(0, dot) : srcName;
  final ext = !isDirectory && dot > 0 ? srcName.substring(dot) : '';
  var idx = 2;
  while (true) {
    final candidate = '${stem}_$idx$ext';
    if (FileSystemEntity.typeSync('$parentPath/$candidate') ==
        FileSystemEntityType.notFound) {
      return candidate;
    }
    idx++;
  }
}

/// The fresh class info Java's UDO duplicate writes: same behaviour,
/// ports, args and symbols as [oldInfo], new class name and default
/// derived header/cpp/init/trigger/struct names.
ArClassInfo duplicatedUdoInfo(ArClassInfo oldInfo, String newClassName) {
  return ArClassInfo(
    className: newClassName,
    headerFilename: udoDefaultHeaderFilename(newClassName),
    cppFilename: udoDefaultCppFilename(newClassName),
    funcNameInit: udoDefaultInitFuncName(newClassName),
    funcNameTrigger: udoDefaultTriggerFuncName(newClassName),
    structName: udoDefaultStructName(newClassName),
    numOfInlets: oldInfo.numOfInlets,
    numOfOutlets: oldInfo.numOfOutlets,
    behaviorType: oldInfo.behaviorType,
    alwaysIncludeInBuild: oldInfo.alwaysIncludeInBuild,
    minArgNum: oldInfo.minArgNum,
    maxArgNum: oldInfo.maxArgNum,
    onlyLeftmostInletIsHot: oldInfo.onlyLeftmostInletIsHot,
    argTypes: List.of(oldInfo.argTypes),
    requiredSymbolIDs: List.of(oldInfo.requiredSymbolIDs),
    isUserDefined: true,
  );
}

/// Java `ARClassInfo.replaceInfo`: rename init/trigger/struct,
/// cpp/header filenames and the include guard in copied source.
/// Plain string replacement, longest names first so a filename
/// containing the struct name (or vice versa) is not half-renamed.
String replaceUdoInfoInSource(
  String source,
  ArClassInfo oldInfo,
  ArClassInfo newInfo,
) {
  final pairs = <(String?, String?)>[
    (oldInfo.funcNameInit, newInfo.funcNameInit),
    (oldInfo.funcNameTrigger, newInfo.funcNameTrigger),
    (oldInfo.structName, newInfo.structName),
    (oldInfo.cppFilenameWithoutPath, newInfo.cppFilenameWithoutPath),
    (oldInfo.headerFilenameWithoutPath, newInfo.headerFilenameWithoutPath),
    (udoDefName(oldInfo.className), udoDefName(newInfo.className)),
  ]..sort((a, b) => (b.$1?.length ?? 0).compareTo(a.$1?.length ?? 0));
  var result = source;
  for (final (from, to) in pairs) {
    if (from == null || from.isEmpty || to == null || from == to) continue;
    result = result.replaceAll(from, to);
  }
  return result;
}

/// Duplicates the UDO directory [srcDir] as [newClassName] under
/// [parentPath], Java-style: fresh `.aud`, cpp/header copied with
/// identifiers renamed, help patch copied with the object name in
/// box texts and comments renamed. Rolls back the new directory on
/// failure. Throws [ArdestanUserInputException] with a user-facing
/// message for the cases Java reports in a dialog (no/multiple
/// `.aud`, target exists).
Future<Directory> duplicateUdoDirectory(
  Directory srcDir,
  String parentPath,
  String newClassName,
) async {
  final audFiles = <File>[];
  await for (final entity in srcDir.list()) {
    if (entity is File && entity.path.endsWith('.aud')) audFiles.add(entity);
  }
  if (audFiles.isEmpty) {
    throw const ArdestanUserInputException(
      'No definition (.aud) file was found in the user-defined '
      'object directory. Duplication failed.',
    );
  }
  if (audFiles.length > 1) {
    throw const ArdestanUserInputException(
      'Found multiple .aud files in the user-defined object '
      'directory. Duplication failed.',
    );
  }
  final oldInfo = await ArClassInfo.loadUserDefinedFile(audFiles.single.path);
  final newInfo = duplicatedUdoInfo(oldInfo, newClassName);
  final dupDir = Directory('$parentPath/$newClassName');
  if (await dupDir.exists()) {
    throw ArdestanUserInputException(
      'The directory: $newClassName already exists. '
      'Use a different name.',
    );
  }
  await dupDir.create();
  try {
    await File(
      '${dupDir.path}/$newClassName.aud',
    ).writeAsString(encodeJsonLikeGson(newInfo.toJson()));
    for (final (oldName, newName) in [
      (oldInfo.cppFilenameWithoutPath, newInfo.cppFilenameWithoutPath),
      (oldInfo.headerFilenameWithoutPath, newInfo.headerFilenameWithoutPath),
    ]) {
      if (oldName == null || newName == null) continue;
      final src = File('${srcDir.path}/$oldName');
      if (!await src.exists()) continue;
      final renamed = replaceUdoInfoInSource(
        await src.readAsString(),
        oldInfo,
        newInfo,
      );
      await File('${dupDir.path}/$newName').writeAsString(renamed);
    }
    final help = File('${srcDir.path}/${oldInfo.className}.arh');
    if (await help.exists()) {
      final program = await ArProgram.loadFile(help.path);
      for (final instance in program.instances) {
        final parts = instance.boxText.split(' ');
        if (parts.isNotEmpty && parts.first == oldInfo.className) {
          parts[0] = newClassName;
          instance.boxText = parts.join(' ');
          if (instance.className == oldInfo.className) {
            instance.className = newClassName;
          }
        }
      }
      for (final comment in program.comments) {
        comment.comment = comment.comment.replaceAll(
          oldInfo.className,
          newClassName,
        );
      }
      await program.saveFile('${dupDir.path}/$newClassName.arh');
    }
  } catch (_) {
    // Roll back the directory created for the duplicate (Java L3).
    try {
      await dupDir.delete(recursive: true);
    } on FileSystemException {
      // Best effort; the original error is the one to report.
    }
    rethrow;
  }
  return dupDir;
}
