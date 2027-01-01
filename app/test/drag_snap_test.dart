// PowerPoint-style object drag snapping: left/centre/right
// and top/middle/bottom anchors snap to stationary boxes
// with guide lines; Option/Alt or Ctrl disables it during
// the drag; arrow keys move 1 unit and never snap.
import 'package:ardestan/ardestan.dart';
import 'package:ardestan_app/src/editor_state.dart';
import 'package:ardestan_app/src/geometry.dart';
import 'package:ardestan_app/src/patch_canvas.dart';
import 'package:ardestan_app/src/patch_painter.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

ArClassDatabase testDb() => ArClassDatabase.fromJsonString('''
[
  {"className": "metro", "numOfInlets": 2, "numOfOutlets": 1,
   "minArgNum": 0, "maxArgNum": 1, "argTypes": ["if"]},
  {"className": "toggle", "numOfInlets": 1, "numOfOutlets": 1,
   "minArgNum": 0, "maxArgNum": 0, "argTypes": []}
]
''');

/// Stationary metro at (100,100) 64x16; toggle dragged around.
EditorController controller() {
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

/// Drag the toggle box (grabbed at its centre) by [delta].
Future<void> dragToggle(WidgetTester tester, Offset delta) async {
  final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await gesture.down(const Offset(332, 308));
  await gesture.moveBy(delta);
  await tester.pump();
  await gesture.up();
  await tester.pump();
}

void main() {
  test('snap guide style: deep teal, dashed, not selection/invalid', () {
    expect(snapGuideColor, const Color.fromARGB(235, 14, 124, 134));
    expect(snapGuideColor, isNot(selectedColor));
    expect(snapGuideColor, isNot(invalidColor));
    expect(snapGuideDash, 6);
    expect(snapGuideGap, 4);
    expect(snapGuideWidth, 1.25);
  });

  group('snapDrag geometry', () {
    const stationary = [Rect.fromLTWH(100, 100, 64, 16)];

    test('left edge snaps, with a vertical guide', () {
      final snap = PatchGeometry.snapDrag(
        const [Rect.fromLTWH(103, 300, 64, 16)],
        stationary,
        6,
      );
      expect(snap.adjustment.dx, -3);
      expect(snap.adjustment.dy, 0);
      expect(snap.guides, hasLength(1));
      expect(snap.guides.single.vertical, isTrue);
      expect(snap.guides.single.position, 100);
    });

    test('right edge and centre snap', () {
      // Right edge 167 -> 164.
      var snap = PatchGeometry.snapDrag(
        const [Rect.fromLTWH(103, 300, 64, 16)],
        stationary,
        6,
      );
      expect(snap.adjustment.dx, -3);
      // Centre 135 -> 132 (moving left 103, width 64).
      snap = PatchGeometry.snapDrag(
        const [Rect.fromLTWH(103, 300, 32, 16)],
        stationary,
        6,
      );
      // Left 103->100 is nearer than centre 119->132, so the
      // left edge wins; use a width whose centre is nearest.
      expect(snap.adjustment.dx, -3);
      snap = PatchGeometry.snapDrag(
        const [Rect.fromLTWH(110, 300, 40, 16)],
        stationary,
        6,
      );
      expect(snap.adjustment.dx, 2); // centre 130 -> 132
      expect(snap.guides.single.position, 132);
    });

    test('top, middle and bottom snap on Y', () {
      var snap = PatchGeometry.snapDrag(
        const [Rect.fromLTWH(300, 104, 64, 16)],
        stationary,
        6,
      );
      expect(snap.adjustment.dy, -4); // top 104 -> 100
      expect(snap.guides.single.vertical, isFalse);
      expect(snap.guides.single.position, 100);
      snap = PatchGeometry.snapDrag(
        const [Rect.fromLTWH(300, 90, 64, 16)],
        stationary,
        6,
      );
      // Middle 98 -> stationary top 100 (+2) is nearest;
      // bottom 106 -> top 100 (-6) also qualifies.
      expect(snap.adjustment.dy, 2);
      expect(snap.guides.single.position, 100);
    });

    test('nothing within tolerance: no snap, no guides', () {
      final snap = PatchGeometry.snapDrag(
        const [Rect.fromLTWH(120, 300, 64, 16)],
        stationary,
        6,
      );
      expect(snap.adjustment, Offset.zero);
      expect(snap.guides, isEmpty);
    });

    test('both axes snap together; multi-box selection', () {
      final snap = PatchGeometry.snapDrag(
        const [
          Rect.fromLTWH(104, 300, 64, 16),
          Rect.fromLTWH(300, 103, 64, 16),
        ],
        stationary,
        6,
      );
      expect(snap.adjustment, const Offset(-4, -3));
      expect(snap.guides, hasLength(2));
    });

    test('nearest anchor wins', () {
      final snap = PatchGeometry.snapDrag(
        const [Rect.fromLTWH(102, 300, 64, 16)],
        const [
          Rect.fromLTWH(100, 100, 64, 16),
          Rect.fromLTWH(104, 200, 64, 16),
        ],
        6,
      );
      expect(snap.adjustment.dx, -2);
    });
  });

  group('canvas drag', () {
    testWidgets('drag near alignment snaps exactly', (tester) async {
      final c = controller();
      await pumpCanvas(tester, c);
      // Toggle 300,300 -> proposed 103,300: left edge snaps
      // to the metro's 100.
      await dragToggle(tester, const Offset(-197, 0));
      final toggle = c.program.instanceByName('toggle_0')!;
      expect(toggle.x, 100);
      expect(toggle.y, 300);
    });

    testWidgets('drag far from alignment does not snap', (tester) async {
      final c = controller();
      await pumpCanvas(tester, c);
      await dragToggle(tester, const Offset(-180, 0));
      expect(c.program.instanceByName('toggle_0')!.x, 120);
    });

    testWidgets('Alt held: no snap, fine adjustment', (tester) async {
      final c = controller();
      await pumpCanvas(tester, c);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await dragToggle(tester, const Offset(-197, 0));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      expect(c.program.instanceByName('toggle_0')!.x, 103);
    });

    testWidgets('Ctrl held: no snap, fine adjustment', (tester) async {
      final c = controller();
      await pumpCanvas(tester, c);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await dragToggle(tester, const Offset(-197, 0));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      expect(c.program.instanceByName('toggle_0')!.x, 103);
    });
  });

  test('arrow-key move (moveSelectedBy) never snaps', () {
    final c = controller();
    final toggle = c.program.instanceByName('toggle_0')!;
    toggle.x = 103;
    toggle.y = 300;
    c.selectInstance('toggle_0');
    c.moveSelectedBy(const Offset(-1, 0));
    expect(toggle.x, 102); // 1 unit, not snapped to 100
    c.moveSelectedBy(const Offset(0, 1));
    expect(toggle.y, 301);
  });
}
