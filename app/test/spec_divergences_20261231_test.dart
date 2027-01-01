import 'dart:async';
import 'dart:io';

import 'package:ardestan/ardestan.dart';
import 'package:ardestan_app/src/app_settings.dart';
import 'package:ardestan_app/src/app_state.dart';
import 'package:ardestan_app/src/comment_dialog.dart';
import 'package:ardestan_app/src/editor_state.dart';
import 'package:ardestan_app/src/geometry.dart';
import 'package:ardestan_app/src/main_window.dart';
import 'package:ardestan_app/src/patch_canvas.dart';
import 'package:ardestan_app/src/preferences_dialog.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Regression tests for the clear Java-parity fixes from
/// SPEC-DIVERGENCES-20261231.md (rows 3, 7, 9, 14, 16, 18, 39, 48;
/// row 18's UDO defaults are covered in text_editor_udo_test.dart
/// and the nested-subpatch cord duplication in the core
/// generator_test.dart).
ArClassDatabase testDb() => ArClassDatabase.fromJsonString('''
[
  {"className": "metro", "numOfInlets": 2, "numOfOutlets": 1,
   "minArgNum": 0, "maxArgNum": 1, "argTypes": ["if"]},
  {"className": "toggle", "numOfInlets": 1, "numOfOutlets": 1,
   "minArgNum": 0, "maxArgNum": 0, "argTypes": []}
]
''');

void main() {
  // Row 7: paste offset resets on first paste into a different tab.
  test('paste offset: same tab increments, different tab resets', () {
    final c = EditorController(db: testDb())..newPatch();
    final box = c.addObject('metro 500', const Offset(100, 100));
    c.selectInstance(box.instanceName);
    expect(c.copySelected(), isTrue);

    // Same tab: (12, 8), then (24, 16) from the original.
    c.paste();
    expect(c.program.instances.last.x, 112);
    expect(c.program.instances.last.y, 108);
    c.paste();
    expect(c.program.instances.last.x, 124);
    expect(c.program.instances.last.y, 116);

    // Different tab: first paste at (0, 0), then increments.
    c.newPatch();
    c.paste();
    expect(c.program.instances.single.x, 100);
    expect(c.program.instances.single.y, 100);
    c.paste();
    expect(c.program.instances.last.x, 112);
    expect(c.program.instances.last.y, 108);

    // Back to the first tab: a different editor again, resets.
    c.activateDocument(0);
    c.paste();
    expect(c.program.instances.last.x, 100);
    expect(c.program.instances.last.y, 100);
  });

  // Row 9: New Patch always creates a tab.
  test('newPatch on a pristine untitled tab still adds a tab', () {
    final c = EditorController(db: testDb())..newPatch();
    expect(c.documents, hasLength(1));
    expect(c.active.isPristineUntitled, isTrue);
    c.newPatch();
    expect(c.documents, hasLength(2));
    expect(c.activeIndex, 1);
    c.newPatch();
    expect(c.documents, hasLength(3));
  });

  // Row 48: Preferences URLs split on newline only.
  test('parseAdditionalUrls keeps commas inside a URL', () {
    expect(
      parseAdditionalUrls(
        'https://example.com/a,b.json\n'
        '\n'
        '  https://example.com/c.json  \r\n',
      ),
      ['https://example.com/a,b.json', 'https://example.com/c.json'],
    );
    expect(parseAdditionalUrls(''), isEmpty);
    expect(parseAdditionalUrls('https://x.example/1,https://y.example/2'), [
      'https://x.example/1,https://y.example/2',
    ]);
  });

  // Row 16 (geometry half): any positive size, <= 0 / NaN -> 14.
  // Height is the font's natural line height (TextPainter
  // metrics) plus padding, so it scales with size rather than
  // following the old fixed 1.25 factor.
  test('comment geometry follows any positive font size', () {
    final big = PatchGeometry.commentSizeForText('x', size: 100);
    expect(big.height, (PatchGeometry.lineHeight(100) + 4).ceilToDouble());
    expect(big.height, greaterThan(100));
    final small = PatchGeometry.commentSizeForText('x', size: 3);
    expect(small.height, (PatchGeometry.lineHeight(3) + 4).ceilToDouble());
    expect(small.height, lessThan(big.height));
    for (final bad in [0.0, -5.0, double.nan, double.infinity]) {
      expect(
        PatchGeometry.commentSizeForText('x', size: bad).height,
        (PatchGeometry.lineHeight(14) + 4).ceilToDouble(),
        reason: 'size $bad falls back to 14',
      );
    }
    // A huge stored size stays finite (measured scaled, not
    // laid out at full size).
    final huge = PatchGeometry.commentSizeForText('x', size: 1e9);
    expect(huge.width.isFinite && huge.height.isFinite, isTrue);
  });

  // Row 3: first run updates the index, then installs arduino:avr.
  group('runFirstRunSetup', () {
    late Directory dir;
    late File log;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('ardestan_firstrun');
      log = File('${dir.path}/calls.log');
    });
    tearDown(() => dir.deleteSync(recursive: true));

    String fakeCli(String body) {
      final script = File('${dir.path}/arduino-cli')
        ..writeAsStringSync(
          '#!/bin/sh\n'
          'echo "\$@" >> "${log.path}"\n'
          '$body\n',
        );
      Process.runSync('chmod', ['+x', script.path]);
      return script.path;
    }

    test('update-index then core install arduino:avr', () async {
      final steps = <String>[];
      await runFirstRunSetup(
        ArduinoCli(executable: fakeCli('exit 0')),
        onStep: steps.add,
      );
      expect(steps, ['update-index', 'core install arduino:avr']);
      expect(log.readAsLinesSync(), [
        'core update-index --format json',
        'core install arduino:avr',
      ]);
    }, skip: Platform.isWindows);

    test('install failure propagates and names the step', () async {
      final steps = <String>[];
      await expectLater(
        runFirstRunSetup(
          ArduinoCli(
            executable: fakeCli(
              'if [ "\$2" = "install" ]; then echo boom; exit 1; fi\n'
              'exit 0',
            ),
          ),
          onStep: steps.add,
        ),
        throwsA(isA<ArduinoCliException>()),
      );
      expect(steps.last, 'core install arduino:avr');
    }, skip: Platform.isWindows);

    test('update failure does not attempt the install', () async {
      await expectLater(
        runFirstRunSetup(ArduinoCli(executable: fakeCli('exit 1'))),
        throwsA(isA<ArduinoCliException>()),
      );
      expect(log.readAsLinesSync(), ['core update-index --format json']);
    }, skip: Platform.isWindows);
  });

  // Rows 14 + 16 (dialog half): Java presets/values, no red,
  // user defined is a no-op, any positive size, <= 0 -> 14.
  group('comment dialog', () {
    Future<ArComment?> openAndAct(
      WidgetTester tester, {
      required ArComment initial,
      required Future<void> Function() act,
    }) async {
      tester.view.physicalSize = const Size(1000, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final completer = Completer<ArComment?>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  showCommentBoxDialog(
                    context,
                    initial: initial,
                  ).then(completer.complete);
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await act();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      return completer.future;
    }

    ArComment redComment() =>
        ArComment(x: 0, y: 0, comment: 'hi', fontSize: 14, r: 255, g: 0, b: 0);

    testWidgets('preset list matches Java, red absent, existing red kept', (
      tester,
    ) async {
      final result = await openAndAct(
        tester,
        initial: redComment(),
        act: () async {
          for (final name in [
            'user defined',
            'black',
            'blue',
            'cyan',
            'dark gray',
            'gray',
            'green',
            'light gray',
            'magenta',
            'orange',
            'pink',
            'white',
            'yellow',
          ]) {
            expect(find.text(name), findsOneWidget, reason: name);
          }
          expect(find.text('red'), findsNothing);
          // 'user defined' leaves the RGB fields untouched (Java).
          await tester.tap(find.text('user defined'));
          await tester.pump();
        },
      );
      expect((result!.r, result.g, result.b), (255, 0, 0));
    });

    testWidgets('preset values are the AWT values', (tester) async {
      for (final (name, rgb) in <(String, (int, int, int))>[
        ('green', (0, 255, 0)),
        ('dark gray', (64, 64, 64)),
        ('light gray', (192, 192, 192)),
        ('orange', (255, 200, 0)),
        ('pink', (255, 175, 175)),
        ('white', (255, 255, 255)),
        ('yellow', (255, 255, 0)),
      ]) {
        final result = await openAndAct(
          tester,
          initial: redComment(),
          act: () async {
            await tester.tap(find.text(name));
            await tester.pump();
          },
        );
        expect((result!.r, result.g, result.b), rgb, reason: name);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('font size: any positive accepted, <= 0 becomes 14', (
      tester,
    ) async {
      for (final (input, expected) in <(String, double)>[
        ('100', 100),
        ('3', 3),
        ('14.6', 14.6),
        ('0', 14),
        ('-2', 14),
      ]) {
        final result = await openAndAct(
          tester,
          initial: redComment(),
          act: () async {
            await tester.enterText(
              find.widgetWithText(TextField, 'Font size'),
              input,
            );
            await tester.pump();
          },
        );
        expect(result!.fontSize, expected, reason: 'input $input');
        await tester.pumpWidget(const SizedBox());
      }
    });
  });

  // Row 39: hover error text matches Java.
  testWidgets('hover error text for unknown and empty boxes', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final controller = EditorController(db: testDb())..newPatch();
    final appState = AppState(
      editor: controller,
      settings: AppSettings.inMemory({'firstRunDone': true}),
      helpNames: const ['metro'],
    );
    await tester.pumpWidget(MaterialApp(home: MainWindow(appState: appState)));
    await tester.pump();

    controller.addObject('nosuchobj', const Offset(100, 100));
    controller.program.instances.add(
      ArInstance(
        instanceName: 'invalid_object_0',
        className: '',
        x: 100,
        y: 200,
        w: 96,
        h: 16,
        valid: false,
        boxText: '',
      ),
    );
    controller.touch(markDirty: false);
    await tester.pump();

    final topLeft = tester.getTopLeft(find.byType(PatchCanvas));
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: topLeft + const Offset(110, 108));
    await gesture.moveTo(topLeft + const Offset(110, 108));
    await tester.pump();
    expect(find.text('no such object exists: nosuchobj.'), findsOneWidget);

    await gesture.moveTo(topLeft + const Offset(110, 208));
    await tester.pump();
    expect(find.text('no object name is given.'), findsOneWidget);
    await gesture.removePointer();
  });
}
