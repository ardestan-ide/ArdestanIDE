import 'dart:io';

import 'package:test/test.dart';

import '../lib/src/class_database.dart';
import '../lib/src/errors.dart';
import '../lib/src/generator.dart';
import '../lib/src/model.dart';
import '../lib/src/project.dart';

/// Regression tests for the High bugs H1-H5 in
/// BUG-AUDIT-20261230.md (Appendix A): unvalidated connections,
/// raw C++ argument literals, escaped quotes in string arguments,
/// library-file name collisions / path escape, and
/// `ArProject.create` overwriting an existing `.arp`.
ArInstance inst(
  String name,
  String className, {
  List<String> argValues = const [],
  int inlets = 1,
  int outlets = 1,
  bool valid = true,
}) =>
    ArInstance(
      instanceName: name,
      className: className,
      numOfInlets: inlets,
      numOfOutlets: outlets,
      args: [
        for (final v in argValues) ArArg(ArgType.getArgumentTypeString(v), v),
      ],
      valid: valid,
      boxText: [className, ...argValues].join(' '),
    );

ArConnection conn(String src, String dest, {int outlet = 0, int inlet = 0}) =>
    ArConnection(src, outlet, dest, inlet);

Matcher patchErrorContaining(String text) =>
    throwsA(isA<ArdestanPatchException>()
        .having((e) => e.message, 'message', contains(text)));

void main() {
  late ArClassDatabase classDb;
  late ArduinoSourceCodeGenerator gen;

  setUpAll(() async {
    classDb = await ArClassDatabase.loadDefault();
    gen = ArduinoSourceCodeGenerator(
        classDb: classDb, assetsDir: 'assets/arduino');
  });

  ArProgram program(List<ArInstance> instances, List<ArConnection> conns) =>
      ArProgram(instances: instances, connections: conns, comments: const []);

  group('H1 connection validation', () {
    test('duplicate cord is an error naming the connection', () async {
      final p = program(
        [inst('loadbang_0', 'loadbang'), inst('toggle_0', 'toggle')],
        [conn('loadbang_0', 'toggle_0'), conn('loadbang_0', 'toggle_0')],
      );
      await expectLater(
          gen.generate(p, sketchName: 'dup'),
          patchErrorContaining(
              'Duplicate connection: loadbang_0 (loadbang) outlet 0 -> '
              'toggle_0 (toggle) inlet 0'));
    });

    test('valid maximum ports generate', () async {
      // trigger with 8 args has outlets 0..7 (the 3-bit maximum);
      // serial_println has inlets 0..2.
      final p = program(
        [
          inst('loadbang_0', 'loadbang'),
          inst('trigger_0', 'trigger',
              argValues: ['b', 'b', 'b', 'b', 'b', 'b', 'b', 'b'], outlets: 8),
          inst('toggle_0', 'toggle'),
          inst('serial_println_0', 'serial_println', inlets: 3),
        ],
        [
          conn('loadbang_0', 'trigger_0'),
          conn('trigger_0', 'toggle_0', outlet: 7),
          conn('toggle_0', 'serial_println_0', inlet: 2),
        ],
      );
      final sketch = await gen.generate(p, sketchName: 'maxport');
      expect(sketch.files['maxport.ino'], contains('{7,'));
    });

    test('outlet max+1 and far out-of-range outlets are errors', () async {
      // trigger with 1 arg has only outlet 0.
      final p1 = program(
        [
          inst('trigger_0', 'trigger', argValues: ['b']),
          inst('toggle_0', 'toggle'),
        ],
        [conn('trigger_0', 'toggle_0', outlet: 1)],
      );
      await expectLater(
          gen.generate(p1, sketchName: 'badout'),
          patchErrorContaining('Connection out of range: '
              'trigger_0 (trigger) outlet 1 -> toggle_0 (toggle) inlet 0'));
      // toggle has only outlet 0; outlet 7 used to truncate silently.
      final p2 = program(
        [inst('toggle_0', 'toggle'), inst('toggle_1', 'toggle')],
        [conn('toggle_0', 'toggle_1', outlet: 7)],
      );
      await expectLater(gen.generate(p2, sketchName: 'badout2'),
          patchErrorContaining('outlet 7'));
    });

    test('inlet max+1 is an error naming the connection', () async {
      final p = program(
        [
          inst('toggle_0', 'toggle'),
          inst('serial_println_0', 'serial_println', inlets: 3),
        ],
        [conn('toggle_0', 'serial_println_0', inlet: 3)],
      );
      await expectLater(
          gen.generate(p, sketchName: 'badin'),
          patchErrorContaining('Connection out of range: '
              'toggle_0 (toggle) outlet 0 -> '
              'serial_println_0 (serial_println) inlet 3'));
    });

    test('negative outlet and inlet are errors', () async {
      final p1 = program(
        [inst('toggle_0', 'toggle'), inst('toggle_1', 'toggle')],
        [conn('toggle_0', 'toggle_1', outlet: -1)],
      );
      await expectLater(gen.generate(p1, sketchName: 'negout'),
          patchErrorContaining('outlet -1'));
      final p2 = program(
        [inst('toggle_0', 'toggle'), inst('toggle_1', 'toggle')],
        [conn('toggle_0', 'toggle_1', inlet: -1)],
      );
      await expectLater(gen.generate(p2, sketchName: 'negin'),
          patchErrorContaining('inlet -1'));
    });

    test('63 cords from one object generate, 64 are an error', () async {
      ArProgram fanOut(int n) => program(
            [
              inst('loadbang_0', 'loadbang'),
              for (var i = 0; i < n; i++) inst('toggle_$i', 'toggle'),
            ],
            [for (var i = 0; i < n; i++) conn('loadbang_0', 'toggle_$i')],
          );
      final sketch = await gen.generate(fanOut(63), sketchName: 'fan63');
      expect(sketch.files['fan63.ino'], contains('g_connections[63]'));
      await expectLater(
          gen.generate(fanOut(64), sketchName: 'fan64'),
          patchErrorContaining(
              'Too many connections from one object: "loadbang_0"'));
    });

    test('1024 live objects generate, 1025 are an error', () async {
      ArProgram chain(int n) => program(
            [for (var i = 0; i < n; i++) inst('toggle_$i', 'toggle')],
            [
              for (var i = 0; i + 1 < n; i++)
                conn('toggle_$i', 'toggle_${i + 1}')
            ],
          );
      final sketch = await gen.generate(chain(1024), sketchName: 'big1024');
      expect(sketch.files['big1024.ino'], contains('g_objects[1024]'));
      await expectLater(
          gen.generate(chain(1025), sketchName: 'big1025'),
          patchErrorContaining(
              '1025 live objects, but the framework supports at most 1024'));
    });

    test('1024 connections generate, 1025 are an error', () async {
      // 32 sources x 32 destinations = 1024 cords, 32 per object.
      ArProgram grid(int dests) => program(
            [
              for (var i = 0; i < 32; i++) inst('src_$i', 'toggle'),
              for (var i = 0; i < dests; i++) inst('dst_$i', 'toggle'),
            ],
            [
              for (var s = 0; s < 32; s++)
                for (var d = 0; d < 32; d++) conn('src_$s', 'dst_$d'),
              if (dests > 32) conn('src_0', 'dst_32'),
            ],
          );
      final sketch = await gen.generate(grid(32), sketchName: 'grid1024');
      final ino = sketch.files['grid1024.ino']!;
      expect(ino, contains('g_connections[1024]'));
      // Zero-cord destinations ordered after all 1024 cords must not
      // emit the unrepresentable connection_id 1024.
      expect(ino, isNot(contains('{1024,')));
      await expectLater(
          gen.generate(grid(33), sketchName: 'grid1025'),
          patchErrorContaining(
              '1025 connections, but the framework supports at most 1024'));
    });
  });

  group('H2 argument literals', () {
    Future<String> sketchFor(ArInstance object) async {
      final p = program(
        [inst('loadbang_0', 'loadbang'), object],
        [conn('loadbang_0', object.instanceName)],
      );
      final sketch = await gen.generate(p, sketchName: 'args');
      return sketch.files['args.ino']!;
    }

    test('leading-zero ints are decimal, not C++ octal', () async {
      expect(instanceFromBoxText('metro 010', classDb).valid, isTrue);
      expect(
          await sketchFor(
              inst('metro_0', 'metro', argValues: ['010'], inlets: 2)),
          contains('argValues[0].i = 10;'));
      expect(
          await sketchFor(
              inst('metro_0', 'metro', argValues: ['08'], inlets: 2)),
          contains('argValues[0].i = 8;'));
      // (A negative metro period is now a semantic error, audit
      // M2, so the negative literal is exercised through `int`.)
      expect(
          await sketchFor(inst('int_0', 'int', argValues: ['-010'], inlets: 2)),
          contains('argValues[0].i = -10;'));
    });

    test('int32 boundary values generate', () async {
      expect(
          await sketchFor(
              inst('metro_0', 'metro', argValues: ['2147483647'], inlets: 2)),
          contains('argValues[0].i = 2147483647;'));
      expect(
          await sketchFor(
              inst('int_0', 'int', argValues: ['-2147483648'], inlets: 2)),
          contains('argValues[0].i = -2147483648;'));
    });

    test('out-of-range ints make the box invalid and abort generation',
        () async {
      for (final text in [
        'metro 2147483648',
        'metro 99999999999999999999999',
        'gate 2147483648',
      ]) {
        expect(instanceFromBoxText(text, classDb).valid, isFalse, reason: text);
      }
      expect(
          classDb['metro']!.errorFor(['2147483648']), contains('out of range'));
      await expectLater(
          sketchFor(
              inst('metro_0', 'metro', argValues: ['2147483648'], inlets: 2)),
          patchErrorContaining('Argument #0 is out of range'));
    });

    test('huge float makes the box invalid and aborts generation', () async {
      const huge = '999999999999999999999999999999999999999999.5';
      expect(instanceFromBoxText('float $huge', classDb).valid, isFalse);
      await expectLater(
          sketchFor(inst('float_0', 'float', argValues: [huge], inlets: 2)),
          patchErrorContaining('Argument #0 is out of range for a float'));
    });

    test(
        'INVALID arguments abort generation instead of emitting '
        'ARMessageType::INVALID', () async {
      for (final bad in ['+5', '', r'$1x']) {
        await expectLater(
            sketchFor(inst('metro_0', 'metro', argValues: [bad], inlets: 2)),
            patchErrorContaining('The type of argument #0 is not valid'),
            reason: 'arg "$bad"');
      }
    });
  });

  group('H3 string arguments with escapes', () {
    Future<String> sketchForString(ArInstance object) async {
      final p = program(
        [inst('loadbang_0', 'loadbang'), object],
        [conn('loadbang_0', object.instanceName)],
      );
      final sketch = await gen.generate(p, sketchName: 'str');
      return sketch.files['str.ino']!;
    }

    test(r'string "a\"b" is valid and emits an escaped C++ literal', () async {
      final object = instanceFromBoxText(r'string "a\"b"', classDb);
      expect(object.valid, isTrue);
      expect(object.argValues, ['"a"b"']);
      final ino = await sketchForString(object);
      expect(ino, contains(r'createString("a\"b", REF_CNT_CONST_STRING)'));
    });

    test(r'string "a\\b" is valid and emits an escaped backslash', () async {
      final object = instanceFromBoxText(r'string "a\\b"', classDb);
      expect(object.valid, isTrue);
      final ino = await sketchForString(object);
      expect(ino, contains(r'createString("a\\b", REF_CNT_CONST_STRING)'));
    });

    test('control characters are escaped, not emitted raw', () async {
      final ino = await sketchForString(
          inst('string_0', 'string', argValues: ['"a\nb"'], inlets: 2));
      expect(ino, contains(r'createString("a\nb", REF_CNT_CONST_STRING)'));
    });

    test('unterminated string is invalid and aborts generation', () async {
      expect(instanceFromBoxText('string "abc', classDb).valid, isFalse);
      await expectLater(
          sketchForString(
              inst('string_0', 'string', argValues: ['"abc'], inlets: 2)),
          patchErrorContaining('unterminated string literal'));
    });
  });

  group('H4 library file collisions and path escape', () {
    late Directory dir;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('ardestan_h4_test');
    });
    tearDown(() async {
      await dir.delete(recursive: true);
    });

    /// Registers a user-defined object class whose files live in
    /// [objDir] (created, with dummy contents unless [write] is
    /// false) and returns a generator using it.
    Future<ArduinoSourceCodeGenerator> udoGen(List<ArClassInfo> infos) async {
      final db = await ArClassDatabase.loadDefault();
      for (final info in infos) {
        db.addClass(info);
      }
      return ArduinoSourceCodeGenerator(
          classDb: db, assetsDir: 'assets/arduino');
    }

    ArClassInfo udo(String objDir, String className,
        {String? header, String? cpp, bool write = true}) {
      Directory(objDir).createSync(recursive: true);
      if (write) {
        if (header != null && !header.contains('/')) {
          File('$objDir/$header').writeAsStringSync('// $className header\n');
        }
        if (cpp != null && !cpp.contains('/')) {
          File('$objDir/$cpp').writeAsStringSync('// $className cpp\n');
        }
      }
      return ArClassInfo(
        className: className,
        headerFilename: header,
        cppFilename: cpp,
        funcNameInit: 'init_func_$className',
        funcNameTrigger: 'trigger_func_$className',
        behaviorType: 'normal',
        isUserDefined: true,
        sourceFilePath: '$objDir/$className.aud',
      );
    }

    ArProgram using(List<String> classNames) => program(
          [
            inst('loadbang_0', 'loadbang'),
            for (var i = 0; i < classNames.length; i++)
              inst('${classNames[i]}_0', classNames[i]),
          ],
          [
            conn('loadbang_0', '${classNames.first}_0'),
            for (var i = 0; i + 1 < classNames.length; i++)
              conn('${classNames[i]}_0', '${classNames[i + 1]}_0'),
          ],
        );

    test('UDO cpp named like the sketch does not replace it', () async {
      final g = await udoGen(
          [udo(dir.path, 'myobj', header: 'myobj.h', cpp: 'probe.cpp')]);
      await expectLater(g.generate(using(['myobj']), sketchName: 'probe'),
          patchErrorContaining('collision'));
    });

    test('UDO header named like a generated/framework header is an error',
        () async {
      for (final header in [
        'ArdestanIDs.h',
        'AutoGeneratedHeader.h',
        'Ardestan.h',
        'Ardestan.ino',
      ]) {
        final sub = '${dir.path}/${header.replaceAll('.', '_')}';
        final g =
            await udoGen([udo(sub, 'myobj', header: header, cpp: 'myobj.cpp')]);
        await expectLater(g.generate(using(['myobj']), sketchName: 'probe'),
            patchErrorContaining('collision'),
            reason: header);
      }
    });

    test('same-basename headers from different UDO directories collide',
        () async {
      final g = await udoGen([
        udo('${dir.path}/a', 'obj_a', header: 'shared.h', cpp: 'obj_a.cpp'),
        udo('${dir.path}/b', 'obj_b', header: 'shared.h', cpp: 'obj_b.cpp'),
      ]);
      await expectLater(
          g.generate(using(['obj_a', 'obj_b']), sketchName: 'probe'),
          patchErrorContaining('"shared.h"'));
    });

    test('two classes sharing the same source files still generate', () async {
      final g = await udoGen([
        udo(dir.path, 'obj_a', header: 'shared.h', cpp: 'shared.cpp'),
        udo(dir.path, 'obj_b', header: 'shared.h', cpp: 'shared.cpp'),
      ]);
      final sketch =
          await g.generate(using(['obj_a', 'obj_b']), sketchName: 'probe');
      expect(sketch.files['shared.h'], '// obj_b header\n');
      expect(sketch.files.keys, contains('shared.ino'));
    });

    test('../ in a header name does not read outside the UDO directory',
        () async {
      File('${dir.path}/secret.h').writeAsStringSync('// secret\n');
      final sub = '${dir.path}/sub';
      final g = await udoGen(
          [udo(sub, 'myobj', header: '../secret.h', cpp: 'myobj.cpp')]);
      await expectLater(g.generate(using(['myobj']), sketchName: 'probe'),
          patchErrorContaining('Invalid library filename "../secret.h"'));
      // Backslash form is rejected too.
      final g2 = await udoGen(
          [udo(sub, 'myobj2', header: r'..\secret.h', cpp: 'myobj2.cpp')]);
      await expectLater(g2.generate(using(['myobj2']), sketchName: 'probe'),
          patchErrorContaining('Invalid library filename'));
    });
  });

  group('H5 ArProject.create', () {
    test('refuses to overwrite an existing .arp, leaving it untouched',
        () async {
      final dir = await Directory.systemTemp.createTemp('ardestan_h5_test');
      try {
        final projDir = Directory('${dir.path}/Existing')..createSync();
        final arp = File('${projDir.path}/Existing.arp')
          ..writeAsStringSync('{"fqbn":"keep:me"}');
        await expectLater(
            ArProject.create(projDir.path),
            throwsA(isA<ArdestanException>()
                .having((e) => e.category, 'category',
                    ArdestanErrorCategory.userError)
                .having((e) => e.path, 'path', arp.path)));
        expect(arp.readAsStringSync(), '{"fqbn":"keep:me"}');

        // A fresh directory still creates, and a second create on
        // the now-existing project refuses as well.
        final fresh = await ArProject.create('${dir.path}/Fresh');
        expect(fresh.projectFile!.existsSync(), isTrue);
        await expectLater(ArProject.create('${dir.path}/Fresh'),
            throwsA(isA<ArdestanException>()));
      } finally {
        await dir.delete(recursive: true);
      }
    });
  });
}
