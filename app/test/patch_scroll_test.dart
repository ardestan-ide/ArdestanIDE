// Patch canvas scroll range: scrolling (wheel, right-drag
// pan, scroll bar thumb) must stop at the content edges
// plus the 40-unit margin the scroll bars use, instead of
// running a view-size past them into blank canvas (scroll
// overflow). Pan 0 -- the view a patch opens with -- is
// always inside the range, so content away from the origin
// (negative coordinates included) stays reachable.
import 'package:ardestan/ardestan.dart';
import 'package:ardestan_app/src/editor_state.dart';
import 'package:ardestan_app/src/patch_canvas.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

ArClassDatabase testDb() => ArClassDatabase.fromJsonString('''
[
  {"className": "metro", "numOfInlets": 2, "numOfOutlets": 1,
   "minArgNum": 0, "maxArgNum": 1, "argTypes": ["if"]},
  {"className": "toggle", "numOfInlets": 1, "numOfOutlets": 1,
   "minArgNum": 0, "maxArgNum": 0, "argTypes": []}
]
''');

ArInstance box(String name, int x, int y) => ArInstance(
  instanceName: name,
  className: 'metro',
  x: x,
  y: y,
  w: 64,
  h: 16,
  numOfInlets: 2,
  numOfOutlets: 1,
  boxText: 'metro',
);

/// Patch spanning (0,0)..(2000,1200): in an 800x600 view at
/// zoom 1 the scroll range is pan x in [-1240, 40] and
/// pan y in [-640, 40] (content edge + 40 margin).
EditorController largePatch() {
  final c = EditorController(db: testDb())..newPatch();
  c.program.instances.addAll([box('a', 0, 0), box('b', 1936, 1184)]);
  return c;
}

Future<void> pumpCanvas(WidgetTester tester, EditorController c) async {
  tester.view.physicalSize = const Size(800, 600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: PatchCanvas(controller: c)),
    ),
  );
  await tester.pump();
}

void main() {
  group('scroll range limits (clampPan)', () {
    test('large patch stops at both content edges + margin', () {
      final c = largePatch();
      c.pan = const Offset(10000, 10000);
      c.clampPan(const Size(800, 600));
      expect(c.pan, const Offset(40, 40));
      c.pan = const Offset(-10000, -10000);
      c.clampPan(const Size(800, 600));
      expect(c.pan, const Offset(-1240, -640));
      // Inside the range nothing moves.
      c.pan = const Offset(-600, -300);
      c.clampPan(const Size(800, 600));
      expect(c.pan, const Offset(-600, -300));
    });

    test('patch that fits keeps pan 0 and stays fully visible', () {
      final c = EditorController(db: testDb())..newPatch();
      c.program.instances.add(box('a', 100, 100));
      c.pan = Offset.zero;
      c.clampPan(const Size(800, 600));
      expect(c.pan, Offset.zero);
      // Furthest pan still shows the whole patch: right edge
      // 164 + 40 margin at the view's right side (800).
      c.pan = const Offset(10000, 10000);
      c.clampPan(const Size(800, 600));
      expect(c.pan, const Offset(596, 444));
      c.pan = const Offset(-10000, -10000);
      c.clampPan(const Size(800, 600));
      expect(c.pan, Offset.zero);
    });

    test('negative-coordinate patch stays reachable (M6)', () {
      final c = EditorController(db: testDb())..newPatch();
      c.program.instances.add(box('a', -500, -300));
      c.pan = const Offset(600, 400);
      c.clampPan(const Size(800, 600));
      expect(c.pan, const Offset(600, 400));
      c.pan = const Offset(10000, 10000);
      c.clampPan(const Size(800, 600));
      expect(c.pan, const Offset(760, 560));
      c.pan = const Offset(-10000, -10000);
      c.clampPan(const Size(800, 600));
      expect(c.pan, Offset.zero);
    });

    test('range scales with zoom', () {
      final c = largePatch();
      c.zoom = 2;
      c.pan = const Offset(10000, 10000);
      c.clampPan(const Size(800, 600));
      expect(c.pan, const Offset(80, 80));
      c.pan = const Offset(-10000, -10000);
      c.clampPan(const Size(800, 600));
      expect(c.pan, const Offset(-3280, -1880));
    });

    test('wire bend points extend the scroll range', () {
      final c = EditorController(db: testDb())..newPatch();
      c.program.instances.addAll([box('a', 0, 0), box('b', 100, 100)]);
      c.program.connections.add(
        ArConnection('a', 0, 'b', 0, points: [ArWirePoint(2000, 1200)]),
      );
      c.pan = const Offset(-10000, -10000);
      c.clampPan(const Size(800, 600));
      expect(c.pan, const Offset(-1240, -640));
    });

    test('degenerate view size leaves pan alone', () {
      final c = largePatch();
      c.pan = const Offset(123, 456);
      c.clampPan(Size.zero);
      expect(c.pan, const Offset(123, 456));
    });
  });

  group('scroll overflow (UI)', () {
    testWidgets('wheel scrolling stops at the content edges', (tester) async {
      final c = largePatch();
      await pumpCanvas(tester, c);
      // Scroll up/left far past the start of the patch.
      await tester.sendEventToBinding(
        const PointerScrollEvent(
          position: Offset(400, 300),
          scrollDelta: Offset(-100000, -100000),
        ),
      );
      await tester.pump();
      expect(c.pan, const Offset(40, 40));
      // Scroll down/right far past the end of the patch.
      await tester.sendEventToBinding(
        const PointerScrollEvent(
          position: Offset(400, 300),
          scrollDelta: Offset(100000, 100000),
        ),
      );
      await tester.pump();
      expect(c.pan, const Offset(-1240, -640));
      expect(tester.takeException(), isNull);
    });

    testWidgets('right-drag pan stops at the content edges', (tester) async {
      final c = largePatch();
      await pumpCanvas(tester, c);
      final gesture = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await gesture.down(const Offset(400, 300));
      await gesture.moveBy(const Offset(10000, 10000));
      await tester.pump();
      expect(c.pan, const Offset(40, 40));
      await gesture.moveBy(const Offset(-20000, -20000));
      await tester.pump();
      expect(c.pan, const Offset(-1240, -640));
      await gesture.up();
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    testWidgets('scroll bar thumbs stop at the content edges', (tester) async {
      final c = largePatch();
      await pumpCanvas(tester, c);
      // Horizontal thumb: bottom strip, starts near x=15 and
      // is ~308 wide. Dragging it far left pans to the start
      // edge; far right, to the end edge.
      await tester.dragFrom(const Offset(100, 595), const Offset(-10000, 0));
      await tester.pump();
      expect(c.pan.dx, 40);
      await tester.dragFrom(const Offset(100, 595), const Offset(10000, 0));
      await tester.pump();
      expect(c.pan.dx, -1240);
      // Vertical thumb: right strip, starts near y=19 and is
      // ~281 high.
      await tester.dragFrom(const Offset(795, 100), const Offset(0, -10000));
      await tester.pump();
      expect(c.pan.dy, 40);
      await tester.dragFrom(const Offset(795, 100), const Offset(0, 10000));
      await tester.pump();
      expect(c.pan.dy, -640);
      expect(tester.takeException(), isNull);
    });
  });
}
