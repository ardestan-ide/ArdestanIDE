// Atomic saves for settings (.arp) and text files, via the shared
// helper also used by patch save: temp sibling + rename, failure
// keeps the previous file and leaves no temp behind.
import 'dart:io';

import 'package:test/test.dart';

import '../lib/src/atomic_file.dart';
import '../lib/src/errors.dart';
import '../lib/src/project.dart';

void main() {
  late Directory dir;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('ardestan_atomic');
  });
  tearDown(() => dir.delete(recursive: true));

  List<FileSystemEntity> leftovers() =>
      dir.listSync().where((e) => e.path.contains('.tmp-')).toList();

  group('writeFileAtomically', () {
    test('creates and overwrites, leaving no temp file', () async {
      final path = '${dir.path}/note.txt';
      await writeFileAtomically(path, 'first');
      expect(await File(path).readAsString(), 'first');
      await writeFileAtomically(path, 'second 日本語');
      expect(await File(path).readAsString(), 'second 日本語');
      expect(leftovers(), isEmpty);
    });

    test('failure keeps the previous target and cleans up', () async {
      // Target is a directory: the rename must fail, the directory
      // must survive, and the temp file must be removed.
      final path = '${dir.path}/note.txt';
      await Directory(path).create();
      await expectLater(writeFileAtomically(path, 'x'), throwsA(anything));
      expect(await Directory(path).exists(), isTrue);
      expect(leftovers(), isEmpty);
    });

    test('concurrent saves of one path do not interleave', () async {
      final path = '${dir.path}/note.txt';
      await Future.wait([
        for (var i = 0; i < 8; i++) writeFileAtomically(path, 'value $i'),
      ]);
      expect(await File(path).readAsString(), matches(RegExp(r'^value \d$')));
      expect(leftovers(), isEmpty);
    });
  });

  group('writeFileAtomicallySync', () {
    test('creates and overwrites, leaving no temp file', () {
      final path = '${dir.path}/settings.json';
      writeFileAtomicallySync(path, '{"a":1}');
      writeFileAtomicallySync(path, '{"a":2}');
      expect(File(path).readAsStringSync(), '{"a":2}');
      expect(leftovers(), isEmpty);
    });

    test('failure keeps the previous target and cleans up', () {
      final path = '${dir.path}/settings.json';
      Directory(path).createSync();
      expect(() => writeFileAtomicallySync(path, 'x'), throwsA(anything));
      expect(Directory(path).existsSync(), isTrue);
      expect(leftovers(), isEmpty);
    });
  });

  group('ArProject.save (.arp settings)', () {
    test('writes atomically and leaves no temp file', () async {
      final projectDir = Directory('${dir.path}/Project01');
      await projectDir.create();
      final project = ArProject(dir: projectDir);
      await project.save();
      final arp = File('${projectDir.path}/Project01.arp');
      expect(await arp.exists(), isTrue);
      await project.save();
      expect(
          projectDir.listSync().where((e) => e.path.contains('.tmp-')).toList(),
          isEmpty);
    });

    test('failed save keeps the previous file, no temp left', () async {
      final projectDir = Directory('${dir.path}/Project01');
      await projectDir.create();
      // A directory where the .arp belongs: save must fail without
      // destroying it or leaving a temp file.
      await Directory('${projectDir.path}/Project01.arp').create();
      final project = ArProject(dir: projectDir);
      await expectLater(project.save(), throwsA(isA<ArdestanException>()));
      expect(
          await Directory('${projectDir.path}/Project01.arp').exists(), isTrue);
      expect(
          projectDir.listSync().where((e) => e.path.contains('.tmp-')).toList(),
          isEmpty);
    });
  });
}
