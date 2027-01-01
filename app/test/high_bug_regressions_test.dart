import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:ardestan/ardestan.dart';
import 'package:ardestan_app/src/app_settings.dart';
import 'package:ardestan_app/src/app_state.dart';
import 'package:ardestan_app/src/editor_state.dart';
import 'package:ardestan_app/src/main_window.dart';
import 'package:ardestan_app/src/patch_canvas.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Regression tests for the High bugs H1-H9 in
/// BUG-AUDIT-20261230.md Appendix B, plus connection validation
/// (duplicate cords, out-of-range ports, 1024-connection cap,
/// 63-outgoing-cords-per-object cap).
ArClassDatabase testDb() => ArClassDatabase.fromJsonString('''
[
  {"className": "metro", "numOfInlets": 2, "numOfOutlets": 1,
   "minArgNum": 0, "maxArgNum": 1, "argTypes": ["if"]},
  {"className": "toggle", "numOfInlets": 1, "numOfOutlets": 1,
   "minArgNum": 0, "maxArgNum": 0, "argTypes": []}
]
''');

ArProgram metroProgram(String boxText) => ArProgram(
  instances: [
    ArInstance(
      instanceName: 'metro_0',
      className: 'metro',
      numOfInlets: 2,
      numOfOutlets: 1,
      args: [ArArg('INT', boxText.split(' ').last)],
      boxText: boxText,
    ),
  ],
);

Future<EditorController> pumpWindow(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1400, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final controller = EditorController(db: testDb());
  final appState = AppState(
    editor: controller,
    settings: AppSettings.inMemory(),
    helpNames: const ['metro'],
  );
  await tester.pumpWidget(MaterialApp(home: MainWindow(appState: appState)));
  await tester.pump();
  return controller;
}

Future<void> settleIo(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

Future<void> tapMenu(WidgetTester tester, String menu, String item) async {
  await tester.tap(find.text(menu));
  await tester.pumpAndSettle();
  await tester.tap(find.text(item));
  await tester.pumpAndSettle();
}

Directory tempDir() {
  final dir = Directory.systemTemp.createTempSync('ardestan_high');
  addTearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });
  return dir;
}

/// Starts inline editing of the (only) metro box and types
/// [text] without committing.
Future<void> editMetroUncommitted(
  WidgetTester tester,
  EditorController c,
  String text,
) async {
  tester
      .state<PatchCanvasState>(find.byType(PatchCanvas))
      .startEditInstance(c.program.instances.single);
  await tester.pump();
  await tester.enterText(find.byType(TextField), text);
  await tester.pump();
  expect(find.byType(TextField), findsOneWidget);
}

void main() {
  // -------------------------------------------------------------
  // Connection validation (duplicate / ports / scale)

  test('addConnection rejects duplicates and out-of-range ports', () {
    final c = EditorController(db: testDb())..newPatch();
    final metro = c.addObject('metro 500', const Offset(10, 10));
    final toggle = c.addObject('toggle', const Offset(10, 80));

    expect(
      c.addConnection(metro.instanceName, 0, toggle.instanceName, 0),
      isTrue,
    );
    // Exact duplicate cord (double-firing protection).
    expect(
      c.addConnection(metro.instanceName, 0, toggle.instanceName, 0),
      isFalse,
    );
    // Negative and out-of-range ports.
    expect(
      c.addConnection(metro.instanceName, -1, toggle.instanceName, 0),
      isFalse,
    );
    expect(
      c.addConnection(metro.instanceName, 1, toggle.instanceName, 0),
      isFalse,
      reason: 'metro has 1 outlet (index 0)',
    );
    expect(
      c.addConnection(metro.instanceName, 0, toggle.instanceName, -1),
      isFalse,
    );
    expect(
      c.addConnection(metro.instanceName, 0, toggle.instanceName, 1),
      isFalse,
      reason: 'toggle has 1 inlet (index 0)',
    );
    // Missing endpoints.
    expect(c.addConnection('nope_0', 0, toggle.instanceName, 0), isFalse);
    expect(c.addConnection(metro.instanceName, 0, 'nope_0', 0), isFalse);
    expect(c.program.connections, hasLength(1));
  });

  test('63rd outgoing cord from one object ok, 64th rejected', () {
    // Preload 62 cords directly (as a loaded file would), then
    // cross the per-object cap through the GUI add path.
    final program = ArProgram(
      instances: [
        ArInstance(
          instanceName: 'metro_0',
          className: 'metro',
          numOfInlets: 2,
          numOfOutlets: 1,
          boxText: 'metro 500',
        ),
        for (var i = 0; i < 64; i++)
          ArInstance(
            instanceName: 'toggle_$i',
            className: 'toggle',
            numOfInlets: 1,
            numOfOutlets: 1,
            boxText: 'toggle',
          ),
      ],
      connections: [
        for (var i = 0; i < 62; i++) ArConnection('metro_0', 0, 'toggle_$i', 0),
      ],
    );
    final c = EditorController(db: testDb());
    c.loadProgram(program, '/tmp/big.ard');
    expect(c.program.connections, hasLength(62));

    // 63rd cord: at the cap, allowed.
    expect(c.addConnection('metro_0', 0, 'toggle_62', 0), isTrue);
    expect(c.program.connections, hasLength(63));

    // 64th cord: rejected, no mutation, no undo entry, reason
    // surfaced on the console.
    final undoDepth = c.active.undoStack.length;
    final dirtyBefore = c.dirty;
    expect(c.addConnection('metro_0', 0, 'toggle_63', 0), isFalse);
    expect(c.program.connections, hasLength(63));
    expect(c.active.undoStack, hasLength(undoDepth));
    expect(c.dirty, dirtyBefore);
    expect(
      c.consoleLines.join('\n'),
      contains('at most 63 outgoing cords per object'),
    );

    // Duplicate prevention still applies at the cap.
    expect(c.addConnection('metro_0', 0, 'toggle_62', 0), isFalse);
    expect(c.program.connections, hasLength(63));
  });

  test('1024th connection ok, 1025th rejected', () {
    // Preload 1023 cords spread over 20 sources (each far under
    // the 63-per-object cap, so only the total cap is in play),
    // then cross it through the GUI add path. Source metro_k is
    // wired to toggle_0..toggle_51, so toggle_52 is a fresh
    // destination for every source.
    final program = ArProgram(
      instances: [
        for (var i = 0; i < 20; i++)
          ArInstance(
            instanceName: 'metro_$i',
            className: 'metro',
            numOfInlets: 2,
            numOfOutlets: 1,
            boxText: 'metro 500',
          ),
        for (var i = 0; i < 53; i++)
          ArInstance(
            instanceName: 'toggle_$i',
            className: 'toggle',
            numOfInlets: 1,
            numOfOutlets: 1,
            boxText: 'toggle',
          ),
      ],
      connections: [
        for (var i = 0; i < 1023; i++)
          ArConnection('metro_${i % 20}', 0, 'toggle_${i ~/ 20}', 0),
      ],
    );
    final c = EditorController(db: testDb());
    c.loadProgram(program, '/tmp/big.ard');
    expect(c.program.connections, hasLength(1023));

    // 1024th connection: at the cap, allowed.
    expect(c.addConnection('metro_0', 0, 'toggle_52', 0), isTrue);
    expect(c.program.connections, hasLength(1024));

    // 1025th connection: rejected even though metro_1 is well
    // under the per-object cap; no mutation, no undo entry,
    // reason surfaced on the console.
    final undoDepth = c.active.undoStack.length;
    final dirtyBefore = c.dirty;
    expect(c.addConnection('metro_1', 0, 'toggle_52', 0), isFalse);
    expect(c.program.connections, hasLength(1024));
    expect(c.active.undoStack, hasLength(undoDepth));
    expect(c.dirty, dirtyBefore);
    expect(
      c.consoleLines.join('\n'),
      contains('at most 1024 connections'),
    );

    // Watchdog refresh keeps all valid cords and stays clean
    // relative to the snapshot taken after the adds.
    c.markSaved('/tmp/big.ard');
    c.refreshInstanceInfo();
    expect(c.program.connections, hasLength(1024));
    expect(c.dirty, isFalse);
  });

  // -------------------------------------------------------------
  // H3 / H4 / H6 / H7 / H8 / H9 at controller level

  test('H3: reorderDocument keeps the active document active', () {
    final c = EditorController(db: testDb());
    c.loadProgram(metroProgram('metro 111'), '/tmp/a.ard');
    c.loadProgram(metroProgram('metro 222'), '/tmp/b.ard');
    c.activateDocument(0);
    final a = c.documents[0];
    final b = c.documents[1];
    c.reorderDocument(b.id, a.id);
    expect(c.documents.map((d) => d.patchName), ['b.ard', 'a.ard']);
    expect(c.active.id, a.id, reason: 'reorder must not switch documents');
    // Stale/unknown ids are no-ops.
    c.reorderDocument(999999, a.id);
    expect(c.documents, hasLength(2));
  });

  test('H4: markSaved never silently discards a dirty duplicate tab', () {
    final c = EditorController(db: testDb());
    c.loadProgram(metroProgram('metro 111'), '/tmp/a.ard');
    final a = c.documents.single;
    c.addObject('toggle', const Offset(0, 80)); // A dirty
    c.loadProgram(metroProgram('metro 222'), null);
    final b = c.active;
    c.markSaved('/tmp/a.ard', document: b);
    expect(c.documents, contains(a), reason: 'dirty A kept');
    expect(c.documents, hasLength(2));
    expect(c.consoleLines.join('\n'), contains('unsaved changes'));

    // A clean duplicate is still closed (previous success path).
    final c2 = EditorController(db: testDb());
    c2.loadProgram(metroProgram('metro 111'), '/tmp/a.ard');
    c2.loadProgram(metroProgram('metro 222'), null);
    c2.markSaved('/tmp/a.ard');
    expect(c2.documents, hasLength(1));
    expect(c2.active.patchPath, '/tmp/a.ard');
    expect(c2.dirty, isFalse);
  });

  test('H6: documentsAtOrUnder / repointDocumentsUnder', () {
    final c = EditorController(db: testDb());
    c.loadTextDocument('/proj/Udo/Udo.cpp', 'x');
    c.loadTextDocument('/proj/Udo/Udo.h', 'y');
    c.loadProgram(metroProgram('metro 1'), '/proj/main.ard');
    expect(c.documentsAtOrUnder('/proj/Udo'), hasLength(2));
    expect(c.documentsAtOrUnder('/proj/main.ard'), hasLength(1));
    expect(
      c.documentsAtOrUnder('/proj/Ud'),
      isEmpty,
      reason: 'prefix without separator must not match',
    );
    c.repointDocumentsUnder(
      '/proj/Udo',
      '/proj/Renamed',
      oldBase: 'Udo',
      newBase: 'Renamed',
    );
    expect(
      c.documents.map((d) => d.patchPath),
      containsAll(['/proj/Renamed/Udo.cpp', '/proj/Renamed/Udo.h']),
    );
  });

  test('H7: edits during an in-flight save stay dirty', () {
    final c = EditorController(db: testDb());
    c.loadProgram(metroProgram('metro 100'), '/tmp/a.ard');
    final doc = c.active;
    // Snapshot captured before the write; edit lands mid-write.
    final snapshot = doc.program.toJsonString();
    c.editInstanceText('metro_0', 'metro 999');
    c.markSaved('/tmp/a.ard', snapshot: snapshot, document: doc);
    expect(doc.dirty, isTrue, reason: 'mid-save edit never reached disk');
    expect(doc.savedSnapshot, snapshot);

    // Text tabs: same with the written string.
    final c2 = EditorController(db: testDb());
    c2.loadTextDocument('/tmp/x.cpp', 'v1');
    c2.setActiveText('v2');
    const written = 'v2';
    c2.setActiveText('v3'); // typed during the write
    c2.markTextSaved(savedText: written, document: c2.active);
    expect(c2.active.savedText, 'v2');
    expect(c2.active.dirty, isTrue);
  });

  test('H8: watchdog refresh dropping a cord marks dirty and logs', () {
    final program = metroProgram('metro 100');
    program.instances.add(
      ArInstance(
        instanceName: 'toggle_0',
        className: 'toggle',
        numOfInlets: 1,
        numOfOutlets: 1,
        boxText: 'toggle',
      ),
    );
    // Dangling: outlet 5 does not exist; also a negative port.
    program.connections.addAll([
      ArConnection('metro_0', 5, 'toggle_0', 0),
      ArConnection('metro_0', 0, 'toggle_0', -1),
    ]);
    final c = EditorController(db: testDb());
    c.loadProgram(program, '/tmp/a.ard');
    expect(c.dirty, isFalse);
    var notifications = 0;
    c.addListener(() => notifications++);
    c.refreshInstanceInfo();
    expect(c.program.connections, isEmpty);
    expect(c.dirty, isTrue);
    expect(notifications, greaterThan(0));
    expect(c.consoleLines.join('\n'), contains('removed connection'));
  });

  test('H9: patch operations no-op on a text tab', () {
    final c = EditorController(db: testDb());
    c.loadProgram(metroProgram('metro 100'), '/tmp/a.ard');
    c.selectAll();
    c.copySelected();
    expect(c.hasClipboard, isTrue);
    c.loadTextDocument('/tmp/x.cpp', 'hello');
    expect(c.active.isText, isTrue);
    final zoomBefore = c.zoom;
    c.addComment('invisible', Offset.zero);
    c.addObject('toggle', Offset.zero);
    c.selectAll();
    c.paste();
    c.cutSelected();
    c.undo();
    c.redo();
    c.deleteSelected();
    c.zoomIn();
    expect(c.active.program.instances, isEmpty);
    expect(c.active.program.comments, isEmpty);
    expect(c.active.program.connections, isEmpty);
    expect(c.active.dirty, isFalse);
    expect(c.zoom, zoomBefore);
    expect(c.canUndo, isFalse);
    expect(c.hasSelection, isFalse);
    // Saving the text tab does not clear phantom patch state.
    c.setActiveText('hello2');
    c.markTextSaved(savedText: 'hello2');
    expect(c.active.dirty, isFalse);
    expect(c.active.program.instances, isEmpty);
  });

  // -------------------------------------------------------------
  // Widget flows

  testWidgets('H1: File > Save commits the inline edit first', (tester) async {
    final dir = tempDir();
    final patchPath = '${dir.path}/main.ard';
    File(
      patchPath,
    ).writeAsStringSync(encodeJsonLikeGson(metroProgram('metro 100').toJson()));
    final c = await pumpWindow(tester);
    c.loadProgram(
      ArProgram.fromJsonString(File(patchPath).readAsStringSync()),
      patchPath,
    );
    await tester.pump();
    await editMetroUncommitted(tester, c, 'metro 999');
    expect(c.dirty, isFalse, reason: 'still uncommitted');

    await tapMenu(tester, 'File', 'Save');
    await settleIo(tester);
    final saved = ArProgram.fromJsonString(File(patchPath).readAsStringSync());
    expect(saved.instances.single.boxText, 'metro 999');
    expect(c.dirty, isFalse);
    expect(
      find.byType(TextField),
      findsNothing,
      reason: 'editor closed by the commit',
    );
  });

  testWidgets('H1: Ctrl+S inside the inline editor saves', (tester) async {
    final dir = tempDir();
    final patchPath = '${dir.path}/main.ard';
    File(
      patchPath,
    ).writeAsStringSync(encodeJsonLikeGson(metroProgram('metro 100').toJson()));
    final c = await pumpWindow(tester);
    c.loadProgram(
      ArProgram.fromJsonString(File(patchPath).readAsStringSync()),
      patchPath,
    );
    await tester.pump();
    await editMetroUncommitted(tester, c, 'metro 999');

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settleIo(tester);
    final saved = ArProgram.fromJsonString(File(patchPath).readAsStringSync());
    expect(saved.instances.single.boxText, 'metro 999');
    expect(c.dirty, isFalse);
  });

  testWidgets('H1: Edit > Cut during inline editing leaves no orphan editor', (
    tester,
  ) async {
    final c = await pumpWindow(tester);
    c.loadProgram(metroProgram('metro 100'), '/tmp/a.ard');
    await tester.pump();
    c.selectInstance('metro_0');
    await editMetroUncommitted(tester, c, 'metro 999');

    await tapMenu(tester, 'Edit', 'Cut');
    expect(find.byType(TextField), findsNothing);
    expect(c.program.instances, isEmpty);
    // Undo restores the committed text, not the pre-edit text.
    c.undo();
    expect(c.program.instances.single.boxText, 'metro 999');
  });

  testWidgets('H1: clicking outside the inline editor commits it', (
    tester,
  ) async {
    final c = await pumpWindow(tester);
    c.loadProgram(metroProgram('metro 100'), '/tmp/a.ard');
    await tester.pump();
    await editMetroUncommitted(tester, c, 'metro 999');
    await tester.tap(find.text('Console'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(c.program.instances.single.boxText, 'metro 999');
    expect(c.dirty, isTrue);
  });

  testWidgets('H2: New Project prompts about an uncommitted inline edit', (
    tester,
  ) async {
    final dir = tempDir();
    final c = await pumpWindow(tester);
    c.loadProgram(metroProgram('metro 100'), '${dir.path}/main.ard');
    await tester.pump();
    await editMetroUncommitted(tester, c, 'metro 999');

    await tapMenu(tester, 'Project', 'New Project');
    await tester.enterText(find.byType(TextField).last, '${dir.path}/NewProj');
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();
    expect(
      find.text('Unsaved changes'),
      findsOneWidget,
      reason: 'the inline edit is unsaved work',
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(c.documents, hasLength(1));
    expect(c.program.instances.single.boxText, 'metro 999');
    expect(Directory('${dir.path}/NewProj').existsSync(), isFalse);
  });

  testWidgets('H3: commit after a document switch cannot corrupt the '
      'other patch', (tester) async {
    final c = await pumpWindow(tester);
    c.loadProgram(metroProgram('metro 111'), '/tmp/a.ard');
    c.loadProgram(metroProgram('metro 222'), '/tmp/b.ard');
    c.activateDocument(0);
    await tester.pump();
    await editMetroUncommitted(tester, c, 'metro 999');
    // Simulate the document changing underneath the editor
    // (the old tab-reorder bug) without committing.
    c.activateDocument(1);
    await tester.pump();
    tester.state<PatchCanvasState>(find.byType(PatchCanvas)).commitEditing();
    await tester.pump();
    expect(c.documents[1].program.instances.single.boxText, 'metro 222');
    expect(c.documents[1].dirty, isFalse);
    expect(c.documents[0].program.instances.single.boxText, 'metro 111');
    expect(c.consoleLines.join('\n'), contains('inline edit discarded'));
  });

  testWidgets('H4: closing via Save As onto a dirty open tab prompts '
      'and closes the right tab', (tester) async {
    final dir = tempDir();
    final aPath = '${dir.path}/a.ard';
    File(
      aPath,
    ).writeAsStringSync(encodeJsonLikeGson(metroProgram('metro 111').toJson()));
    final c = await pumpWindow(tester);
    c.loadProgram(metroProgram('metro 111'), aPath);
    c.addObject('toggle', const Offset(0, 80)); // A dirty
    c.loadProgram(metroProgram('metro 222'), null); // B untitled
    c.addObject('toggle', const Offset(0, 80)); // B dirty, active
    await tester.pump();
    expect(c.documents, hasLength(2));

    // Close B (second close icon): Save -> Save As onto a.ard.
    await tester.tap(find.byIcon(Icons.close).last);
    await tester.pumpAndSettle();
    expect(find.text('Unsaved changes'), findsOneWidget);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, aPath);
    await tester.tap(find.text('Save').last);
    await tester.pumpAndSettle();
    // A's unsaved changes must be named before discarding.
    expect(find.textContaining('unsaved'), findsWidgets);
    expect(find.text('Discard and Save'), findsOneWidget);
    await tester.tap(find.text('Discard and Save'));
    await settleIo(tester);

    expect(
      c.documents,
      isEmpty,
      reason: 'B closed after saving; A discarded as confirmed',
    );
    final saved = ArProgram.fromJsonString(File(aPath).readAsStringSync());
    expect(saved.instances.first.boxText, 'metro 222');
  });

  testWidgets('H5: window-close exit request prompts when dirty, '
      'exits when clean', (tester) async {
    final c = await pumpWindow(tester);
    c.loadProgram(metroProgram('metro 100'), '/tmp/a.ard');
    c.addObject('toggle', const Offset(0, 80));
    await tester.pump();
    expect(c.anyDirty, isTrue);

    final dirtyExit = tester.binding.handleRequestAppExit();
    await tester.pumpAndSettle();
    expect(find.text('Unsaved changes'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(await dirtyExit, AppExitResponse.cancel);
    expect(c.documents, hasLength(1));

    c.undo();
    await tester.pump();
    expect(c.anyDirty, isFalse);
    final cleanExit = tester.binding.handleRequestAppExit();
    await tester.pumpAndSettle();
    expect(find.text('Unsaved changes'), findsNothing);
    expect(await cleanExit, AppExitResponse.exit);
  });

  testWidgets('H6: deleting a UDO directory names dirty inner tabs '
      'and closes them', (tester) async {
    final dir = tempDir();
    final udoDir = Directory('${dir.path}/MyUdo')..createSync();
    File('${udoDir.path}/MyUdo.aud').writeAsStringSync('{}');
    final cppPath = '${udoDir.path}/MyUdo.cpp';
    File(cppPath).writeAsStringSync('void setup() {}');
    final c = await pumpWindow(tester);
    c.setProject(ArProject(dir: dir), const []);
    c.loadTextDocument(cppPath, 'void setup() {}');
    c.setActiveText('void setup() { /* edited */ }');
    await tester.pump();
    expect(c.active.dirty, isTrue);
    expect(find.text('MyUdo'), findsOneWidget);

    await tester.tap(find.text('MyUdo'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Unsaved changes in MyUdo.cpp'), findsOneWidget);
    await tester.tap(find.text('Delete').last);
    await settleIo(tester);
    expect(udoDir.existsSync(), isFalse);
    expect(
      c.documents,
      isEmpty,
      reason: 'inner text tab closed with the directory',
    );
  });

  testWidgets('H9: Put/Edit/Build menus disabled on a text tab', (
    tester,
  ) async {
    final c = await pumpWindow(tester);
    c.loadTextDocument('/tmp/x.cpp', 'hello');
    await tester.pump();

    Future<void> expectDisabled(String menu, String item) async {
      await tester.tap(find.text(menu));
      await tester.pumpAndSettle();
      final button = tester.widget<MenuItemButton>(
        find.ancestor(
          of: find.text(item),
          matching: find.byType(MenuItemButton),
        ),
      );
      expect(button.onPressed, isNull, reason: '$menu > $item disabled');
      await tester.tap(find.text(menu));
      await tester.pumpAndSettle();
    }

    await expectDisabled('Put', 'Object Box');
    await expectDisabled('Put', 'Comment Box');
    await expectDisabled('Edit', 'Select All');
    await expectDisabled('Edit', 'Paste');
    await expectDisabled('Project', 'Build');
    await expectDisabled('File', 'Export as PDF...');
    expect(c.active.program.instances, isEmpty);
    expect(c.active.program.comments, isEmpty);
  });
}
