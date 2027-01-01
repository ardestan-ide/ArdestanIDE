import 'dart:io';

import 'package:ardestan/ardestan.dart';
import 'package:ardestan_app/src/editor_state.dart';
import 'package:ardestan_app/src/geometry.dart';
import 'package:ardestan_app/src/main_window.dart';
import 'package:ardestan_app/src/patch_canvas.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

ArClassDatabase testDb() {
  return ArClassDatabase.fromJsonString('''
[
  {"className": "metro", "numOfInlets": 2, "numOfOutlets": 1,
   "minArgNum": 0, "maxArgNum": 1, "argTypes": ["if"]},
  {"className": "toggle", "numOfInlets": 1, "numOfOutlets": 1,
   "minArgNum": 0, "maxArgNum": 0, "argTypes": []}
]
''');
}

void main() {
  testWidgets('main window shows menus and canvas', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final controller = EditorController(db: testDb());
    await tester.pumpWidget(
      MaterialApp(
        home: MainWindow(controller: controller, helpNames: const ['metro']),
      ),
    );
    await tester.pump();

    for (final menu in ['File', 'Edit', 'Put', 'Project', 'Tools', 'Help']) {
      expect(find.text(menu), findsOneWidget, reason: '$menu menu');
    }
    expect(find.byType(PatchCanvas), findsNothing);
    expect(controller.documents, isEmpty);
    expect(find.text('untitled.ard'), findsNothing);
    expect(find.text('no active project.'), findsWidgets);
  });

  testWidgets('adding a metro box renders and selects it', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final controller = EditorController(db: testDb())..newPatch();
    await tester.pumpWidget(
      MaterialApp(
        home: MainWindow(controller: controller, helpNames: const []),
      ),
    );
    await tester.pump();

    final instance = controller.addObject('metro 1000', const Offset(120, 90));
    await tester.pump();

    expect(instance.valid, isTrue);
    expect(instance.numOfInlets, 2);
    expect(instance.numOfOutlets, 1);
    expect(controller.program.instances, hasLength(1));
    expect(controller.selectedInstances, contains(instance.instanceName));
    expect(controller.dirty, isTrue);
    expect(find.text('untitled.ard *'), findsOneWidget);

    // Undo removes it, redo restores it.
    controller.undo();
    await tester.pump();
    expect(controller.program.instances, isEmpty);
    controller.redo();
    await tester.pump();
    expect(controller.program.instances, hasLength(1));
  });

  test('connect, copy/paste and delete via controller', () {
    final controller = EditorController(db: testDb())..newPatch();
    final metro = controller.addObject('metro 500', const Offset(10, 10));
    final toggle = controller.addObject('toggle', const Offset(10, 80));

    expect(
      controller.addConnection(metro.instanceName, 0, toggle.instanceName, 0),
      isTrue,
    );
    // Duplicate connections are rejected.
    expect(
      controller.addConnection(metro.instanceName, 0, toggle.instanceName, 0),
      isFalse,
    );
    expect(controller.program.connections, hasLength(1));

    controller.selectAll();
    controller.copySelected();
    controller.paste();
    expect(controller.program.instances, hasLength(4));
    expect(controller.program.connections, hasLength(2));

    controller.deleteSelected(); // deletes the pasted pair
    expect(controller.program.instances, hasLength(2));
    expect(controller.program.connections, hasLength(1));
  });

  test('window title is Ardestan-IDE plus the Java format', () {
    final controller = EditorController(db: testDb());
    expect(
      controller.windowTitle,
      'Ardestan-IDE \u2014 no project selected yet: '
      'no board selected@no port selected',
    );
  });

  testWidgets('inline object creation and editing, no dialog', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final controller = EditorController(db: testDb())..newPatch();
    await tester.pumpWidget(
      MaterialApp(
        home: MainWindow(controller: controller, helpNames: const []),
      ),
    );
    await tester.pump();

    // Ctrl+1 starts inline editing on the canvas.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(find.byType(TextField), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);

    await tester.enterText(find.byType(TextField), 'metro 1000');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(controller.program.instances, hasLength(1));
    expect(controller.program.instances.single.boxText, 'metro 1000');
    expect(find.byType(TextField), findsNothing);

    // Double-click the box: inline edit, Esc reverts.
    final canvasTopLeft = tester.getTopLeft(find.byType(PatchCanvas));
    final instance = controller.program.instances.single;
    final boxCenter =
        canvasTopLeft + Offset(instance.x + 30.0, instance.y + 8.0);
    await tester.tapAt(boxCenter);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(boxCenter);
    await tester.pump();
    expect(find.byType(TextField), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'toggle');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(controller.program.instances.single.boxText, 'metro 1000');
  });

  testWidgets('inline editor size equals confirmed box size', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final controller = EditorController(db: testDb())..newPatch();
    await tester.pumpWidget(
      MaterialApp(
        home: MainWindow(controller: controller, helpNames: const []),
      ),
    );
    await tester.pump();

    // Object box with inlets and outlets (metro: 2 in, 1 out).
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'metro 1000');
    await tester.pump();
    final editingSize = tester.getSize(find.byType(TextField));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    final instance = controller.program.instances.single;
    expect(instance.numOfInlets, 2);
    expect(instance.numOfOutlets, 1);
    expect(
      editingSize.width,
      closeTo(PatchGeometry.boxRect(instance).width, 0.01),
    );
    expect(
      editingSize.height,
      closeTo(PatchGeometry.boxRect(instance).height, 0.01),
    );

    // Comment box (right-click Comment Box): same, no size jump.
    tester
        .state<PatchCanvasState>(find.byType(PatchCanvas))
        .startNewComment(const Offset(50, 150));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'hello comment');
    await tester.pump();
    final commentEditingSize = tester.getSize(find.byType(TextField));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    final comment = controller.program.comments.single;
    expect(
      commentEditingSize.width,
      closeTo(PatchGeometry.commentRect(comment).width, 0.01),
    );
    expect(
      commentEditingSize.height,
      closeTo(PatchGeometry.commentRect(comment).height, 0.01),
    );
  });

  testWidgets('patch tabs switch and keep state', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final controller = EditorController(db: testDb())..newPatch();
    await tester.pumpWidget(
      MaterialApp(
        home: MainWindow(controller: controller, helpNames: const []),
      ),
    );
    await tester.pump();

    controller.addObject('metro 500', const Offset(10, 10));
    controller.loadHelpProgram(ArProgram(), 'metro');
    await tester.pump();
    expect(controller.documents, hasLength(2));
    expect(find.text('untitled.ard *'), findsOneWidget);
    expect(find.text('metro.arh (help)'), findsOneWidget);
    expect(controller.program.instances, isEmpty);

    // Opening the same help again switches, no duplicate tab.
    controller.loadHelpProgram(ArProgram(), 'metro');
    await tester.pump();
    expect(controller.documents, hasLength(2));

    await tester.tap(find.text('untitled.ard *'));
    await tester.pump();
    expect(controller.activeIndex, 0);
    expect(controller.program.instances, hasLength(1));

    controller.cycleDocument(1);
    await tester.pump();
    expect(controller.activeIndex, 1);
    controller.closeDocument(1);
    await tester.pump();
    expect(controller.documents, hasLength(1));
    expect(controller.program.instances, hasLength(1));
  });

  testWidgets('Close Project clears project and tabs', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final controller = EditorController(db: testDb())..newPatch();
    await tester.pumpWidget(
      MaterialApp(
        home: MainWindow(controller: controller, helpNames: const []),
      ),
    );
    await tester.pump();

    controller.setProject(
      ArProject(dir: Directory.systemTemp.createTempSync('ardestan_test')),
      const [],
    );
    controller.loadHelpProgram(ArProgram(), 'metro');
    controller.newPatch();
    await tester.pump();
    expect(controller.project, isNotNull);
    expect(controller.documents, hasLength(2));

    // Dirty patch: Close Project asks Save / Don't Save / Cancel.
    controller.addObject('metro 100', const Offset(10, 10));
    await tester.pump();
    expect(controller.anyDirty, isTrue);
    await tester.tap(find.text('Project'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Close Project'));
    await tester.pumpAndSettle();
    expect(find.text('Save'), findsOneWidget);
    expect(find.text("Don't Save"), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(controller.project, isNotNull);
    expect(controller.documents, hasLength(2));

    await tester.tap(find.text('Project'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Close Project'));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Don't Save"));
    await tester.pumpAndSettle();

    expect(controller.project, isNull);
    expect(controller.documents, isEmpty);
    expect(find.text('untitled.ard'), findsNothing);
    expect(find.byType(PatchCanvas), findsNothing);
    expect(find.text('no active project.'), findsWidgets);
  });
}
