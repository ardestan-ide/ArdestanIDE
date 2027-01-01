import 'dart:io';

import 'package:ardestan/ardestan.dart';

Future<void> main(List<String> args) async {
  if (args.isEmpty) {
    _usage();
    exitCode = 64;
    return;
  }
  final cmd = args[0];
  final rest = args.sublist(1);
  // Exact arity per command: a missing argument used to die
  // with a cryptic range error and extra arguments were silently
  // ignored (audit L3). Usage errors exit 64.
  const arity = {
    'info': 1,
    'validate': 1,
    'generate': 2,
    'pdf': 2,
    'objects': 0,
    'help': 0,
    '--help': 0,
    '-h': 0,
  };
  final expected = arity[cmd];
  if (expected != null && rest.length != expected) {
    stderr.writeln('Command "$cmd" takes $expected argument(s), '
        'got ${rest.length}.');
    _usage(stderr);
    exitCode = 64;
    return;
  }
  try {
    switch (cmd) {
      case 'info':
        await _info(rest);
      case 'validate':
        await _validate(rest);
      case 'generate':
        await _generate(rest);
      case 'pdf':
        await _pdf(rest);
      case 'objects':
        await _objects(rest);
      case 'help':
      case '--help':
      case '-h':
        _usage();
      default:
        stderr.writeln('Unknown command: $cmd');
        _usage(stderr);
        exitCode = 64;
    }
  } catch (e, st) {
    // Policy format on stderr, exit code 1 (64 is usage above).
    // A stack trace goes to stderr (the console/log) only, and
    // only for a programming bug (ERROR-HANDLING.md).
    stderr.writeln('Error: ${describeError(e)}');
    if (categorizeError(e) == ArdestanErrorCategory.programmingBug) {
      stderr.writeln(st);
    }
    exitCode = 1;
  }
}

void _usage([StringSink? sink]) {
  (sink ?? stdout).writeln('''
Ardestan (Dart port) CLI
Usage: ardestan <command> [options]

Commands:
  info <patch.ard>                  Show patch summary
  validate <patch.ard>              Validate objects and connections against
                                    the default class database (project
                                    subpatch/UDO classes report as unknown)
  generate <patch.ard> <outDir>     Generate Arduino sketch into outDir
  pdf <patch.ard> <out.pdf>         Export patch as vector PDF
  objects                           List all object classes
''');
}

String _assetsDir() {
  // Script-relative first: a stray assets/ directory in the
  // current directory must not shadow the bundled one (audit S6).
  final candidates = [
    '${File(Platform.script.toFilePath()).parent.parent.path}/assets',
    'assets',
  ];
  for (final c in candidates) {
    if (Directory(c).existsSync()) return c;
  }
  return 'assets';
}

Future<ArClassDatabase> _db() =>
    ArClassDatabase.loadDefault(assetsDir: _assetsDir());

Future<void> _info(List<String> args) async {
  final program = await ArProgram.loadFile(args[0]);
  stdout.writeln('instances: ${program.instances.length}');
  for (final i in program.instances) {
    stdout.writeln(
        '  ${i.instanceName}: ${i.boxText} (${i.numOfInlets} in, ${i.numOfOutlets} out)${i.valid ? '' : ' [invalid]'}');
  }
  stdout.writeln('connections: ${program.connections.length}');
  for (final c in program.connections) {
    stdout.writeln('  ${c.src}:${c.outletNo} -> ${c.dest}:${c.inletNo}');
  }
  stdout.writeln('comments: ${program.comments.length}');
  stdout.writeln('images: ${program.images.length}');
  for (final image in program.images) {
    final data = program.imageData[image.data];
    stdout.writeln('  ${image.id}: ${image.data} '
        '(${data?.mime ?? 'missing data'}) at (${image.x}, ${image.y}) '
        '${image.w}x${image.h}');
  }
  stdout.writeln('buttons: ${program.buttons.length}');
  for (final button in program.buttons) {
    final data = program.attachmentData[button.data];
    stdout.writeln('  ${button.id}: "${button.label}" '
        '(${button.kind}, ${data?.mime ?? 'missing data'}, '
        '${button.fileName}) at (${button.x}, ${button.y}) '
        '${button.w}x${button.h}');
  }
}

Future<void> _validate(List<String> args) async {
  final db = await _db();
  final program = await ArProgram.loadFile(args[0]);
  final problems = validateProgram(program, db);
  for (final problem in problems) {
    stdout.writeln(problem);
  }
  stdout.writeln(problems.isEmpty ? 'OK' : '${problems.length} problem(s)');
  if (problems.isNotEmpty) exitCode = 1;
}

Future<void> _generate(List<String> args) async {
  final db = await _db();
  final program = await ArProgram.loadFile(args[0]);
  // Basename on either path separator, extension stripped
  // case-insensitively: METRO.ARD used to generate METRO.ARD.ino,
  // and a Windows backslash path kept its directory (audit L3).
  final sketchName = args[0]
      .split(RegExp(r'[/\\]'))
      .last
      .replaceAll(RegExp(r'\.(ard|arh)$', caseSensitive: false), '');
  final gen = ArduinoSourceCodeGenerator(
      classDb: db, assetsDir: '${_assetsDir()}/arduino');
  await gen.generateToDirectory(program, args[1], sketchName: sketchName);
  stdout.writeln('Generated sketch "$sketchName" in ${args[1]}');
}

Future<void> _pdf(List<String> args) async {
  final program = await ArProgram.loadFile(args[0]);
  // Canonical PDF title is the patch file name (audit C11), as
  // in Java's PatchPdfGenerator main, not the output file name.
  await PatchPdfGenerator.writePdf(program, args[1],
      title: args[0].split(RegExp(r'[/\\]')).last);
  stdout.writeln('Wrote ${args[1]}');
}

Future<void> _objects(List<String> args) async {
  final db = await _db();
  for (final name in db.classNames) {
    stdout.writeln('$name');
  }
  stdout.writeln('${db.classNames.length} objects');
}
