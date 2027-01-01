import 'dart:io';

import 'package:ardestan/ardestan.dart';
import 'package:ardestan_app/src/app_settings.dart';
import 'package:ardestan_app/src/app_state.dart';
import 'package:ardestan_app/src/editor_state.dart';
import 'package:ardestan_app/src/main_window.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Low-priority divergence proposals (SPEC-DIVERGENCES-20261231
/// rows 29, 30, 32, 33, 36, 41): macOS menus, platform-modifier
/// shortcuts, immediate tab drag, window-size persistence, UDO
/// tree children, connection rejection messages.
ArClassDatabase testDb() => ArClassDatabase.fromJsonString('''
[
  {"className": "metro", "numOfInlets": 2, "numOfOutlets": 1,
   "minArgNum": 0, "maxArgNum": 1, "argTypes": ["if"]},
  {"className": "toggle", "numOfInlets": 1, "numOfOutlets": 1,
   "minArgNum": 0, "maxArgNum": 0, "argTypes": []}
]
''');

void main() {
  // Row 36: only related files, grouped .aud/.h/.hpp/.cpp/.arh.
  test('udoTreeChildren groups related files and omits the rest', () {
    final dir = Directory.systemTemp.createTempSync('udo_tree_');
    addTearDown(() => dir.deleteSync(recursive: true));
    for (final name in [
      'notes.txt',
      'myobj.arh',
      'myobj.cpp',
      'myobj.hpp',
      'myobj.h',
      'myobj.aud',
      'other.cpp',
      'README',
      'myobj.ard',
    ]) {
      File('${dir.path}/$name').writeAsStringSync('');
    }
    Directory('${dir.path}/sub.cpp').createSync();
    final names = udoTreeChildren(
      dir,
    ).map((f) => f.path.split('/').last).toList();
    expect(names, [
      'myobj.aud',
      'myobj.h',
      'myobj.hpp',
      'myobj.cpp',
      'other.cpp',
      'myobj.arh',
    ]);
  });

  // Row 41: specific Java rejection messages.
  test('addConnection logs Java rejection messages', () {
    final c = EditorController(db: testDb())..newPatch();
    final metro = c.addObject('metro 500', const Offset(100, 100));
    final toggle = c.addObject('toggle', const Offset(100, 200));
    expect(
      c.addConnection(metro.instanceName, 0, toggle.instanceName, 0),
      isTrue,
    );
    expect(
      c.addConnection(metro.instanceName, 0, toggle.instanceName, 0),
      isFalse,
    );
    expect(
      c.addConnection(metro.instanceName, 5, toggle.instanceName, 0),
      isFalse,
    );
    expect(
      c.addConnection(metro.instanceName, 0, toggle.instanceName, 9),
      isFalse,
    );
    expect(
      c.consoleLines,
      contains(
        'Duplicate connection: the same cord already exists. '
        'The cord was not added.',
      ),
    );
    expect(
      c.consoleLines,
      contains(
        'Connection out of range: outlet 5 -> inlet 0. '
        'The cord was not added.',
      ),
    );
    expect(
      c.consoleLines,
      contains(
        'Connection out of range: outlet 0 -> inlet 9. '
        'The cord was not added.',
      ),
    );
  });

  test('addConnection logs too-many-cords and too-many-connections', () {
    final c = EditorController(db: testDb())..newPatch();
    final metro = c.addObject('metro 500', const Offset(0, 0));
    for (var i = 0; i < 64; i++) {
      final t = c.addObject('toggle', Offset(0, 100.0 + i));
      c.addConnection(metro.instanceName, 0, t.instanceName, 0);
    }
    expect(
      c.consoleLines,
      contains(
        'Too many connections from one object: the framework supports '
        'at most 63 outgoing cords per object. The cord was not added.',
      ),
    );

    // Fill to the 1024 cap directly, then one more via the API.
    final c2 = EditorController(db: testDb())..newPatch();
    final a = c2.addObject('metro 500', const Offset(0, 0));
    final b = c2.addObject('toggle', const Offset(0, 100));
    for (var i = 0; i < EditorController.maxConnections; i++) {
      c2.program.connections.add(
        ArConnection(a.instanceName, 0, b.instanceName, 0),
      );
    }
    expect(c2.addConnection(a.instanceName, 0, b.instanceName, 0), isFalse);
    expect(
      c2.consoleLines,
      contains(
        'Too many connections: the framework supports at most '
        '1024 connections. The cord was not added.',
      ),
    );
  });

  // Row 33: window size persisted in settings, clamped to the
  // Java 800x600 minimum, round-trips through JSON.
  test('window size settings clamp and round-trip', () {
    final settings = AppSettings.inMemory();
    expect(settings.windowWidth, isNull);
    settings.setWindowSize(1280, 800);
    expect(settings.windowWidth, 1280);
    expect(settings.windowHeight, 800);
    settings.setWindowSize(100, 100);
    expect(settings.windowWidth, 800);
    expect(settings.windowHeight, 600);
    final restored = AppSettings.inMemory(settings.toJson());
    expect(restored.windowWidth, 800);
    expect(restored.windowHeight, 600);
    final seeded = AppSettings.inMemory({
      'windowWidth': 1440,
      'windowHeight': 900,
    });
    expect(seeded.windowWidth, 1440);
    expect(seeded.windowHeight, 900);
  });

  Future<EditorController> pumpWindow(WidgetTester tester) async {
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
    return controller;
  }

  // Row 32: immediate drag, not long-press.
  testWidgets('patch tabs use immediate Draggable', (tester) async {
    await pumpWindow(tester);
    expect(find.byType(Draggable<int>), findsWidgets);
    expect(find.byType(LongPressDraggable<int>), findsNothing);
  });

  // Rows 29/30 on a non-macOS host: Preferences/Quit in File
  // (with separators), About in Help; Ctrl is the modifier and
  // Meta does not trigger shortcuts; Ctrl+Tab cycles.
  testWidgets('menus and platform-modifier shortcuts (non-macOS)', (
    tester,
  ) async {
    final c = await pumpWindow(tester);
    c.newPatch();
    await tester.pump();
    expect(c.documents, hasLength(2));
    final activeBefore = c.activeIndex;

    // Meta+Tab must not cycle on Windows/Linux.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pump();
    expect(c.activeIndex, activeBefore);

    // Ctrl+Tab cycles (both platforms).
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(c.activeIndex, isNot(activeBefore));

    await tester.tap(find.text('File'));
    await tester.pumpAndSettle();
    expect(find.text('Preferences'), findsOneWidget);
    expect(find.text('Quit'), findsOneWidget);
    await tester.tapAt(const Offset(1200, 800));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Help'));
    await tester.pumpAndSettle();
    expect(find.text('About'), findsOneWidget);
    await tester.tapAt(const Offset(1200, 800));
    await tester.pumpAndSettle();
  }, skip: Platform.isMacOS);
}
