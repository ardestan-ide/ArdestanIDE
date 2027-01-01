import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';

import '../lib/src/arduino_cli.dart';
import '../lib/src/class_database.dart';
import '../lib/src/errors.dart';
import '../lib/src/generator.dart';
import '../lib/src/model.dart';
import '../lib/src/pdf.dart';
import '../lib/src/project.dart';
import '../lib/src/truetype_font.dart';

/// Regression tests for the Medium/Low/suspected Flutter-core
/// findings M1-M13, L1-L8, S1-S6 in BUG-AUDIT-20261230.md
/// (Appendix A). High findings H1-H5 have their own file.
ArInstance inst(
  String name,
  String className, {
  List<String> argValues = const [],
  int inlets = 1,
  int outlets = 1,
  bool valid = true,
  String? argType,
}) =>
    ArInstance(
      instanceName: name,
      className: className,
      numOfInlets: inlets,
      numOfOutlets: outlets,
      args: [
        for (final v in argValues)
          ArArg(argType ?? ArgType.getArgumentTypeString(v), v),
      ],
      valid: valid,
      boxText: [className, ...argValues].join(' '),
    );

ArConnection conn(String src, String dest, {int outlet = 0, int inlet = 0}) =>
    ArConnection(src, outlet, dest, inlet);

Matcher patchErrorContaining(String text) =>
    throwsA(isA<ArdestanPatchException>()
        .having((e) => e.message, 'message', contains(text)));

String contentStreamOf(List<int> pdf) {
  final text = latin1.decode(pdf);
  final start = text.indexOf('stream\n') + 'stream\n'.length;
  final end = text.indexOf('\nendstream');
  return utf8.decode(ZLibDecoder().convert(pdf.sublist(start, end)));
}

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

  Future<String> sketchFor(ArInstance object, {String name = 'probe'}) async {
    final sketch = await gen.generate(
      program([inst('loadbang_0', 'loadbang'), object],
          [conn('loadbang_0', object.instanceName)]),
      sketchName: name,
    );
    return sketch.files['$name.ino']!;
  }

  group('M1 symbol collisions and reserved symbols', () {
    test('Foo and foo in one patch are an error, not one symbol', () async {
      final p = program(
        [
          inst('loadbang_0', 'loadbang'),
          inst('symbol_0', 'symbol', argValues: ['Foo'], inlets: 2),
          inst('symbol_1', 'symbol', argValues: ['foo'], inlets: 2),
        ],
        [conn('loadbang_0', 'symbol_0'), conn('symbol_0', 'symbol_1')],
      );
      await expectLater(
          gen.generate(p, sketchName: 'sym'),
          patchErrorContaining(
              'Symbols "Foo" and "foo" are the same symbol (ID_FOO)'));
    });

    test(
        'symbol bang stays the intended idiom; loadbang/poll/'
        'timer_callback cannot be forged', () async {
      expect(
          await sketchFor(
              inst('symbol_0', 'symbol', argValues: ['bang'], inlets: 2)),
          contains('sym_id = ID_BANG'));
      for (final reserved in ['loadbang', 'poll', 'timer_callback', 'Poll']) {
        await expectLater(
            sketchFor(
                inst('symbol_0', 'symbol', argValues: [reserved], inlets: 2)),
            patchErrorContaining('reserved framework symbol'),
            reason: reserved);
      }
    });

    test('ain A1 still matches the required a1 symbol', () async {
      expect(await sketchFor(inst('ain_0', 'ain', argValues: ['A1'])),
          contains('sym_id = ID_A1'));
    });
  });

  group('M2 argument validation holes', () {
    test('trigger 8th argument is type-checked; 8 valid args pass', () {
      final trigger = classDb['trigger']!;
      expect(trigger.checkArguments(['b', 'b', 'b', 'b', 'b', 'b', 'b', 'b']),
          isTrue);
      expect(trigger.checkArguments(['b', 'b', 'b', 'b', 'b', 'b', 'b', '+5']),
          isFalse);
      // pin_mode's optional second argument is the initial mode
      // symbol, applied by init_func_pin_mode at startup; only
      // input / input_pullup / output are accepted.
      expect(classDb['pin_mode']!.checkArguments(['10']), isTrue);
      expect(classDb['pin_mode']!.checkArguments(['10', 'output']), isTrue);
      expect(
          classDb['pin_mode']!.checkArguments(['10', 'input_pullup']),
          isTrue);
      expect(classDb['pin_mode']!.checkArguments(['10', '123']), isFalse);
      expect(classDb['pin_mode']!.checkArguments(['10', 'outpu']), isFalse);
      expect(classDb['pin_mode']!.errorFor(['10', 'outpu']),
          contains('input, input_pullup, or output'));
    });

    test('subpatch argument count is capped at 8', () {
      final info = ArClassInfo.subpatch(
          className: 'sub', program: ArProgram(instances: const []));
      expect(info.checkArguments(List.filled(8, 'x')), isTrue);
      expect(info.checkArguments(List.filled(9, 'x')), isFalse);
      expect(info.errorFor(List.filled(11, 'x')), contains('between 0 and 8'));
    });

    test('semantic first-argument ranges', () {
      for (final text in [
        'gate -1',
        'gate 99',
        'inlet -1',
        'inlet 5',
        'outlet 99',
      ]) {
        expect(instanceFromBoxText(text, classDb).valid, isFalse, reason: text);
      }
      // gate 0 (no outlets, never routes), metro <= 0 (framework
      // default period 1000 ms, incl. a missing $0 argument) and
      // delay < 0 (framework treats it as 0) are defined
      // framework behaviour, as in Java.
      for (final text in [
        'gate 0',
        'gate 1',
        'gate 8',
        'metro -5',
        'metro 0',
        'metro 1',
        'delay -1',
        'delay 0',
      ]) {
        expect(instanceFromBoxText(text, classDb).valid, isTrue, reason: text);
      }
      expect(classDb['gate']!.errorFor(['99']),
          contains('must be between 0 and 8'));
    });

    test('generation re-checks arguments despite a lying valid flag', () async {
      await expectLater(
          sketchFor(inst('gate_0', 'gate', argValues: ['99'], outlets: 8)),
          patchErrorContaining('Invalid arguments for object "gate_0"'));
    });
  });

  group('M3 invalid/unknown objects at build time', () {
    test('invalid connected object is an error naming it', () async {
      final p = program(
        [
          inst('metro_0', 'metro', argValues: ['100'], inlets: 2),
          inst('bang_0', 'bang', valid: false),
        ],
        [conn('metro_0', 'bang_0')],
      );
      await expectLater(gen.generate(p, sketchName: 'inv'),
          patchErrorContaining('Invalid object "bang_0" (bang) is connected'));
    });

    test('unknown unconnected object is dropped; unknown connected throws',
        () async {
      final p = program(
        [
          inst('loadbang_0', 'loadbang'),
          inst('toggle_0', 'toggle'),
          inst('mystery_0', 'nosuchclass'),
        ],
        [conn('loadbang_0', 'toggle_0')],
      );
      final sketch = await gen.generate(p, sketchName: 'unk');
      expect(sketch.files['unk.ino'], contains('init_func_toggle'));

      final connected = program(
        [inst('loadbang_0', 'loadbang'), inst('mystery_0', 'nosuchclass')],
        [conn('loadbang_0', 'mystery_0')],
      );
      await expectLater(gen.generate(connected, sketchName: 'unk2'),
          patchErrorContaining('Unknown object class "nosuchclass"'));
    });

    test('invalid unconnected scratch box is still dropped quietly', () async {
      final p = program(
        [
          inst('loadbang_0', 'loadbang'),
          inst('toggle_0', 'toggle'),
          inst('bang_0', 'bang', valid: false),
        ],
        [conn('loadbang_0', 'toggle_0')],
      );
      await gen.generate(p, sketchName: 'scratch');
    });
  });

  group('M4 subpatch inlet/outlet counting vs expansion', () {
    ArProgram subWith(List<ArInstance> instances) =>
        ArProgram(instances: instances, connections: const []);

    test('counts use the value, validity and range, like expansion', () {
      // Stored arg type wrong, value fine: counts (expansion wires it).
      var info = ArClassInfo.subpatch(
          className: 's',
          program: subWith([
            inst('inlet_0', 'inlet', argValues: ['0'], argType: 'SYM_ID'),
          ]));
      expect(info.numInletsFor([]), 1);
      // Invalid inlet: not counted.
      info = ArClassInfo.subpatch(
          className: 's',
          program: subWith([
            inst('inlet_0', 'inlet', argValues: ['0'], valid: false),
          ]));
      expect(info.numInletsFor([]), 0);
      // Nonsense numbers: not counted.
      info = ArClassInfo.subpatch(
          className: 's',
          program: subWith([
            inst('inlet_0', 'inlet', argValues: ['-1']),
            inst('outlet_0', 'outlet', argValues: ['99']),
          ]));
      expect(info.numInletsFor([]), 0);
      expect(info.numOutletsFor([]), 0);
    });

    test('parent cord to an invalid inlet errors instead of vanishing',
        () async {
      final sub = subWith([
        inst('inlet_0', 'inlet', argValues: ['0'], valid: false),
        inst('toggle_0', 'toggle'),
      ]);
      final p = program(
        [inst('loadbang_0', 'loadbang'), inst('sub_0', 'sub')],
        [conn('loadbang_0', 'sub_0')],
      );
      await expectLater(
        gen.generate(p, sketchName: 'subinv', subpatches: {'sub': sub}),
        throwsA(isA<ArPatchExpansionFailedException>().having((e) => e.message,
            'message', contains('has no inlet object numbered 0'))),
      );
    });
  });

  group('M5 deep and diamond subpatch nesting', () {
    test('deep chain is a user error, not a stack overflow', () {
      final subpatches = <String, ArProgram>{
        for (var i = 0; i < 150; i++)
          's$i': program([inst('s${i + 1}_0', 's${i + 1}')], const []),
        's150': program([inst('toggle_0', 'toggle')], const []),
      };
      expect(
        () =>
            checkCircular(program([inst('s0_0', 's0')], const []), subpatches),
        patchErrorContaining('Subpatch nesting is too deep'),
      );
    });

    test('diamond nesting hits the expanded-box cap', () async {
      final subpatches = <String, ArProgram>{
        for (var i = 0; i < 15; i++)
          'd$i': program(
              [inst('a_0', 'd${i + 1}'), inst('b_0', 'd${i + 1}')], const []),
        'd15': program([inst('toggle_0', 'toggle')], const []),
      };
      await expectLater(
        gen.generate(program([inst('d0_0', 'd0')], const []),
            sketchName: 'diamond', subpatches: subpatches),
        patchErrorContaining('expands to too many objects'),
      );
    });
  });

  group('M6 class definition validation', () {
    test('malformed fields are rejected on load, naming the field', () {
      for (final (json, field) in <(String, String)>[
        ('{"className":"x","numOfInlets":-3}', 'numOfInlets'),
        ('{"className":"x","numOfOutlets":99}', 'numOfOutlets'),
        (
          '{"className":"x","requiredSymbolIDs":["foo bar"]}',
          'requiredSymbolIDs'
        ),
        ('{"className":"x","requiredSymbolIDs":[""]}', 'requiredSymbolIDs'),
        ('{"className":"x","funcNameInit":"not a func"}', 'funcNameInit'),
        ('{"className":"x","structName":"9bad"}', 'structName'),
        ('{"className":"x","behaviorType":"weird"}', 'behaviorType'),
        ('{"className":"x","argTypes":["q"]}', 'argTypes'),
        ('{"className":"has space"}', 'className'),
      ]) {
        expect(
            () => ArClassInfo.fromJsonString(json),
            throwsA(isA<FormatException>()
                .having((e) => e.message, 'message', contains(field))),
            reason: json);
      }
    });

    test('duplicate entries in a class database file are an error', () {
      expect(
          () => ArClassDatabase.fromJsonString(
              '[{"className":"metro"},{"className":"metro"}]'),
          throwsFormatException);
    });

    test('empty className .aud does not register under the empty key',
        () async {
      final dir = await Directory.systemTemp.createTemp('ardestan_m6_');
      addTearDown(() => dir.delete(recursive: true));
      final path = '${dir.path}/empty.aud';
      await File(path).writeAsString('{"behaviorType":"normal"}');
      await expectLater(ArClassInfo.loadUserDefinedFile(path),
          throwsA(isA<ArdestanException>()));
    });

    test('null init/trigger functions abort generation, not emit null',
        () async {
      final db = await ArClassDatabase.loadDefault();
      db.addClass(ArClassInfo(
        className: 'broken',
        headerFilename: 'broken.h',
        cppFilename: 'broken.cpp',
        behaviorType: 'normal',
        isUserDefined: true,
        sourceFilePath: '/tmp/broken.aud',
      ));
      final g =
          ArduinoSourceCodeGenerator(classDb: db, assetsDir: 'assets/arduino');
      final p = program(
        [inst('loadbang_0', 'loadbang'), inst('broken_0', 'broken')],
        [conn('loadbang_0', 'broken_0')],
      );
      await expectLater(g.generate(p, sketchName: 'broken'),
          patchErrorContaining('funcNameInit'));
    });
  });

  group('M7-M9/S2 arduino-cli process handling', () {
    late Directory dir;
    late String fakeCli;

    setUpAll(() async {
      dir = await Directory.systemTemp.createTemp('ardestan_fakecli_');
      fakeCli = '${dir.path}/fake-arduino-cli';
      await File(fakeCli).writeAsString('''#!${Platform.resolvedExecutable}
import 'dart:convert';
import 'dart:io';

Future<void> main(List<String> args) async {
  if (args.contains('japanese')) {
    for (final b in utf8.encode('ボード名テスト\\n')) {
      stdout.add([b]);
      await stdout.flush();
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    return;
  }
  if (args.isNotEmpty && args.first == 'sleep') {
    File(args[1]).writeAsStringSync('\$pid');
    await Future<void>.delayed(const Duration(seconds: 30));
    return;
  }
  if (args.contains('errorjson')) {
    stdout.writeln('warning: see {docs} for details');
    stdout.writeln('{"error": "index not downloaded"}');
    return;
  }
  if (args.contains('warnjson')) {
    stdout.writeln('warning: see {docs} for details');
    stdout.writeln('{"platforms": [{"id": "arduino:avr", '
        '"latest_version": "1.8.6", '
        '"releases": {"1.8.6": {"name": "Arduino AVR Boards"}}}]}');
    stdout.writeln('trailing } brace');
    return;
  }
  stdout.writeln(args.join(' '));
}
''');
      await Process.run('chmod', ['+x', fakeCli]);
    });
    tearDownAll(() => dir.delete(recursive: true));

    test('M7 run() decodes UTF-8 split across chunks', () async {
      final cli = ArduinoCli(executable: fakeCli);
      final result = await cli.run(['japanese']);
      expect(result.stdout, contains('ボード名テスト'));
      expect(result.stdout, isNot(contains('\uFFFD')));
    }, skip: Platform.isWindows ? 'fake cli is a unix script' : false);

    test('M8 braces in warning text do not break JSON extraction', () {
      const output = 'warning: see {docs}\n'
          '{"platforms": [{"id": "arduino:avr", "latest_version": "1.0", '
          '"releases": {"1.0": {"name": "AVR {boards}"}}}]}\n'
          'trailing }';
      final result = parseCoreSearchJson(output);
      expect(result, hasLength(1));
      expect(result!.single.name, 'AVR {boards}');
    });

    test('M8 core-search error object is a failure, not zero matches',
        () async {
      expect(parseCoreSearchJson('{"error": "index not downloaded"}'), isNull);
      expect(parseCoreSearchJson('{"platforms": []}'), isEmpty);
      final cli = ArduinoCli(executable: fakeCli);
      await expectLater(
          cli.searchCore('errorjson'),
          throwsA(isA<ArduinoCliException>().having(
              (e) => e.output, 'output', contains('index not downloaded'))));
      final found = await cli.searchCore('warnjson');
      expect(found.single.id, 'arduino:avr');
    }, skip: Platform.isWindows ? 'fake cli is a unix script' : false);

    test('M9 cancelling runStreaming kills the cli process', () async {
      final pidFile = '${dir.path}/pid-cancel';
      final cli = ArduinoCli(executable: fakeCli);
      final sub = cli.runStreaming(['sleep', pidFile]).listen((_) {});
      // Wait for the fake cli to report its pid.
      for (var i = 0; i < 100 && !File(pidFile).existsSync(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      final childPid = File(pidFile).readAsStringSync().trim();
      expect(childPid, isNotEmpty);
      await sub.cancel();
      var alive = true;
      for (var i = 0; i < 500 && alive; i++) {
        final r = await Process.run('kill', ['-0', childPid]);
        alive = r.exitCode == 0;
        // A zombie is dead but still answers kill -0 until reaped.
        final stat = File('/proc/$childPid/stat');
        if (alive && stat.existsSync()) {
          final state = stat.readAsStringSync().split(') ').last;
          if (state.startsWith('Z')) alive = false;
        }
        if (alive) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      }
      expect(alive, isFalse, reason: 'child $childPid still running');
    }, skip: Platform.isWindows ? 'fake cli is a unix script' : false);

    test('S2 timeout kills a hung cli and reports it', () async {
      final cli = ArduinoCli(
          executable: fakeCli, timeout: const Duration(milliseconds: 300));
      await expectLater(
          cli.run(['sleep', '${dir.path}/pid-timeout']),
          throwsA(isA<ArduinoCliException>().having(
              (e) => e.message, 'message', contains('did not finish'))));
    }, skip: Platform.isWindows ? 'fake cli is a unix script' : false);

    test('S2 leading-dash values are rejected, not parsed as flags', () async {
      final cli = ArduinoCli(executable: fakeCli);
      await expectLater(cli.searchCore('--help'), throwsArgumentError);
      await expectLater(cli.installCore('-x'), throwsArgumentError);
      await expectLater(cli.searchLibrary(''), throwsArgumentError);
      expect(() => cli.compileStream(fqbn: 'arduino:avr:uno', sketchDir: '-x'),
          throwsArgumentError);
    });

    test('S2 --additional-urls goes to index commands, not compile', () async {
      final cli = ArduinoCli(
          executable: fakeCli,
          additionalUrls: ['https://example.invalid/x.json']);
      final compileLines = await cli
          .compileStream(fqbn: 'arduino:avr:uno', sketchDir: 'sketch')
          .toList();
      expect(compileLines.join('\n'), isNot(contains('--additional-urls')));
      // searchCore echoes its args (not JSON), so it throws with
      // the echoed command line in the output.
      await expectLater(
          cli.searchCore('avr'),
          throwsA(isA<ArduinoCliException>().having(
              (e) => e.output, 'output', contains('--additional-urls'))));
    }, skip: Platform.isWindows ? 'fake cli is a unix script' : false);
  });

  group('M10/M11/L4/L5 PDF export', () {
    ArInstance pdfInst(String name, String boxText,
            {int x = 0, int y = 0, int inlets = 1, int outlets = 1}) =>
        ArInstance(
          instanceName: name,
          className: boxText.split(' ').first,
          x: x,
          y: y,
          w: 0,
          h: 16,
          numOfInlets: inlets,
          numOfOutlets: outlets,
          boxText: boxText,
        );

    test('M10 non-finite font size and out-of-range colours are sanitised', () {
      final pdf = PatchPdfGenerator.generatePdf(ArProgram(
        instances: [pdfInst('metro_0', 'metro 100', x: 100, y: 80)],
        comments: [
          ArComment(
              x: 100,
              y: 20,
              comment: 'hi',
              fontSize: double.infinity,
              r: 999,
              g: -5,
              b: 0),
        ],
      ));
      final content = contentStreamOf(pdf);
      expect(content, isNot(contains('Infinity')));
      expect(content, isNot(contains('NaN')));
      expect(content, contains('1.000 0.000 0.000 rg'));
    });

    test('M10 huge-coordinate patch keeps a non-zero scale', () {
      final pdf = PatchPdfGenerator.generatePdf(ArProgram(instances: [
        pdfInst('a_0', 'toggle', x: -1000000000, y: 0),
        pdfInst('b_0', 'toggle', x: 1000000000, y: 100),
      ]));
      final content = contentStreamOf(pdf);
      final cm = RegExp(r'q ([\d.]+) 0 0 -([\d.]+)').firstMatch(content)!;
      expect(double.parse(cm.group(1)!), greaterThan(0));
      expect(cm.group(1), isNot('0.0000'));
    });

    test('M11 Japanese box text fits its box', () {
      final pdf = PatchPdfGenerator.generatePdf(ArProgram(instances: [
        pdfInst('a_0', 'あいうえおかきくけこ', x: 100, y: 100),
      ]));
      final content = contentStreamOf(pdf);
      final rect = RegExp(r'0\.965 0\.973 0\.973 rg 100\.00 100\.00 '
              r'([\d.]+) 16\.00 re f')
          .firstMatch(content)!;
      // 10 full-width chars at 14pt = 140, plus the "__" margins.
      expect(double.parse(rect.group(1)!), greaterThanOrEqualTo(140));
    });

    test('L4 Japanese title is a UTF-16BE hex string, not ??????', () {
      final pdf =
          PatchPdfGenerator.generatePdf(ArProgram(), title: '日本語パッチ (1)');
      final text = latin1.decode(pdf);
      expect(text, contains('/Title <FEFF'));
      expect(text, isNot(contains('??????')));
      // ASCII titles keep the literal form.
      final ascii = latin1.decode(
          PatchPdfGenerator.generatePdf(ArProgram(), title: 'metro.pdf'));
      expect(ascii, contains('/Title (metro.pdf)'));
    });

    test('L4 CRLF and tab in comments are not ? placeholders', () {
      final pdf = PatchPdfGenerator.generatePdf(ArProgram(comments: [
        ArComment(x: 10, y: 10, comment: 'a\r\nb\tc'),
      ]));
      final content = contentStreamOf(pdf);
      expect(content, contains('(a) Tj'));
      expect(content, contains('(b    c) Tj'));
      expect(content, isNot(contains('(?)')));
    });

    test('L5 duplicate instance names are an error', () {
      expect(
        () => PatchPdfGenerator.generatePdf(ArProgram(instances: [
          pdfInst('a', 'toggle'),
          pdfInst('a', 'toggle', y: 50),
        ])),
        patchErrorContaining('Duplicate instance name "a"'),
      );
    });

    test('L5 out-of-range cords are skipped, valid cords drawn', () {
      final pdf = PatchPdfGenerator.generatePdf(ArProgram(
        instances: [
          pdfInst('a', 'toggle', x: 100, y: 100),
          pdfInst('b', 'toggle', x: 100, y: 200),
        ],
        connections: [
          ArConnection('a', 99, 'b', -3),
          ArConnection('a', 0, 'b', 0),
        ],
      ));
      final content = contentStreamOf(pdf);
      expect(' l S'.allMatches(content).length, 1);
    });
  });

  group('M12/S1 sync_assets', () {
    Future<Directory> fakeTree() async {
      final root = await Directory.systemTemp.createTemp('ardestan_sync_');
      addTearDown(() => root.delete(recursive: true));
      Directory('${root.path}/tool').createSync(recursive: true);
      Directory('${root.path}/assets/sub').createSync(recursive: true);
      Directory('${root.path}/app/lib/src').createSync(recursive: true);
      File('${root.path}/tool/sync_assets.dart')
          .writeAsStringSync(File('tool/sync_assets.dart').readAsStringSync());
      return root;
    }

    Future<ProcessResult> runSync(Directory root, List<String> args) =>
        Process.run(Platform.resolvedExecutable,
            ['${root.path}/tool/sync_assets.dart', ...args],
            workingDirectory: root.path);

    test('newline filename generates valid Dart; quoted pubspec counts',
        () async {
      final root = await fakeTree();
      File('${root.path}/assets/sub/a\nb.txt').writeAsStringSync('x');
      File('${root.path}/app/pubspec.yaml').writeAsStringSync(
          'flutter:\n  assets:\n    - "assets/sub/" # quoted entry\n');
      final sync = await runSync(root, []);
      expect(sync.exitCode, 0, reason: '${sync.stdout}\n${sync.stderr}');
      final bundled = File('${root.path}/app/lib/src/bundled_assets.dart')
          .readAsStringSync();
      expect(bundled, contains(r"'assets/sub/a\nb.txt'"));
      final analyze = await Process.run(Platform.resolvedExecutable,
          ['analyze', '${root.path}/app/lib/src/bundled_assets.dart']);
      expect(analyze.exitCode, 0, reason: '${analyze.stdout}');
      final check = await runSync(root, ['--check']);
      expect(check.exitCode, 0, reason: '${check.stdout}\n${check.stderr}');
    }, skip: Platform.isWindows ? 'newline in filename' : false);

    test('S1 case-only path collisions are reported', () async {
      final root = await fakeTree();
      Directory('${root.path}/assets/Foo').createSync();
      Directory('${root.path}/assets/foo').createSync();
      File('${root.path}/assets/Foo/a.txt').writeAsStringSync('x');
      File('${root.path}/assets/foo/b.txt').writeAsStringSync('x');
      File('${root.path}/app/pubspec.yaml').writeAsStringSync(
          'flutter:\n  assets:\n    - assets/sub/\n    - assets/Foo/\n'
          '    - assets/foo/\n');
      final check = await runSync(root, ['--check']);
      expect(check.exitCode, 1);
      expect(check.stderr, contains('differs only in letter case'));
    }, skip: Platform.isWindows ? 'case-colliding dirs' : false);
  });

  group('M13 UTF-8 BOM', () {
    test('BOM patch/project/class files load', () {
      expect(ArProgram.fromJsonString('\uFEFF{"instances":[]}').instances,
          isEmpty);
      expect(ProjectSettings.fromJsonString('\uFEFF{"fqbn":"a:b:c"}').fqbn,
          'a:b:c');
      expect(
          ArClassInfo.fromJsonString('\uFEFF{"className":"x"}').className, 'x');
      expect(
          ArClassDatabase.fromJsonString('\uFEFF[{"className":"x"}]')
              .classNames,
          ['x']);
    });
  });

  group('L1/L2/L6/L7/L8', () {
    test(
        'L1 exponent floats are FLOAT; other digit-leading tokens '
        'stay symbols, with a clear reason', () {
      expect(argTypeOf('1e5'), 'FLOAT');
      expect(argTypeOf('0x10'), 'SYM_ID');
      expect(classDb['metro']!.errorFor(['0x10']),
          contains('looks like a number'));
      expect(instanceFromBoxText('symbol 1e5', classDb).valid, isFalse);
      expect(instanceFromBoxText('symbol 123abc', classDb).valid, isTrue);
    });

    test('L2 sketch names Arduino/Windows cannot use are rejected', () async {
      final p = program([inst('loadbang_0', 'loadbang')], const []);
      for (final name in [
        'ardestan',
        'ARDESTAN',
        'my.patch',
        'my patch',
        'CON',
        'com1',
        'foo.',
        '日本語',
        '',
      ]) {
        await expectLater(
            gen.generate(p, sketchName: name), throwsArgumentError,
            reason: name);
      }
      await gen.generate(p, sketchName: 'my-sketch_1');
    });

    test('L6 huge/fractional/non-finite JSON numbers are file errors', () {
      for (final json in [
        '{"instances":[{"instanceName":"a","x":3.9}]}',
        '{"instances":[{"instanceName":"a","x":1e100}]}',
        '{"comments":[{"comment":"hi","fontSize":1e999}]}',
        '{"comments":[{"comment":"hi","fontSize":"Infinity"}]}',
        '{"comments":[{"comment":"hi","fontSize":"NaN"}]}',
      ]) {
        expect(() => ArProgram.fromJsonString(json), throwsFormatException,
            reason: json);
      }
      // Integral doubles and numeric strings still load.
      final ok = ArProgram.fromJsonString(
          '{"instances":[{"instanceName":"a","x":5.0}]}');
      expect(ok.instances.single.x, 5);
      // Unknown fields are dropped on save (documented in
      // json_codec.dart).
      final withExtra = ArProgram.fromJsonString('{"futureField":1}');
      expect(withExtra.toJson().containsKey('futureField'), isFalse);
    });

    test('L7 full-width space separates box tokens', () {
      expect(parseBoxText('metro　1000'), ['metro', '1000']);
      expect(instanceFromBoxText('metro　1000', classDb).valid, isTrue);
      // Inside a string token it is preserved.
      expect(parseBoxText('string "a　b"'), ['string', '"a　b"']);
    });

    test('L8 root project directory is a user error, not StateError', () {
      final project = ArProject(dir: Directory('/'));
      expect(
          () => project.projectName,
          throwsA(isA<ArdestanException>().having(
              (e) => e.category, 'category', ArdestanErrorCategory.userError)));
    });
  });

  group('L3/S6 CLI', () {
    Future<ProcessResult> runCli(List<String> args,
            {String? workingDirectory}) =>
        Process.run(Platform.resolvedExecutable,
            ['${Directory.current.path}/bin/ardestan.dart', ...args],
            workingDirectory: workingDirectory);

    test('missing/extra arguments are usage errors (exit 64)', () async {
      expect((await runCli(['info'])).exitCode, 64);
      expect(
          (await runCli(['validate', 'examples/metro.ard', 'extra'])).exitCode,
          64);
      expect((await runCli(['objects', 'extra'])).exitCode, 64);
    });

    test('validate reports duplicate and out-of-range cords', () async {
      final dir = await Directory.systemTemp.createTemp('ardestan_cli_');
      addTearDown(() => dir.delete(recursive: true));
      final patch = File('${dir.path}/bad.ard');
      final program = ArProgram(
        instances: [
          inst('loadbang_0', 'loadbang'),
          inst('toggle_0', 'toggle'),
        ],
        connections: [
          conn('loadbang_0', 'toggle_0'),
          conn('loadbang_0', 'toggle_0'),
          conn('loadbang_0', 'toggle_0', outlet: 7),
        ],
      );
      await patch.writeAsString(encodeJsonLikeGson(program.toJson()));
      final result = await runCli(['validate', patch.path]);
      expect(result.exitCode, 1);
      expect(result.stdout, contains('duplicate connection'));
      expect(result.stdout, contains('connection out of range'));
    });

    test('generate strips .ARD case-insensitively', () async {
      final dir = await Directory.systemTemp.createTemp('ardestan_cli_');
      addTearDown(() => dir.delete(recursive: true));
      final patch = File('${dir.path}/METRO.ARD');
      await patch
          .writeAsString(await File('examples/metro.ard').readAsString());
      final result = await runCli(['generate', patch.path, '${dir.path}/out']);
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
      expect(File('${dir.path}/out/METRO.ino').existsSync(), isTrue);
    });

    test('S6 a stranger assets/ in the cwd does not shadow the bundle',
        () async {
      final dir = await Directory.systemTemp.createTemp('ardestan_cli_');
      addTearDown(() => dir.delete(recursive: true));
      Directory('${dir.path}/assets/classinfo').createSync(recursive: true);
      File('${dir.path}/assets/classinfo/DefaultClassDatabase.json')
          .writeAsStringSync('[{"className":"stranger"}]');
      final result = await runCli(['objects'], workingDirectory: dir.path);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(result.stdout, contains('metro'));
      expect(result.stdout, isNot(contains('stranger')));
    });
  });

  group('S1/S4/S5 generation', () {
    test('S4 Japanese symbol IDs are encoded as ASCII C++ identifiers',
        () async {
      expect(ArgType.convertToSymID('日本語'), 'ID__u65e5__u672c__u8a9e_');
      expect(ArgType.convertToSymID('start'), 'ID_START');
      final ino = await sketchFor(
          inst('symbol_0', 'symbol', argValues: ['日本語'], inlets: 2));
      expect(ino, contains('sym_id = ID__u65e5__u672c__u8a9e_'));
    });

    test('S5 empty patch emits no zero-size arrays', () async {
      final sketch = await gen.generate(ArProgram(), sketchName: 'empty');
      final ino = sketch.files['empty.ino']!;
      expect(ino, contains('g_objects[1]'));
      expect(ino, contains('g_inlets[1]'));
      expect(ino, contains('g_outlets[1]'));
      expect(ino, contains('g_connections[1]'));
      expect(ino, contains('g_memory_space[1]'));
      expect(ino, isNot(contains('[0]')));
      final progmemGen = ArduinoSourceCodeGenerator(
        classDb: classDb,
        assetsDir: 'assets/arduino',
        setting: ProjectSettings(
            usePROGMEMforConnections: true, usePROGMEMforOutlets: true),
      );
      final progmem =
          await progmemGen.generate(ArProgram(), sketchName: 'empty');
      expect(progmem.files['empty.ino'], isNot(contains('[0]')));
    });

    test('S1 library header colliding in another case is an error', () async {
      final dir = await Directory.systemTemp.createTemp('ardestan_s1_');
      addTearDown(() => dir.delete(recursive: true));
      File('${dir.path}/ardestan.h').writeAsStringSync('// impostor\n');
      File('${dir.path}/myobj.cpp').writeAsStringSync('// myobj\n');
      final db = await ArClassDatabase.loadDefault();
      db.addClass(ArClassInfo(
        className: 'myobj',
        headerFilename: 'ardestan.h',
        cppFilename: 'myobj.cpp',
        funcNameInit: 'init_func_myobj',
        funcNameTrigger: 'trigger_func_myobj',
        behaviorType: 'normal',
        isUserDefined: true,
        sourceFilePath: '${dir.path}/myobj.aud',
      ));
      final g =
          ArduinoSourceCodeGenerator(classDb: db, assetsDir: 'assets/arduino');
      final p = program(
        [inst('loadbang_0', 'loadbang'), inst('myobj_0', 'myobj')],
        [conn('loadbang_0', 'myobj_0')],
      );
      await expectLater(g.generate(p, sketchName: 'probe'),
          patchErrorContaining('collision'));
    });
  });

  group('S3 malformed TrueType fonts', () {
    // Minimal TTF: glyph 0 blank, glyph 1 a triangle, cmap
    // format 12 mapping 'A' -> glyph 1.
    List<int> buildFont({int? cmapLength, List<int>? glyph}) {
      final glyphBytes = glyph ??
          <int>[
            0, 1, // numberOfContours
            0, 0, 0, 0, 0, 100, 0, 100, // bbox
            0, 2, // endPtsOfContours
            0, 0, // instructionLength
            1, 1, 1, // flags: on-curve, int16 deltas
            0, 0, 0, 100, 0xFF, 0x9C, // x deltas 0, 100, -100
            0, 0, 0, 0, 0, 100, // y deltas 0, 0, 100
            0, // pad to even
          ];
      final head = Uint8List(54);
      ByteData.sublistView(head).setUint16(18, 1000, Endian.big);
      final maxp = Uint8List(32);
      ByteData.sublistView(maxp).setUint16(4, 2, Endian.big);
      final cmap = BytesBuilder()
        ..add([0, 0, 0, 1]) // version, numTables
        ..add([0, 3, 0, 1, 0, 0, 0, 12]) // platform 3, encoding 1, offset
        ..add([0, 12, 0, 0]) // format 12, reserved
        ..add((ByteData(4)..setUint32(0, cmapLength ?? 28, Endian.big))
            .buffer
            .asUint8List())
        ..add([0, 0, 0, 0]) // language
        ..add([0, 0, 0, 1]) // numGroups
        ..add([0, 0, 0, 0x41, 0, 0, 0, 0x41, 0, 0, 0, 1]); // A..A -> 1
      final loca = <int>[
        0, 0, // glyph 0 at 0
        0, 0, // glyph 1 at 0 (glyph 0 blank)
        0, glyphBytes.length ~/ 2,
      ];
      final tables = <String, List<int>>{
        'cmap': cmap.toBytes(),
        'glyf': glyphBytes,
        'head': head,
        'loca': loca,
        'maxp': maxp,
      };
      final out = BytesBuilder();
      final header = ByteData(12)
        ..setUint32(0, 0x00010000, Endian.big)
        ..setUint16(4, tables.length, Endian.big);
      out.add(header.buffer.asUint8List());
      var offset = 12 + tables.length * 16;
      final entries = <String, (int, int)>{};
      for (final e in tables.entries) {
        entries[e.key] = (offset, e.value.length);
        offset += e.value.length;
        if (offset.isOdd) offset++;
      }
      for (final e in tables.entries) {
        out.add(e.key.codeUnits);
        final entry = ByteData(12)
          ..setUint32(4, entries[e.key]!.$1, Endian.big)
          ..setUint32(8, entries[e.key]!.$2, Endian.big);
        out.add(entry.buffer.asUint8List());
      }
      for (final e in tables.entries) {
        out.add(e.value);
        if (e.value.length.isOdd) out.add([0]);
      }
      return out.toBytes();
    }

    Future<TrueTypeFont?> loadFont(List<int> bytes) async {
      final dir = await Directory.systemTemp.createTemp('ardestan_font_');
      addTearDown(() => dir.delete(recursive: true));
      final path = '${dir.path}/test.ttf';
      await File(path).writeAsBytes(bytes);
      return TrueTypeFont.load(path);
    }

    test('valid minimal font yields the glyph', () async {
      final font = await loadFont(buildFont());
      final outline = font!.outlineFor(0x41);
      expect(outline, isNotNull);
      expect(outline!.contours.single, hasLength(3));
    });

    test('cmap group outside the subtable length is not read', () async {
      // Subtable declares length 16 (header only); the group
      // bytes are present in the file but outside the subtable.
      final font = await loadFont(buildFont(cmapLength: 16));
      expect(font!.outlineFor(0x41), isNull);
    });

    test('non-monotonic contour end points fail as no glyph', () async {
      final glyph = <int>[
        0, 2, // numberOfContours
        0, 0, 0, 0, 0, 100, 0, 100,
        0, 2, 0, 1, // endPts 2 then 1: not increasing
        0, 0,
        1, 1, 1,
        0, 0, 0, 100, 0xFF, 0x9C,
        0, 0, 0, 0, 0, 100,
      ];
      final font = await loadFont(buildFont(glyph: glyph));
      expect(font!.outlineFor(0x41), isNull);
    });
  });
}
