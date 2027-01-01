import 'dart:io';

import 'package:test/test.dart';

import '../lib/src/class_database.dart';
import '../lib/src/errors.dart';
import '../lib/src/generator.dart';
import '../lib/src/model.dart';
import '../lib/src/project.dart';

/// Java-vs-Dart validation asymmetries (2026-12-31 divergence
/// probes in transfer/divergence-probes/): each case is judged by
/// framework semantics, not by which IDE happened to check it.
/// Dart-only rejections of defined framework behaviour (metro
/// <= 0, delay < 0, gate 0, pin_mode's mode second argument,
/// trigger type specifiers in another case, exponent floats)
/// were removed; Java-only rejections that protect the sketch
/// (reserved `invalid_symbol`, empty instance name) were adopted.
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

  /// loadbang -> object -> bang, generated sketch text.
  Future<String> sketchThrough(ArInstance object) async {
    final sketch = await gen.generate(
      program(
        [inst('loadbang_0', 'loadbang'), object, inst('bang_0', 'bang')],
        [
          conn('loadbang_0', object.instanceName),
          conn(object.instanceName, 'bang_0')
        ],
      ),
      sketchName: 'probe',
    );
    return sketch.files['probe.ino']!;
  }

  group('float exponent and digit-led symbols', () {
    test('exponent forms classify as FLOAT in both classifiers', () {
      for (final v in ['1e20', '1E5', '-1.5e-3', '.5e2', '5.e2', '1e+5']) {
        expect(argTypeOf(v), 'FLOAT', reason: v);
        expect(ArgType.getArgumentTypeString(v), 'FLOAT', reason: v);
        expect(ArgType.isFloatArgument(v), isTrue, reason: v);
      }
      for (final v in ['1e', 'e5', '+1.5', '1.5.2', '0x10']) {
        expect(argTypeOf(v), isNot('FLOAT'), reason: v);
      }
    });

    test('float 1e20 builds (fits float32); float 1e39 does not', () async {
      expect(
          await sketchThrough(
              inst('float_0', 'float', argValues: ['1e20'], inlets: 2)),
          contains('argValues[0].f = 1e20;'));
      expect(instanceFromBoxText('float 1e39', classDb).valid, isFalse);
      expect(classDb['float']!.errorFor(['1e39']),
          contains('out of range for a float'));
    });

    test('symbol 123abc builds as ID_123ABC', () async {
      expect(
          await sketchThrough(
              inst('symbol_0', 'symbol', argValues: ['123abc'], inlets: 2)),
          contains('sym_id = ID_123ABC;'));
    });
  });

  group('reserved and colliding symbols', () {
    test('symbol invalid_symbol is reserved (any case)', () async {
      for (final v in ['invalid_symbol', 'Invalid_Symbol']) {
        await expectLater(
            sketchThrough(
                inst('symbol_0', 'symbol', argValues: [v], inlets: 2)),
            patchErrorContaining('reserved framework symbol'),
            reason: v);
      }
    });

    test('a class definition requiring invalid_symbol is rejected', () {
      expect(
          () => ArClassInfo.fromJsonString(
              '{"className":"x","requiredSymbolIDs":["invalid_symbol"]}'),
          throwsFormatException);
    });

    test('trigger s S is two symbol outlets, not a collision', () async {
      final ino = await sketchThrough(
          inst('trigger_0', 'trigger', argValues: ['s', 'S'], outlets: 2));
      expect(ino, contains('init_func_trigger'));
      // Non-specifier trigger constants are still user symbols.
      await expectLater(
          sketchThrough(inst('trigger_0', 'trigger',
              argValues: ['Foo', 'foo'], outlets: 2)),
          patchErrorContaining('are the same symbol'));
    });

    test('symbol start and symbol START still collide', () async {
      final p = program(
        [
          inst('loadbang_0', 'loadbang'),
          inst('symbol_0', 'symbol', argValues: ['start'], inlets: 2),
          inst('symbol_1', 'symbol', argValues: ['START'], inlets: 2),
        ],
        [conn('loadbang_0', 'symbol_0'), conn('symbol_0', 'symbol_1')],
      );
      await expectLater(gen.generate(p, sketchName: 'case'),
          patchErrorContaining('are the same symbol (ID_START)'));
    });
  });

  group('defined framework fallbacks are not validation errors', () {
    test('metro 0 / metro -5 / delay -1 / gate 0 build', () async {
      expect(
          await sketchThrough(
              inst('metro_0', 'metro', argValues: ['0'], inlets: 2)),
          contains('init_func_metro'));
      expect(instanceFromBoxText('metro -5', classDb).valid, isTrue);
      expect(instanceFromBoxText('delay -1', classDb).valid, isTrue);
      final gate = await gen.generate(
        program(
          [
            inst('loadbang_0', 'loadbang'),
            inst('gate_0', 'gate', argValues: ['0'], inlets: 2, outlets: 0),
          ],
          [conn('loadbang_0', 'gate_0')],
        ),
        sketchName: 'gate0',
      );
      expect(gate.files['gate0.ino'], contains('init_func_gate'));
      // ...but a gate count the box cannot show stays invalid.
      expect(instanceFromBoxText('gate 9', classDb).valid, isFalse);
      expect(instanceFromBoxText('gate -1', classDb).valid, isFalse);
    });

    test('pin_mode second argument: mode symbol builds, others do not',
        () async {
      for (final second in ['input', 'input_pullup', 'output', 'OUTPUT']) {
        expect(classDb['pin_mode']!.checkArguments(['13', second]), isTrue,
            reason: second);
      }
      for (final second in ['1', '1.5', 'outpu', '"output"']) {
        expect(classDb['pin_mode']!.checkArguments(['13', second]), isFalse,
            reason: second);
      }
      final sketch = await gen.generate(
        program(
          [
            inst('loadbang_0', 'loadbang'),
            inst('pin_mode_0', 'pin_mode',
                argValues: ['13', 'output'], inlets: 2, outlets: 0),
          ],
          [conn('loadbang_0', 'pin_mode_0')],
        ),
        sketchName: 'pinmode',
      );
      expect(sketch.files['pinmode.ino'], contains('init_func_pin_mode'));
      expect(sketch.files['pinmode.ino'], contains('ID_OUTPUT'));
    });
  });

  group('invalid-box handling at build time', () {
    test('duplicate instance names connected are an error', () async {
      final p = program(
        [
          inst('loadbang_0', 'loadbang'),
          inst('bang_0', 'bang'),
          inst('bang_0', 'bang'),
        ],
        [conn('loadbang_0', 'bang_0')],
      );
      await expectLater(gen.generate(p, sketchName: 'dup'),
          patchErrorContaining('Duplicate instance name "bang_0"'));
    });

    test('unknown class connected is an error, not a silent drop', () async {
      final p = program(
        [
          inst('loadbang_0', 'loadbang'),
          inst('frob_0', 'frobnicate', argValues: ['100']),
          inst('bang_0', 'bang'),
        ],
        [conn('loadbang_0', 'frob_0'), conn('frob_0', 'bang_0')],
      );
      await expectLater(gen.generate(p, sketchName: 'unknown'),
          patchErrorContaining('Unknown object class "frobnicate"'));
    });

    test('known class with valid=false connected is an error', () async {
      final p = program(
        [
          inst('loadbang_0', 'loadbang'),
          inst('metro_0', 'metro', argValues: ['100'], inlets: 2, valid: false),
          inst('bang_0', 'bang'),
        ],
        [conn('loadbang_0', 'metro_0'), conn('metro_0', 'bang_0')],
      );
      await expectLater(
          gen.generate(p, sketchName: 'validfalse'),
          patchErrorContaining(
              'Invalid object "metro_0" (metro) is connected'));
    });

    test('cord to a missing destination is an error', () async {
      final p = program(
        [inst('loadbang_0', 'loadbang'), inst('bang_0', 'bang')],
        [conn('loadbang_0', 'ghost_0'), conn('loadbang_0', 'bang_0')],
      );
      await expectLater(gen.generate(p, sketchName: 'ghost'),
          patchErrorContaining('references a non-existent instance'));
    });

    test('weird non-empty instance names build; empty name errors', () async {
      final p = program(
        [
          inst('loadbang_0', 'loadbang'),
          inst('a b-c.d/e', 'metro', argValues: ['100'], inlets: 2),
          inst('123', 'bang'),
          inst('日本語_0', 'bang'),
        ],
        [
          conn('loadbang_0', 'a b-c.d/e'),
          conn('a b-c.d/e', '123'),
          conn('123', '日本語_0'),
        ],
      );
      final sketch = await gen.generate(p, sketchName: 'weird');
      expect(sketch.files['weird.ino'], contains('init_func_metro'));

      final empty = program(
        [inst('', 'loadbang'), inst('bang_0', 'bang')],
        [conn('', 'bang_0')],
      );
      await expectLater(gen.generate(empty, sketchName: 'emptyname'),
          patchErrorContaining('has no instance name'));
      expect(validateProgram(empty, classDb),
          contains('loadbang: empty instance name'));
    });
  });

  group('subpatch \$n arguments', () {
    ArProgram sub1() => program(
          [
            inst('inlet_0', 'inlet', argValues: ['0']),
            inst('metro_0', 'metro', argValues: [r'$0'], inlets: 2),
            inst('outlet_0', 'outlet', argValues: ['0']),
          ],
          [conn('inlet_0', 'metro_0'), conn('metro_0', 'outlet_0')],
        );

    ArProgram mainWith(List<String> args) => program(
          [
            inst('loadbang_0', 'loadbang'),
            inst('sub1_0', 'sub1', argValues: args),
            inst('bang_0', 'bang'),
          ],
          [conn('loadbang_0', 'sub1_0'), conn('sub1_0', 'bang_0')],
        );

    test('\$0 from an int argument substitutes', () async {
      final sketch = await gen.generate(mainWith(['500']),
          sketchName: 'sub0int', subpatches: {'sub1': sub1()});
      expect(sketch.files['sub0int.ino'], contains('argValues[0].i = 500;'));
    });

    test('missing \$0 substitutes 0 and builds as the metro default', () async {
      final sketch = await gen.generate(mainWith(const []),
          sketchName: 'sub0missing', subpatches: {'sub1': sub1()});
      expect(sketch.files['sub0missing.ino'], contains('argValues[0].i = 0;'));
    });

    test('more than 8 subpatch arguments are an error at build time', () async {
      await expectLater(
          gen.generate(mainWith(List.filled(9, '1')),
              sketchName: 'sub0many', subpatches: {'sub1': sub1()}),
          patchErrorContaining('at most 8'));
    });

    test('subpatch depth cap is 100', () {
      Map<String, ArProgram> chain(int depth) => {
            for (var i = 0; i < depth; i++)
              's$i': program([
                i + 1 < depth
                    ? inst('s${i + 1}_0', 's${i + 1}')
                    : inst('toggle_0', 'toggle')
              ], const []),
          };
      final root = program([inst('s0_0', 's0')], const []);
      checkCircular(root, chain(100)); // 100 levels: accepted
      expect(() => checkCircular(root, chain(101)),
          patchErrorContaining('more than 100 levels'));
    });
  });

  group('sketch text details', () {
    test('PROGMEM comments say "consists", not "cosists"', () async {
      final progmemGen = ArduinoSourceCodeGenerator(
        classDb: classDb,
        assetsDir: 'assets/arduino',
        setting: ProjectSettings(
            usePROGMEMforConnections: true, usePROGMEMforOutlets: true),
      );
      final sketch = await progmemGen.generate(
        program(
          [inst('loadbang_0', 'loadbang'), inst('bang_0', 'bang')],
          [conn('loadbang_0', 'bang_0')],
        ),
        sketchName: 'progmem',
      );
      final ino = sketch.files['progmem.ino']!;
      expect(ino, contains('that consists of connection_id:10'));
      expect(ino, contains('that consists of outlet_no:3'));
      expect(ino, isNot(contains('cosists')));
    });

    test('UDO header is included in basename-sorted order', () async {
      final dir =
          await Directory.systemTemp.createTemp('ardestan_udo_order_test');
      try {
        File('${dir.path}/arobj_myudo.h')
            .writeAsStringSync('// header myudo\n');
        File('${dir.path}/arobj_myudo.cpp').writeAsStringSync('// cpp myudo\n');
        final db = await ArClassDatabase.loadDefault();
        db.addClass(ArClassInfo(
          className: 'myudo',
          headerFilename: 'arobj_myudo.h',
          cppFilename: 'arobj_myudo.cpp',
          funcNameInit: 'init_func_myudo',
          funcNameTrigger: 'trigger_func_myudo',
          behaviorType: 'normal',
          minArgNum: 0,
          maxArgNum: 1,
          argTypes: ['i'],
          requiredSymbolIDs: ['bang'],
          isUserDefined: true,
          sourceFilePath: '${dir.path}/myudo.aud',
        ));
        final udoGen = ArduinoSourceCodeGenerator(
            classDb: db, assetsDir: 'assets/arduino');
        final sketch = await udoGen.generate(
          program(
            [
              inst('loadbang_0', 'loadbang'),
              inst('myudo_0', 'myudo', argValues: ['5']),
              inst('bang_0', 'bang'),
            ],
            [conn('loadbang_0', 'myudo_0'), conn('myudo_0', 'bang_0')],
          ),
          sketchName: 'udo',
        );
        final ino = sketch.files['udo.ino']!;
        final includes = [
          for (final line in ino.split('\n'))
            if (line.startsWith('#include "arobj_')) line,
        ];
        // Sorted by basename, independent of where the project
        // lives (Java sorts the UDO's absolute path, so its order
        // depends on the project location).
        expect(includes, [
          '#include "arobj_bang.h"',
          '#include "arobj_loadbang.h"',
          '#include "arobj_myudo.h"',
        ]);
      } finally {
        await dir.delete(recursive: true);
      }
    });
  });
}
