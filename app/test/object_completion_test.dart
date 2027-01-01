import 'package:ardestan/ardestan.dart';
import 'package:ardestan_app/src/editor_state.dart';
import 'package:ardestan_app/src/main_window.dart';
import 'package:ardestan_app/src/patch_canvas.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

ArClassDatabase testDb() {
  return ArClassDatabase.fromJsonString('''
[
  {"className": "map", "numOfInlets": 1, "numOfOutlets": 1,
   "minArgNum": 0, "maxArgNum": 4, "argTypes": []},
  {"className": "metro", "numOfInlets": 2, "numOfOutlets": 1,
   "minArgNum": 0, "maxArgNum": 1, "argTypes": ["if"]},
  {"className": "serial_print", "numOfInlets": 1, "numOfOutlets": 0,
   "minArgNum": 0, "maxArgNum": 1, "argTypes": []},
  {"className": "serial_println", "numOfInlets": 1, "numOfOutlets": 0,
   "minArgNum": 0, "maxArgNum": 1, "argTypes": []},
  {"className": "toggle", "numOfInlets": 1, "numOfOutlets": 1,
   "minArgNum": 0, "maxArgNum": 0, "argTypes": []},
  {"className": "tone", "numOfInlets": 1, "numOfOutlets": 0,
   "minArgNum": 0, "maxArgNum": 2, "argTypes": []}
]
''');
}

Future<EditorController> pumpCanvas(WidgetTester tester) async {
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
  return controller;
}

PatchCanvasState canvasState(WidgetTester tester) =>
    tester.state<PatchCanvasState>(find.byType(PatchCanvas));

String editText(WidgetTester tester) =>
    tester.widget<TextField>(find.byType(TextField)).controller!.text;

void main() {
  testWidgets('typing filters candidates below the box, down+enter '
      'accepts, then arguments commit', (tester) async {
    final controller = await pumpCanvas(tester);
    canvasState(tester).startNewObject(const Offset(80, 80));
    await tester.pump();
    // Nothing shown before typing.
    expect(find.byKey(const Key('object-completion-list')), findsNothing);

    await tester.enterText(find.byType(TextField), 'm');
    await tester.pump();
    expect(find.byKey(const Key('object-completion-list')), findsOneWidget);
    expect(find.byKey(const Key('object-completion-map')), findsOneWidget);
    expect(find.byKey(const Key('object-completion-metro')), findsOneWidget);
    expect(find.byKey(const Key('object-completion-toggle')), findsNothing);
    // The list sits below the editor box.
    expect(
      tester.getTopLeft(find.byKey(const Key('object-completion-list'))).dy,
      greaterThanOrEqualTo(tester.getBottomLeft(find.byType(TextField)).dy),
    );

    // Down moves the highlight map -> metro; Enter accepts it
    // and keeps editing for the argument.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(editText(tester), 'metro ');
    expect(find.byType(TextField), findsOneWidget);
    expect(controller.program.instances, isEmpty);

    await tester.enterText(find.byType(TextField), 'metro 500');
    await tester.pump();
    // Arguments started: no candidate list.
    expect(find.byKey(const Key('object-completion-list')), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(controller.program.instances.single.boxText, 'metro 500');
  });

  testWidgets('up wraps, tab accepts, esc cancels the edit',
      (tester) async {
    final controller = await pumpCanvas(tester);
    canvasState(tester).startNewObject(const Offset(80, 80));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'm');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(editText(tester), 'metro ');

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.byType(TextField), findsNothing);
    expect(controller.program.instances, isEmpty);
  });

  testWidgets('clicking a candidate accepts it without committing',
      (tester) async {
    final controller = await pumpCanvas(tester);
    canvasState(tester).startNewObject(const Offset(80, 80));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'to');
    await tester.pump();
    expect(find.byKey(const Key('object-completion-toggle')), findsOneWidget);
    expect(find.byKey(const Key('object-completion-tone')), findsOneWidget);

    await tester.tap(find.byKey(const Key('object-completion-tone')));
    await tester.pump();
    expect(editText(tester), 'tone ');
    expect(find.byType(TextField), findsOneWidget);
    expect(controller.program.instances, isEmpty);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(controller.program.instances, isEmpty);
  });

  testWidgets('exact name + enter commits; substring matches follow '
      'prefix matches; comments get no list', (tester) async {
    final controller = await pumpCanvas(tester);
    canvasState(tester).startNewObject(const Offset(80, 80));
    await tester.pump();
    // 'pri' is a substring of serial_print / serial_println.
    await tester.enterText(find.byType(TextField), 'pri');
    await tester.pump();
    expect(
      find.byKey(const Key('object-completion-serial_print')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('object-completion-serial_println')),
      findsOneWidget,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();

    canvasState(tester).startNewObject(const Offset(80, 160));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'toggle');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(controller.program.instances.single.boxText, 'toggle');
    expect(find.byType(TextField), findsNothing);

    canvasState(tester).startNewComment(const Offset(80, 240));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'met');
    await tester.pump();
    expect(find.byKey(const Key('object-completion-list')), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
  });
}
