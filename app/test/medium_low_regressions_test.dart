import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ardestan/ardestan.dart';
import 'package:ardestan_app/src/app_settings.dart';
import 'package:ardestan_app/src/app_state.dart';
import 'package:ardestan_app/src/assets.dart';
import 'package:ardestan_app/src/comment_dialog.dart';
import 'package:ardestan_app/src/editor_state.dart';
import 'package:ardestan_app/src/geometry.dart';
import 'package:ardestan_app/src/main_window.dart';
import 'package:ardestan_app/src/patch_canvas.dart';
import 'package:ardestan_app/src/path_dialogs.dart';
import 'package:ardestan_app/src/picker_dialogs.dart';
import 'package:ardestan_app/src/serial_monitor.dart';
import 'package:ardestan_app/src/text_editor.dart';
import 'package:ardestan_app/src/udo_wizard.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Regression tests for Medium/Low/suspected items in
/// BUG-AUDIT-20261230.md Appendix B (Flutter app).
ArClassDatabase testDb() => ArClassDatabase.fromJsonString('''
[
  {"className": "metro", "numOfInlets": 2, "numOfOutlets": 1,
   "minArgNum": 0, "maxArgNum": 1, "argTypes": ["if"]},
  {"className": "toggle", "numOfInlets": 1, "numOfOutlets": 1,
   "minArgNum": 0, "maxArgNum": 0, "argTypes": []}
]
''');

EditorController controllerWithPatch() =>
    EditorController(db: testDb())..newPatch();

class FakeBackend implements SerialBackend {
  bool _open = false;
  String? _port;
  Object? openError;
  Object? writeError;
  final StreamController<List<int>> _data =
      StreamController<List<int>>.broadcast();
  @override
  bool get isOpen => _open;
  @override
  String? get portName => _port;
  @override
  Stream<List<int>> get data => _data.stream;
  @override
  Future<void> open(String portName, int baudRate) async {
    if (openError != null) throw openError!;
    _open = true;
    _port = portName;
  }

  @override
  Future<void> close() async {
    _open = false;
    _port = null;
  }

  @override
  Future<void> write(List<int> bytes) async {
    if (writeError != null) throw writeError!;
  }

  void emitBytes(List<int> bytes) => _data.add(bytes);
  @override
  void dispose() => unawaited(_data.close());
}

Future<EditorController> pumpWindow(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1400, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final controller = EditorController(db: testDb());
  final appState = AppState(
    editor: controller,
    settings: AppSettings.inMemory(),
    helpNames: const ['metro', 'list all objects'],
  );
  await tester.pumpWidget(MaterialApp(home: MainWindow(appState: appState)));
  await tester.pump();
  return controller;
}

void main() {
  formatCompatAppTests();
  // M2/M8/M19/M18 editor core
  test('M8 copy with connection-only selection keeps clipboard', () {
    final c = controllerWithPatch();
    final a = c.addObject('metro 500', const Offset(10, 10));
    final b = c.addObject('toggle', const Offset(10, 80));
    c.addConnection(a.instanceName, 0, b.instanceName, 0);
    c.selectInstance(a.instanceName);
    expect(c.copySelected(), isTrue);
    expect(c.hasClipboard, isTrue);
    c.selectConnection(0);
    expect(c.copySelected(), isFalse);
    expect(c.hasClipboard, isTrue);
    c.cutSelected(); // deletes cord, keeps clipboard
    expect(c.program.connections, isEmpty);
    expect(c.hasClipboard, isTrue);
  });

  test('M19 mutate is transactional and no-ops pollute nothing', () {
    final c = controllerWithPatch();
    final a = c.addObject('metro 500', const Offset(10, 10));
    c.undo();
    expect(c.canRedo, isTrue);
    final depth = c.active.undoStack.length;
    // No-op edit: no undo entry, redo intact.
    c.editInstanceText(a.instanceName, 'metro 500');
    // (box was undone away; edit is a no-op either way)
    expect(c.active.undoStack.length, depth);
    expect(c.canRedo, isTrue);
    c.redo();
    expect(c.program.instances, hasLength(1));
    // Throwing mutate rolls back.
    expect(
      () => c.mutate(() {
        c.program.instances.clear();
        throw StateError('boom');
      }),
      throwsStateError,
    );
    expect(c.program.instances, hasLength(1));
  });

  test('M4/M19 empty transaction restores redo', () {
    final c = controllerWithPatch();
    c.addObject('metro 500', const Offset(10, 10));
    c.undo();
    expect(c.canRedo, isTrue);
    c.beginTransaction();
    c.endTransaction();
    expect(c.canRedo, isTrue);
    expect(c.active.undoStack, isEmpty);
  });

  test('M18 console and undo are capped', () {
    final c = controllerWithPatch();
    for (var i = 0; i < EditorController.maxConsoleLines + 50; i++) {
      c.log('line $i');
    }
    expect(c.consoleLines.length, EditorController.maxConsoleLines);
    for (var i = 0; i < EditorController.maxUndoDepth + 20; i++) {
      c.addObject('toggle', Offset(i.toDouble(), 0));
    }
    expect(c.active.undoStack.length, EditorController.maxUndoDepth);
  });

  test('M6 clampPan keeps negative-coordinate boxes reachable', () {
    final c = controllerWithPatch();
    c.addObject('metro 500', const Offset(-500, -300));
    c.pan = const Offset(600, 400);
    c.clampPan(const Size(800, 600));
    expect(c.pan.dx, 600);
    expect(c.pan.dy, 400);
  });

  test('M7 self-connection allowed by design, dangling rejected', () {
    final c = controllerWithPatch();
    final a = c.addObject('toggle', const Offset(10, 10));
    expect(c.addConnection(a.instanceName, 0, a.instanceName, 0), isTrue);
    expect(c.addConnection('ghost', 0, a.instanceName, 0), isFalse);
    expect(c.addConnection(a.instanceName, 9, a.instanceName, 0), isFalse);
  });

  // M9 path identity
  test('M9 canonical path identity and containment', () {
    expect(
      EditorController.pathKey('/tmp/proj/./main.ard'),
      EditorController.pathKey('/tmp/proj/main.ard'),
    );
    expect(
      EditorController.pathKey('/TMP/PROJ/main.ard', caseInsensitive: true),
      EditorController.pathKey('/tmp/proj/main.ard', caseInsensitive: true),
    );
    expect(
      EditorController.pathKey(
        r'C:\Proj\..\Proj\main.ard',
        caseInsensitive: true,
      ),
      EditorController.pathKey('c:/proj/main.ard', caseInsensitive: true),
    );
    expect(
      EditorController.isPathInside('/tmp/proj2/evil.ard', '/tmp/proj'),
      isFalse,
    );
    expect(
      EditorController.isPathInside('/tmp/proj/a.ard', '/tmp/proj'),
      isTrue,
    );
    final c = EditorController(db: testDb());
    c.loadProgram(ArProgram(), '/tmp/proj/main.ard');
    c.loadProgram(ArProgram(), '/tmp/proj/./main.ard');
    expect(c.documents, hasLength(1));
  });

  test('M9 patch filename policy accepts help/duplicate names', () {
    expect(isValidPatchFilename('arithmetic operators.arh'), isTrue);
    expect(isValidPatchFilename('list all objects.arh'), isTrue);
    expect(isValidPatchFilename('Metro.ard'), isTrue);
    expect(isValidPatchFilename('metro-1.ard'), isTrue);
    expect(isValidPatchFilename('stemCopy.ard'), isTrue);
    expect(isValidPatchFilename('日本語.ard'), isTrue);
    expect(isValidPatchFilename('.ard'), isFalse);
    expect(isValidPatchFilename('CON.ard'), isFalse);
    expect(isValidPatchFilename('a/b.ard'), isFalse);
    expect(isValidPatchFilename('metro.txt'), isFalse);
  });

  // M10 settings
  test('M10 one wrong-typed setting discards nothing else', () {
    final s = AppSettings.inMemory({
      'firstRunDone': 'yes',
      'explorerWidth': 'wide',
      'additionalUrls': 'not-a-list',
      'arduinoCliPath': '/opt/cli',
      'lastProjectPath': '/tmp/P/P.arp',
    });
    expect(s.firstRunDone, isFalse);
    expect(s.explorerWidth, 200);
    expect(s.additionalUrls, isEmpty);
    expect(s.arduinoCliPath, '/opt/cli');
    expect(s.lastProjectPath, '/tmp/P/P.arp');
    // Wrong-typed originals preserved verbatim, not nulled.
    final json = s.toJson();
    expect(json['firstRunDone'], 'yes');
    expect(json['additionalUrls'], 'not-a-list');
    // Setting the field replaces the preserved value.
    s.firstRunDone = true;
    expect(s.toJson()['firstRunDone'], isTrue);
  });

  test('M10 layout sizes are clamped', () {
    final s = AppSettings.inMemory({
      'explorerWidth': -500,
      'infoHeight': 100000,
      'dialogSizes': {
        'x': [-10, 99999],
      },
    });
    expect(s.explorerWidth, 120);
    expect(s.infoHeight, 600);
    expect(s.dialogSizes['x'], [80.0, 4000.0]);
  });

  // M16/L7 geometry: widths are real font metrics now
  // (TextPainter), so assert relations, not the old 0.6em/1em
  // approximation. The test font advances 1em per glyph.
  test('L7 full-width text width', () {
    expect(PatchGeometry.textWidth('あいうえお'), greaterThan(0));
    expect(
      PatchGeometry.textWidth('あいうえお'),
      greaterThan(PatchGeometry.textWidth('abc')),
    );
    // Width scales with font size.
    expect(
      PatchGeometry.textWidth('abc', 28),
      closeTo(PatchGeometry.textWidth('abc', 14) * 2, 0.001),
    );
    final size = PatchGeometry.commentSizeForText('あいうえおかきくけこ');
    expect(
      size.width,
      greaterThanOrEqualTo(PatchGeometry.textWidth('あいうえおかきくけこ')),
    );
    // NaN font size cannot produce NaN rects.
    final nan = PatchGeometry.commentSizeForText('x', size: double.nan);
    expect(nan.width.isFinite && nan.height.isFinite, isTrue);
  });

  // M15 wizard validation helpers
  test('M15 UDO filename validation', () {
    expect(udoFilenameError('CON.hpp', ['.hpp']), isNotNull);
    expect(udoFilenameError('a"b.hpp', ['.hpp']), isNotNull);
    expect(udoFilenameError('${'a' * 260}.hpp', ['.hpp']), isNotNull);
    expect(udoFilenameError('arobj_x.hpp', ['.hpp', '.h']), isNull);
    expect(udoCKeywords.contains('int'), isTrue);
  });

  // M17 parent folder
  test('M17 parentFolderOf root cases', () {
    expect(parentFolderOf(r'C:\file.ard'), r'C:\');
    expect(parentFolderOf('/file.ard'), '/');
    expect(parentFolderOf('file.ard'), '');
    expect(parentFolderOf('/tmp/proj/main.ard'), '/tmp/proj');
  });

  // L9 help name
  test('L9 help name sanitization', () {
    expect(ArdestanAssets.isSafeHelpName('metro'), isTrue);
    expect(ArdestanAssets.isSafeHelpName('list all objects'), isTrue);
    expect(ArdestanAssets.isSafeHelpName('../secret'), isFalse);
    expect(ArdestanAssets.isSafeHelpName('a/b'), isFalse);
  });

  // M20 external changes
  test('M20 external change detection', () async {
    final dir = Directory.systemTemp.createTempSync('ardestan_m20');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = '${dir.path}/main.ard';
    File(path).writeAsStringSync('{"instances":[]}');
    final c = EditorController(db: testDb());
    c.loadProgram(ArProgram(), path);
    expect(c.active.externalChanged, isFalse);
    File(path).writeAsStringSync('{"instances":[],"comments":[]}');
    expect(c.checkExternalChanges(), isTrue);
    expect(c.active.externalChanged, isTrue);
    expect(c.consoleLines.join('\n'), contains('changed on disk'));
  });

  // M11/M12 serial controller
  test('M12 non-SerialMonitorException lands in lastError', () async {
    final backend = FakeBackend()..openError = StateError('ffi boom');
    final controller = SerialMonitorController(backend: backend);
    addTearDown(controller.dispose);
    await controller.setActive(true, 'COM1'); // must not throw
    expect(controller.isOpen, isFalse);
    expect(controller.lastError, isNotNull);
    expect(controller.lastError, contains('ffi boom'));
  });

  test('M12 decoder state does not leak across sessions', () async {
    final backend = FakeBackend();
    final controller = SerialMonitorController(backend: backend);
    addTearDown(controller.dispose);
    await controller.setActive(true, 'COM1');
    backend.emitBytes([0xE3]); // first byte of あ
    await Future<void>.delayed(Duration.zero);
    await controller.setActive(false, null);
    await controller.setActive(true, 'COM2');
    backend.emitBytes([0x81, 0x82]); // would complete あ if leaked
    await Future<void>.delayed(Duration.zero);
    expect(controller.output.contains('あ'), isFalse);
  });

  test(
    'M11 output sequence advances at the cap; send reports failure',
    () async {
      final backend = FakeBackend();
      final controller = SerialMonitorController(backend: backend);
      addTearDown(controller.dispose);
      await controller.setActive(true, 'COM1');
      backend.emitBytes(utf8.encode('x' * (maxSerialOutputChars + 10)));
      await Future<void>.delayed(Duration.zero);
      final seq = controller.outputSequence;
      backend.emitBytes(utf8.encode('more data here'));
      await Future<void>.delayed(Duration.zero);
      expect(controller.outputSequence, greaterThan(seq));
      backend.writeError = StateError('write boom');
      expect(await controller.send('hello'), isFalse);
      expect(controller.lastError, contains('write boom'));
    },
  );

  // L8 highlight edges
  test('L8 prefixed and long char literals highlight as strings', () {
    String spansOf(String src) => (highlightCpp(src).children ?? [])
        .map((s) => (s as TextSpan).text ?? '')
        .join();
    for (final src in [
      r'''const char* s = u8"hello";''',
      r"""char32_t c = U'\U0001F600';""",
      r"""auto c = '\u1234';""",
      "int x = 1'000'000;",
    ]) {
      expect(spansOf(src), src);
    }
    final spans = highlightCpp(r'''u8"hi"''').children!;
    expect((spans.single as TextSpan).text, r'''u8"hi"''');
  });

  // Widget tests
  testWidgets('M1 empty inline commit cancels new and existing boxes', (
    tester,
  ) async {
    final c = await pumpWindow(tester);
    c.newPatch();
    await tester.pump();
    final state = tester.state<PatchCanvasState>(find.byType(PatchCanvas));
    state.startNewObject(const Offset(50, 50));
    await tester.pump();
    state.commitEditing();
    await tester.pump();
    expect(c.program.instances, isEmpty);
    expect(c.dirty, isFalse);

    final box = c.addObject('metro 500', const Offset(50, 50));
    await tester.pump();
    state.startEditInstance(box);
    await tester.pump();
    await tester.enterText(find.byType(TextField), '');
    state.commitEditing();
    await tester.pump();
    expect(c.program.instances.single.boxText, 'metro 500');
    expect(c.program.instances.single.valid, isTrue);
  });

  testWidgets('M3 Delete key deletes the selection', (tester) async {
    final c = await pumpWindow(tester);
    c.newPatch();
    final box = c.addObject('metro 500', const Offset(50, 50));
    c.selectInstance(box.instanceName);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pump();
    expect(c.program.instances, isEmpty);
  });

  testWidgets('M2 hovering a connection keeps multi-selection', (tester) async {
    final c = await pumpWindow(tester);
    c.newPatch();
    final a = c.addObject('metro 500', const Offset(100, 100));
    final b = c.addObject('toggle', const Offset(100, 200));
    c.addConnection(a.instanceName, 0, b.instanceName, 0);
    c.selectAll();
    await tester.pump();
    final canvas = find.byType(PatchCanvas);
    final topLeft = tester.getTopLeft(canvas);
    // Midpoint of the cord in patch coords -> screen (zoom 1, pan 0).
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: topLeft + const Offset(104, 158));
    await gesture.moveTo(topLeft + const Offset(104, 158));
    await tester.pump();
    expect(c.selectedInstances, hasLength(2));
    await gesture.removePointer();
  });

  testWidgets('L1/L2 comment dialog validates and fits small window', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(420, 500);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    ArComment? result;
    var done = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: ElevatedButton(
              onPressed: () async {
                result = await showCommentBoxDialog(
                  context,
                  initial: ArComment(x: 0, y: 0, comment: 'hi', fontSize: 14.6),
                );
                done = true;
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull); // no overflow at 420px
    // Fractional size preserved in the field.
    expect(find.text('14.6'), findsOneWidget);
    // NaN size is rejected with an inline error, dialog stays.
    final sizeField = find.widgetWithText(TextField, 'Font size');
    await tester.enterText(sizeField, 'NaN');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(done, isFalse);
    expect(find.textContaining('Font size must be'), findsOneWidget);
    await tester.enterText(sizeField, '20');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(done, isTrue);
    expect(result!.fontSize, 20);
  });

  testWidgets('L4 picker duplicate ids highlight one row', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: ElevatedButton(
              onPressed: () => showListPickerDialog(
                context,
                title: 'Pick',
                initialSelectedId: 'dup',
                items: const [
                  PickerItem(id: 'dup', label: 'first'),
                  PickerItem(id: 'dup', label: 'second'),
                ],
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    final tiles = tester.widgetList<ListTile>(find.byType(ListTile)).toList();
    expect(tiles.where((t) => t.selected), hasLength(1));
    expect(tiles.first.selected, isTrue);
  });

  testWidgets('M15 wizard blocks OK on unknown stored values', (tester) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final initial = ArClassInfo(
      className: 'myobj',
      behaviorType: 'bogusBehavior',
      isUserDefined: true,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: ElevatedButton(
              onPressed: () => showUdoWizardDialog(
                context,
                initial: initial,
                isUpdate: true,
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.textContaining('need your decision'), findsOneWidget);
    final ok = tester.widget<TextButton>(find.widgetWithText(TextButton, 'OK'));
    expect(ok.onPressed, isNull);
  });

  testWidgets('M11 serial panel state survives tab switch', (tester) async {
    final c = await pumpWindow(tester);
    c.newPatch();
    await tester.pump();
    await tester.tap(find.text('Serial Monitor'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('serial-send-field')),
      'hello board',
    );
    await tester.tap(find.text('Console'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Serial Monitor'));
    await tester.pumpAndSettle();
    expect(find.text('hello board'), findsOneWidget);
  });

  testWidgets('L8 text editor tab indents multi-line selection', (
    tester,
  ) async {
    String? latest;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TextEditorView(
            initialText: 'one\r\ntwo\r\nthree',
            onChanged: (v) => latest = v,
          ),
        ),
      ),
    );
    await tester.pump();
    final field = tester.widget<TextField>(find.byType(TextField));
    // CRLF normalised.
    expect(field.controller!.text, 'one\ntwo\nthree');
    await tester.tap(find.byType(TextField));
    field.controller!.selection = const TextSelection(
      baseOffset: 0,
      extentOffset: 7,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(latest, '\tone\n\ttwo\nthree');
  });
}

void formatCompatAppTests() {
  test('M18 log notifications coalesce per microtask turn', () async {
    final c = EditorController(db: testDb());
    var notifications = 0;
    c.addListener(() => notifications++);
    for (var i = 0; i < 100; i++) {
      c.log('line $i');
    }
    expect(c.consoleLines.length, 100);
    expect(notifications, 0);
    await Future<void>.delayed(Duration.zero);
    expect(notifications, 1);
    c.log('one more');
    await Future<void>.delayed(Duration.zero);
    expect(notifications, 2);
    c.dispose();
  });

  testWidgets('Search Objects dialog is wired with dialogSizes', (
    tester,
  ) async {
    await pumpWindow(tester);
    await tester.tap(find.text('Help'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Search Objects...'));
    await tester.pumpAndSettle();
    expect(find.text('Filter'), findsOneWidget);
    expect(find.text('metro'), findsWidgets);
    expect(find.byKey(const ValueKey('listAllObjectsResize')), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Filter'), findsNothing);
  });

  testWidgets('List All Objects opens the list patch as a help tab',
      (tester) async {
    final controller = await pumpWindow(tester);
    await tester.tap(find.text('Help'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('List All Objects'));
    // Loading the help patch is real file IO.
    for (var i = 0; i < 20 && controller.displayName == null; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(controller.displayName, 'list all objects.arh (help)');
    expect(controller.program.instances, hasLength(53));
    // Opens at the basic 1x magnification, not fit-to-window.
    expect(controller.zoom, 1.0);
  });
}
