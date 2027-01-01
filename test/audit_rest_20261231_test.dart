// Regression tests for the 2026-12-31 rest-of-Ardestan audit
// (framework/generator/editor core, after the object audit):
// generated-sketch struct alignment, subpatch-expansion
// connection budget, empty-argument classification, Java double
// spelling of the smallest subnormals, atomic patch save.
import 'dart:io';

import 'package:test/test.dart';

import '../lib/src/class_database.dart';
import '../lib/src/generator.dart';
import '../lib/src/model.dart';
import '../lib/src/subpatch_expansion.dart' as expansion;

ArInstance inst(String name, String className,
        {List<String> argValues = const [], int inlets = 1, int outlets = 1}) =>
    ArInstance(
      instanceName: name,
      className: className,
      args: [
        for (final v in argValues) ArArg(ArgType.getArgumentTypeString(v), v)
      ],
      numOfInlets: inlets,
      numOfOutlets: outlets,
      boxText: [className, ...argValues].join(' '),
    );

void main() {
  group('generated sketch struct alignment', () {
    test('allocations are aligned and padding is budgeted', () async {
      final db = await ArClassDatabase.loadDefault();
      final gen =
          ArduinoSourceCodeGenerator(classDb: db, assetsDir: 'assets/arduino');
      // ain's struct is 1 byte; map's holds int32_t fields.
      // Carved back-to-back, map used to land at offset 1.
      final program = ArProgram(
        instances: [
          inst('ain_0', 'ain', argValues: ['0']),
          inst('map_0', 'map', argValues: ['0', '1023', '0', '255']),
          inst('dout_0', 'dout', argValues: ['13'], outlets: 0),
        ],
        connections: [
          ArConnection('ain_0', 0, 'map_0', 0),
          ArConnection('map_0', 0, 'dout_0', 0),
        ],
      );
      final ino = (await gen.generate(program, sketchName: 'align'))
          .files['align.ino']!;
      expect(ino, contains('sizeof(ARObjAin) * 1 +'));
      expect(ino, contains('sizeof(ARObjMap) * 1 +'));
      expect(ino, contains('sizeof(ARObjDout) * 1 +'));
      // 7 padding bytes budgeted per struct object (3 here).
      expect(ino, contains('    7 * 3;'));
      // Every struct object aligns p_alloc before init.
      expect(
          'p_alloc = (uint8_t *)(((uintptr_t)p_alloc + 7) & ~(uintptr_t)7);'
              .allMatches(ino)
              .length,
          3);
    });
  });

  group('subpatch expansion connection budget', () {
    test('same-numbered inlet/outlet cross product is capped', () {
      ArInstance io(String name, String cls) =>
          inst(name, cls, argValues: ['0']);
      final subA = ArProgram(instances: [
        for (var i = 0; i < 200; i++) io('outlet_$i', 'outlet'),
      ]);
      final subB = ArProgram(instances: [
        for (var i = 0; i < 200; i++) io('inlet_$i', 'inlet'),
      ]);
      final root = ArProgram(
        instances: [inst('a_0', 'suba'), inst('b_0', 'subb')],
        connections: [ArConnection('a_0', 0, 'b_0', 0)],
      );
      // 200 x 200 = 40000 connections from 400 boxes: over the
      // expansion budget, rejected before materialising them.
      expect(
          () => expansion.expandProgram(root, {'suba': subA, 'subb': subB}),
          throwsA(predicate(
              (Object? e) => e.toString().contains('too many connections'))));
    });

    test('ordinary expansion still works', () {
      final sub = ArProgram(
        instances: [io2('inlet_0', 'inlet'), io2('outlet_0', 'outlet')],
        connections: [ArConnection('inlet_0', 0, 'outlet_0', 0)],
      );
      final root = ArProgram(
        instances: [inst('s_0', 'sub'), inst('t_0', 'toggle')],
        connections: [ArConnection('s_0', 0, 't_0', 0)],
      );
      final expanded = expansion.expandProgram(root, {'sub': sub});
      expect(expanded.boxes, hasLength(3));
      expect(expanded.connections, hasLength(2));
    });
  });

  group('argument classification', () {
    test('empty argument is INVALID, not SYM_ID', () {
      expect(ArgType.getArgumentType(''), ArgType.invalid);
      expect(ArgType.isSymbolArgument(''), isFalse);
      expect(ArgType.getArgumentTypeString(''), 'INVALID');
    });
  });

  group('formatJavaDouble', () {
    test('smallest subnormals match Java Double.toString', () {
      expect(formatJavaDouble(4.9e-324), '4.9E-324');
      expect(formatJavaDouble(9.9e-324), '9.9E-324');
      expect(formatJavaDouble(1.5e-323), '1.5E-323');
      // Ordinary values unchanged.
      expect(formatJavaDouble(14.0), '14.0');
      expect(formatJavaDouble(1e7), '1.0E7');
      expect(formatJavaDouble(0.001), '0.001');
      expect(formatJavaDouble(1e21), '1.0E21');
    });
  });

  group('ArProgram.saveFile', () {
    test('writes atomically and leaves no temp file', () async {
      final dir = await Directory.systemTemp.createTemp('ardestan_save');
      addTearDown(() => dir.delete(recursive: true));
      final path = '${dir.path}/patch.ard';
      await File(path).writeAsString('old content');
      final program = ArProgram(instances: [inst('metro_0', 'metro')]);
      await program.saveFile(path);
      final loaded = await ArProgram.loadFile(path);
      expect(loaded.instances.single.instanceName, 'metro_0');
      final leftovers =
          dir.listSync().where((e) => e.path.contains('.tmp-')).toList();
      expect(leftovers, isEmpty);
    });

    test('failed save keeps the previous file', () async {
      final dir = await Directory.systemTemp.createTemp('ardestan_save');
      addTearDown(() => dir.delete(recursive: true));
      // Target is a directory: the rename must fail and the
      // temp file must be cleaned up.
      final path = '${dir.path}/patch.ard';
      await Directory(path).create();
      final program = ArProgram(instances: [inst('metro_0', 'metro')]);
      await expectLater(program.saveFile(path), throwsA(anything));
      expect(await Directory(path).exists(), isTrue);
      final leftovers =
          dir.listSync().where((e) => e.path.contains('.tmp-')).toList();
      expect(leftovers, isEmpty);
    });
  });
}

ArInstance io2(String name, String cls) => inst(name, cls, argValues: ['0']);
