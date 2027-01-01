// Bent wires + jump symbol (app side): editor operations,
// undo/redo and copy/paste preservation, bend-point snapping,
// polyline hit-testing, and the canvas gestures/menus.
import 'package:ardestan/ardestan.dart';
import 'package:ardestan_app/src/editor_state.dart';
import 'package:ardestan_app/src/geometry.dart';
import 'package:ardestan_app/src/patch_canvas.dart';
import 'package:ardestan_app/src/patch_painter.dart';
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

/// metro at (100,100) -> toggle at (300,300): outlet centre
/// (104,116), inlet centre (304,300), mid height 208.
EditorController controllerWithCord() {
  final c = EditorController(db: testDb())..newPatch();
  c.program.instances.addAll([
    ArInstance(
      instanceName: 'metro_0',
      className: 'metro',
      x: 100,
      y: 100,
      w: 64,
      h: 16,
      numOfInlets: 2,
      numOfOutlets: 1,
      boxText: 'metro',
    ),
    ArInstance(
      instanceName: 'toggle_0',
      className: 'toggle',
      x: 300,
      y: 300,
      w: 64,
      h: 16,
      boxText: 'toggle',
    ),
  ]);
  c.program.connections.add(ArConnection('metro_0', 0, 'toggle_0', 0));
  return c;
}

Future<void> pumpCanvas(WidgetTester tester, EditorController c) async {
  // Tall enough that the whole context menu fits without
  // scrolling (wire items + the general items).
  tester.view.physicalSize = const Size(800, 1000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: PatchCanvas(controller: c)),
    ),
  );
  await tester.pump();
}

Future<void> rightClick(WidgetTester tester, Offset at) async {
  final gesture = await tester.createGesture(
    kind: PointerDeviceKind.mouse,
    buttons: kSecondaryMouseButton,
  );
  await gesture.down(at);
  await gesture.up();
  await tester.pumpAndSettle();
}

void main() {
  group('editor wire operations', () {
    test('orthogonal, straighten, add/delete bend, jump toggle', () {
      final c = controllerWithCord();
      final conn = c.program.connections.single;

      c.makeConnectionOrthogonal(0);
      expect(conn.points, [ArWirePoint(104, 208), ArWirePoint(304, 208)]);

      // Added on the horizontal segment, projected onto it and
      // inserted in wire order.
      expect(c.addBendPoint(0, const Offset(200, 220)), 1);
      expect(conn.points, [
        ArWirePoint(104, 208),
        ArWirePoint(200, 208),
        ArWirePoint(304, 208),
      ]);

      c.deleteBendPoint(0, 1);
      expect(conn.points, hasLength(2));

      c.toggleConnectionJump(0);
      expect(conn.jump, isTrue);

      // Straightening keeps the jump setting.
      c.straightenConnection(0);
      expect(conn.points, isEmpty);
      expect(conn.jump, isTrue);

      // Out-of-range indices are no-ops, not crashes.
      c.makeConnectionOrthogonal(9);
      c.deleteBendPoint(0, 9);
      c.toggleConnectionJump(-1);
      expect(conn.jump, isTrue);
    });

    test('undo/redo preserve points and jump', () {
      final c = controllerWithCord();
      c.makeConnectionOrthogonal(0);
      c.toggleConnectionJump(0);
      expect(c.program.connections.single.jump, isTrue);

      c.undo();
      expect(c.program.connections.single.jump, isFalse);
      expect(c.program.connections.single.points, hasLength(2));
      c.undo();
      expect(c.program.connections.single.points, isEmpty);

      c.redo();
      c.redo();
      expect(c.program.connections.single.points, [
        ArWirePoint(104, 208),
        ArWirePoint(304, 208),
      ]);
      expect(c.program.connections.single.jump, isTrue);
    });

    test('copy/paste preserves points (offset) and jump', () {
      final c = controllerWithCord();
      c.makeConnectionOrthogonal(0);
      c.toggleConnectionJump(0);
      c.selectAll();
      expect(c.copySelected(), isTrue);
      c.paste();

      expect(c.program.connections, hasLength(2));
      final pasted = c.program.connections.last;
      expect(pasted.jump, isTrue);
      // Sequential paste offset is (12, 8); bend points move
      // with the pasted boxes.
      expect(pasted.points, [ArWirePoint(116, 216), ArWirePoint(316, 216)]);
      // Deep copy: moving a pasted bend point leaves the
      // original (and the clipboard) alone.
      pasted.points.first.x = 0;
      expect(c.program.connections.first.points.first.x, 104);
    });

    test('bend handles show only on hover/selection/drag, not at rest', () {
      bool show({
        bool selected = false,
        bool both = false,
        bool hovered = false,
        bool dragging = false,
      }) => PatchPainter.shouldShowBendHandles(
        selected: selected,
        bothEndpointsSelected: both,
        hovered: hovered,
        dragging: dragging,
      );
      expect(show(), isFalse);
      expect(show(hovered: true), isTrue);
      expect(show(selected: true), isTrue);
      expect(show(both: true), isTrue);
      expect(show(dragging: true), isTrue);
    });

    test('bend-point snapping aligns with neighbours within tolerance', () {
      final neighbours = [const Offset(104, 116), const Offset(304, 208)];
      expect(
        PatchGeometry.snapBendPoint(const Offset(108, 250), neighbours, 6),
        const Offset(104, 250),
      );
      expect(
        PatchGeometry.snapBendPoint(const Offset(200, 203), neighbours, 6),
        const Offset(200, 208),
      );
      expect(
        PatchGeometry.snapBendPoint(const Offset(200, 250), neighbours, 6),
        const Offset(200, 250),
      );
    });

    test('hit distance follows the polyline, not the straight line', () {
      final c = controllerWithCord();
      c.makeConnectionOrthogonal(0);
      final polyline = PatchGeometry.wirePoints(
        c.program.connections.single,
        c.program.instances[0],
        c.program.instances[1],
      );
      // On the vertical run.
      expect(
        PatchGeometry.distanceToPolyline(const Offset(104, 160), polyline),
        0,
      );
      // On the old straight diagonal, far from the bent wire.
      expect(
        PatchGeometry.distanceToPolyline(const Offset(154, 162), polyline),
        greaterThan(40),
      );
    });
  });

  group('canvas gestures and menus', () {
    testWidgets('right-click wire menu: orthogonal, jump, straight', (
      tester,
    ) async {
      final c = controllerWithCord();
      await pumpCanvas(tester, c);
      final conn = c.program.connections.single;

      // Midpoint of the straight cord.
      await rightClick(tester, const Offset(204, 208));
      expect(find.text('Orthogonal Wire'), findsOneWidget);
      expect(find.text('Straight Wire'), findsOneWidget);
      expect(find.text('Add Bend Point'), findsOneWidget);
      expect(find.text('Jump Symbol'), findsOneWidget);
      expect(find.text('Delete Connection'), findsOneWidget);
      await tester.tap(find.text('Orthogonal Wire'));
      await tester.pumpAndSettle();
      expect(conn.points, [ArWirePoint(104, 208), ArWirePoint(304, 208)]);

      await rightClick(tester, const Offset(204, 208));
      await tester.tap(find.byType(CheckedPopupMenuItem<String>));
      await tester.pumpAndSettle();
      expect(conn.jump, isTrue);

      // The menu shows the checkmark state; tapping again
      // turns it off.
      await rightClick(tester, const Offset(204, 208));
      final jumpItem = tester.widget<CheckedPopupMenuItem<String>>(
        find.ancestor(
          of: find.text('Jump Symbol'),
          matching: find.byType(CheckedPopupMenuItem<String>),
        ),
      );
      expect(jumpItem.checked, isTrue);
      await tester.tap(find.byType(CheckedPopupMenuItem<String>));
      await tester.pumpAndSettle();
      expect(conn.jump, isFalse);

      await rightClick(tester, const Offset(204, 208));
      await tester.tap(find.text('Straight Wire'));
      await tester.pumpAndSettle();
      expect(conn.points, isEmpty);
    });

    testWidgets('right-click bend point deletes it; Add Bend Point inserts', (
      tester,
    ) async {
      final c = controllerWithCord();
      c.makeConnectionOrthogonal(0);
      await pumpCanvas(tester, c);
      final conn = c.program.connections.single;

      await rightClick(tester, const Offset(204, 208));
      await tester.tap(find.text('Add Bend Point'));
      await tester.pumpAndSettle();
      expect(conn.points, [
        ArWirePoint(104, 208),
        ArWirePoint(204, 208),
        ArWirePoint(304, 208),
      ]);

      await rightClick(tester, const Offset(204, 208));
      expect(find.text('Delete Bend Point'), findsOneWidget);
      await tester.tap(find.text('Delete Bend Point'));
      await tester.pumpAndSettle();
      expect(conn.points, [ArWirePoint(104, 208), ArWirePoint(304, 208)]);
    });

    testWidgets('double-click on a wire adds a bend point there', (
      tester,
    ) async {
      final c = controllerWithCord();
      await pumpCanvas(tester, c);
      final conn = c.program.connections.single;

      await tester.tapAt(const Offset(204, 208));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(const Offset(204, 208));
      await tester.pumpAndSettle();
      expect(conn.points, [ArWirePoint(204, 208)]);
      expect(c.selectedConnection, 0);
    });

    testWidgets('dragging a bend point moves it, with alignment snap', (
      tester,
    ) async {
      final c = controllerWithCord();
      c.makeConnectionOrthogonal(0);
      await pumpCanvas(tester, c);
      final conn = c.program.connections.single;

      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.down(const Offset(104, 208));
      await gesture.moveTo(const Offset(108, 250));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      // x snapped back to the outlet's x (within 6px), y free.
      expect(conn.points.first, ArWirePoint(104, 250));
      expect(c.selectedConnection, 0);

      // The drag is one undo step.
      c.undo();
      expect(c.program.connections.single.points.first, ArWirePoint(104, 208));
    });

    testWidgets('click selects the bent wire where it runs, not the diagonal', (
      tester,
    ) async {
      final c = controllerWithCord();
      c.makeConnectionOrthogonal(0);
      await pumpCanvas(tester, c);

      await tester.tapAt(const Offset(104, 160)); // vertical run
      await tester.pumpAndSettle();
      expect(c.selectedConnection, 0);

      await tester.tapAt(const Offset(154, 162)); // old diagonal
      await tester.pumpAndSettle();
      expect(c.selectedConnection, isNull);
    });
  });
}
