// UI coverage audit additions (2027-01-02): patch zoom limits
// and anchoring, tab cycling/closing/reordering/state
// retention, and menu enablement/actions. Deliberately avoids
// areas already covered elsewhere: scroll ranges
// (patch_scroll_test), PDF zoom (pdf_viewer_test), basic tab
// tap + forward cycle (widget_test), Ctrl+Tab forward
// (low_priority_divergences_test), File/Project menu items and
// Examples submenus (main_window_flow_test), Put/Edit disabled
// on a text tab (high_bug_regressions_test H9).
import 'dart:io';
import 'dart:math' as math;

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

ArClassDatabase testDb() => ArClassDatabase.fromJsonString('''
[
  {"className": "metro", "numOfInlets": 2, "numOfOutlets": 1,
   "minArgNum": 0, "maxArgNum": 1, "argTypes": ["if"]},
  {"className": "toggle", "numOfInlets": 1, "numOfOutlets": 1,
   "minArgNum": 0, "maxArgNum": 0, "argTypes": []}
]
''');

/// Platform menu-shortcut modifier (Cmd on macOS, Ctrl else).
LogicalKeyboardKey get modKey => Platform.isMacOS
    ? LogicalKeyboardKey.metaLeft
    : LogicalKeyboardKey.controlLeft;

Future<(EditorController, AppState)> pumpWindow(
  WidgetTester tester, {
  AppSettings? settings,
  bool withPatch = false,
}) async {
  tester.view.physicalSize = const Size(1400, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final controller = EditorController(db: testDb());
  if (withPatch) controller.newPatch();
  final appState = AppState(
    editor: controller,
    settings: settings ?? AppSettings.inMemory({'firstRunDone': true}),
    helpNames: const ['metro'],
  );
  await tester.pumpWidget(MaterialApp(home: MainWindow(appState: appState)));
  await tester.pump();
  return (controller, appState);
}

Future<void> openMenu(WidgetTester tester, String menu) async {
  await tester.tap(find.text(menu));
  await tester.pumpAndSettle();
}

Future<void> tapMenuItem(WidgetTester tester, String menu, String item) async {
  await openMenu(tester, menu);
  await tester.tap(find.text(item));
  await tester.pumpAndSettle();
}

bool menuItemEnabled(WidgetTester tester, String label) {
  final button = tester.widget<MenuItemButton>(
    find.ancestor(of: find.text(label), matching: find.byType(MenuItemButton)),
  );
  return button.onPressed != null;
}

void expectOffsetClose(Offset actual, Offset expected, [double eps = 1e-9]) {
  expect(actual.dx, closeTo(expected.dx, eps), reason: 'dx of $actual');
  expect(actual.dy, closeTo(expected.dy, eps), reason: 'dy of $actual');
}

void main() {
  group('patch zoom limits', () {
    test('setZoom clamps to [0.05, 20] and zoom steps saturate', () {
      final c = EditorController(db: testDb())..newPatch();
      c.setZoom(1000);
      expect(c.zoom, 20.0);
      c.setZoom(double.infinity);
      expect(c.zoom, 20.0);
      c.setZoom(0.0001);
      expect(c.zoom, 0.05);
      c.setZoom(0);
      expect(c.zoom, 0.05);
      c.setZoom(-5);
      expect(c.zoom, 0.05);
      c.setZoom(double.negativeInfinity);
      expect(c.zoom, 0.05);

      // Repeated menu-style steps (x sqrt2) stop exactly at
      // the limits instead of overshooting or drifting.
      c.setZoom(1);
      for (var i = 0; i < 50; i++) {
        c.zoomIn();
      }
      expect(c.zoom, 20.0);
      for (var i = 0; i < 50; i++) {
        c.zoomOut();
      }
      expect(c.zoom, 0.05);

      // One step in and back out returns to the start zoom.
      c.setZoom(1);
      c.zoomIn();
      expect(c.zoom, closeTo(math.sqrt2, 1e-12));
      c.zoomOut();
      expect(c.zoom, closeTo(1.0, 1e-12));
    });

    test('anchored zoom keeps the patch point under the anchor', () {
      final c = EditorController(db: testDb())..newPatch();
      c.pan = const Offset(-30, 40);
      const anchor = Offset(400, 300);
      final patchBefore = (anchor - c.pan) / c.zoom;
      c.zoomIn(anchor);
      expectOffsetClose((anchor - c.pan) / c.zoom, patchBefore);
      c.zoomOut(anchor);
      expectOffsetClose((anchor - c.pan) / c.zoom, patchBefore);
      expectOffsetClose(c.pan, const Offset(-30, 40));

      // At the limit, further anchored zoom moves neither
      // zoom nor pan.
      c.setZoom(20);
      final panAtLimit = c.pan;
      c.zoomIn(anchor);
      expect(c.zoom, 20.0);
      expect(c.pan, panAtLimit);
      c.setZoom(0.05);
      final panAtFloor = c.pan;
      c.zoomOut(anchor);
      expect(c.zoom, 0.05);
      expect(c.pan, panAtFloor);
    });

    testWidgets('Ctrl+wheel zooms by magnitude, clamped per event', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final c = EditorController(db: testDb())..newPatch();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: PatchCanvas(controller: c)),
        ),
      );
      await tester.pump();

      Future<void> wheel(Offset delta) async {
        await tester.sendKeyDownEvent(modKey);
        await tester.sendEventToBinding(
          PointerScrollEvent(
            position: const Offset(400, 300),
            scrollDelta: delta,
          ),
        );
        await tester.sendKeyUpEvent(modKey);
        await tester.pump();
      }

      // One classic notch up: x1.1, anchored at the cursor.
      const anchor = Offset(400, 300);
      final patchBefore = (anchor - c.pan) / c.zoom;
      await wheel(const Offset(0, -100));
      expect(c.zoom, closeTo(1.1, 1e-9));
      expectOffsetClose((anchor - c.pan) / c.zoom, patchBefore, 1e-6);

      // A huge delta is clamped to two notches (x1.21), not
      // slammed to the zoom limit.
      await wheel(const Offset(0, -100000));
      expect(c.zoom, closeTo(1.1 * 1.21, 1e-9));

      // Wheel down zooms back out; a horizontal-only delta
      // still zooms; a zero delta changes nothing.
      await wheel(const Offset(0, 100));
      expect(c.zoom, closeTo(1.21, 1e-9));
      await wheel(const Offset(-100, 0));
      expect(c.zoom, closeTo(1.21 * 1.1, 1e-9));
      final panBefore = c.pan;
      await wheel(Offset.zero);
      expect(c.zoom, closeTo(1.21 * 1.1, 1e-9));
      expect(c.pan, panBefore);

      // Repeated zoom-in saturates at the limit.
      for (var i = 0; i < 60; i++) {
        await wheel(const Offset(0, -100));
      }
      expect(c.zoom, 20.0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('pinch scale zooms, no-ops at scale 0/1, clamps', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final c = EditorController(db: testDb())..newPatch();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: PatchCanvas(controller: c)),
        ),
      );
      await tester.pump();

      Future<void> pinch(double scale) async {
        await tester.sendEventToBinding(
          PointerScaleEvent(position: const Offset(400, 300), scale: scale),
        );
        await tester.pump();
      }

      await pinch(1);
      expect(c.zoom, 1.0);
      await pinch(0);
      expect(c.zoom, 1.0);
      await pinch(2);
      expect(c.zoom, 2.0);
      await pinch(1000);
      expect(c.zoom, 20.0);
      await pinch(0.000001);
      expect(c.zoom, 0.05);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Edit menu and shortcut zoom the patch, disabled '
        'with no tab', (tester) async {
      final (c, app) = await pumpWindow(tester);

      // No tab: Zoom In/Out (and Select All) are disabled.
      await openMenu(tester, 'Edit');
      expect(menuItemEnabled(tester, 'Zoom In'), isFalse);
      expect(menuItemEnabled(tester, 'Zoom Out'), isFalse);
      expect(menuItemEnabled(tester, 'Select All'), isFalse);
      await openMenu(tester, 'Edit'); // close

      c.newPatch();
      await tester.pump();
      final center = Offset(
        app.canvasSize.width / 2,
        app.canvasSize.height / 2,
      );

      // Menu Zoom In: x sqrt2 around the canvas centre.
      await tapMenuItem(tester, 'Edit', 'Zoom In');
      expect(c.zoom, closeTo(math.sqrt2, 1e-12));
      expectOffsetClose((center - c.pan) / c.zoom, center, 1e-6);
      await tapMenuItem(tester, 'Edit', 'Zoom Out');
      expect(c.zoom, closeTo(1.0, 1e-12));

      // Shortcut mod+= / mod+-.
      await tester.sendKeyDownEvent(modKey);
      await tester.sendKeyEvent(LogicalKeyboardKey.equal);
      await tester.sendKeyUpEvent(modKey);
      await tester.pump();
      expect(c.zoom, closeTo(math.sqrt2, 1e-12));
      await tester.sendKeyDownEvent(modKey);
      await tester.sendKeyEvent(LogicalKeyboardKey.minus);
      await tester.sendKeyUpEvent(modKey);
      await tester.pump();
      expect(c.zoom, closeTo(1.0, 1e-12));

      // At the limits the menu items stay enabled but the
      // zoom does not move past them.
      c.setZoom(20);
      await tester.pump();
      await tapMenuItem(tester, 'Edit', 'Zoom In');
      expect(c.zoom, 20.0);
      c.setZoom(0.05);
      await tester.pump();
      await tapMenuItem(tester, 'Edit', 'Zoom Out');
      expect(c.zoom, 0.05);
    });
  });

  group('tab switching', () {
    test('activate/cycle guards with zero or one tab', () {
      final c = EditorController(db: testDb());
      c.cycleDocument(1);
      c.cycleDocument(-1);
      c.activateDocument(0);
      c.activateDocument(-1);
      expect(c.documents, isEmpty);
      expect(c.activeIndex, 0);

      c.newPatch();
      c.cycleDocument(1);
      c.cycleDocument(-1);
      c.activateDocument(5);
      c.activateDocument(-1);
      expect(c.activeIndex, 0);
      expect(c.documents, hasLength(1));
    });

    testWidgets('Ctrl+Tab wraps forward, Ctrl+Shift+Tab wraps back', (
      tester,
    ) async {
      final (c, _) = await pumpWindow(tester);
      c.loadProgram(ArProgram(), '/tmp/a.ard');
      c.loadProgram(ArProgram(), '/tmp/b.ard');
      c.loadProgram(ArProgram(), '/tmp/c.ard');
      await tester.pump();
      expect(c.activeIndex, 2);

      Future<void> cycle({required bool reverse}) async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        if (reverse) {
          await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        if (reverse) {
          await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        }
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump();
      }

      await cycle(reverse: false);
      expect(c.activeIndex, 0, reason: 'forward wraps past the last tab');
      await cycle(reverse: true);
      expect(c.activeIndex, 2, reason: 'reverse wraps past the first tab');
      await cycle(reverse: true);
      expect(c.activeIndex, 1);
      await cycle(reverse: false);
      expect(c.activeIndex, 2);
    });

    testWidgets('each tab keeps its zoom, pan, selection and dirty mark', (
      tester,
    ) async {
      final (c, _) = await pumpWindow(tester);
      c.loadProgram(ArProgram(), '/tmp/a.ard');
      final metro = c.addObject('metro 500', const Offset(10, 10));
      c.pan = const Offset(-30, -20);
      c.setZoom(2);
      c.loadProgram(ArProgram(), '/tmp/b.ard');
      c.addObject('toggle', const Offset(10, 10));
      c.clearSelection();
      c.pan = const Offset(10, 5);
      c.setZoom(0.5);
      await tester.pump();
      expect(find.text('a.ard *'), findsOneWidget);
      expect(find.text('b.ard *'), findsOneWidget);

      await tester.tap(find.text('a.ard *'));
      await tester.pump();
      expect(c.active.patchName, 'a.ard');
      expect(c.zoom, 2.0);
      expect(c.pan, const Offset(-30, -20));
      expect(c.selectedInstances, {metro.instanceName});
      expect(c.program.instances.single.className, 'metro');

      await tester.tap(find.text('b.ard *'));
      await tester.pump();
      expect(c.active.patchName, 'b.ard');
      expect(c.zoom, 0.5);
      expect(c.pan, const Offset(10, 5));
      expect(c.selectedInstances, isEmpty);
      expect(c.program.instances.single.className, 'toggle');
    });

    testWidgets('closing tabs activates the expected neighbour', (
      tester,
    ) async {
      final (c, _) = await pumpWindow(tester);
      c.loadProgram(ArProgram(), '/tmp/a.ard');
      c.loadProgram(ArProgram(), '/tmp/b.ard');
      c.loadProgram(ArProgram(), '/tmp/c.ard');
      await tester.pump();
      expect(c.active.patchName, 'c.ard');

      // Close an inactive tab before the active one: the same
      // document stays active, its index shifts down.
      await tester.tap(find.byIcon(Icons.close).first);
      await tester.pumpAndSettle();
      expect(c.documents.map((d) => d.patchName), ['b.ard', 'c.ard']);
      expect(c.active.patchName, 'c.ard');
      expect(c.activeIndex, 1);

      // Close the active last tab: the previous tab activates.
      await tester.tap(find.byIcon(Icons.close).last);
      await tester.pumpAndSettle();
      expect(c.documents.map((d) => d.patchName), ['b.ard']);
      expect(c.active.patchName, 'b.ard');

      // Close the active first tab: the next tab activates.
      c.loadProgram(ArProgram(), '/tmp/a.ard');
      c.loadProgram(ArProgram(), '/tmp/c.ard');
      await tester.pump();
      await tester.tap(find.text('b.ard'));
      await tester.pump();
      expect(c.activeIndex, 0);
      await tester.tap(find.byIcon(Icons.close).first);
      await tester.pumpAndSettle();
      expect(c.documents.map((d) => d.patchName), ['a.ard', 'c.ard']);
      expect(c.active.patchName, 'a.ard');
      expect(c.activeIndex, 0);
    });

    testWidgets('dragging a tab reorders it and keeps the active tab', (
      tester,
    ) async {
      final (c, _) = await pumpWindow(tester);
      c.loadProgram(ArProgram(), '/tmp/a.ard');
      c.loadProgram(ArProgram(), '/tmp/b.ard');
      c.loadProgram(ArProgram(), '/tmp/c.ard');
      await tester.pump();
      await tester.tap(find.text('b.ard'));
      await tester.pump();
      expect(c.active.patchName, 'b.ard');

      final from = tester.getCenter(find.text('a.ard'));
      final to = tester.getCenter(find.text('c.ard'));
      await tester.dragFrom(from, to - from);
      await tester.pumpAndSettle();

      expect(c.documents.map((d) => d.patchName), ['b.ard', 'c.ard', 'a.ard']);
      expect(c.active.patchName, 'b.ard');
      expect(c.activeIndex, 0);
    });
  });

  group('menus', () {
    testWidgets('Edit menu enablement follows selection/clipboard/undo, '
        'and its actions run', (tester) async {
      final (c, _) = await pumpWindow(tester, withPatch: true);

      // Empty patch, no selection, empty clipboard, no undo.
      await openMenu(tester, 'Edit');
      for (final item in [
        'Undo',
        'Redo',
        'Cut',
        'Copy',
        'Paste',
        'Delete',
        'Duplicate',
        'Bring to Front',
        'Bring Forward',
        'Send Backward',
        'Send to Back',
      ]) {
        expect(menuItemEnabled(tester, item), isFalse, reason: item);
      }
      expect(menuItemEnabled(tester, 'Select All'), isTrue);
      expect(menuItemEnabled(tester, 'Zoom In'), isTrue);
      await openMenu(tester, 'Edit'); // close

      // Adding a box selects it and creates an undo entry.
      c.addObject('metro 500', const Offset(10, 10));
      await tester.pump();
      await openMenu(tester, 'Edit');
      for (final item in [
        'Undo',
        'Cut',
        'Copy',
        'Delete',
        'Duplicate',
        'Bring to Front',
        'Bring Forward',
        'Send Backward',
        'Send to Back',
      ]) {
        expect(menuItemEnabled(tester, item), isTrue, reason: item);
      }
      expect(menuItemEnabled(tester, 'Redo'), isFalse);
      expect(menuItemEnabled(tester, 'Paste'), isFalse);
      await tester.tap(find.text('Copy'));
      await tester.pumpAndSettle();
      expect(c.hasClipboard, isTrue);
      expect(c.program.instances, hasLength(1));

      // Duplicate, then Undo/Redo through the menu.
      await tapMenuItem(tester, 'Edit', 'Duplicate');
      expect(c.program.instances, hasLength(2));
      await tapMenuItem(tester, 'Edit', 'Undo');
      expect(c.program.instances, hasLength(1));
      await openMenu(tester, 'Edit');
      expect(menuItemEnabled(tester, 'Redo'), isTrue);
      await tester.tap(find.text('Redo'));
      await tester.pumpAndSettle();
      expect(c.program.instances, hasLength(2));

      // Paste adds the copied box; Delete removes the pasted
      // (selected) one.
      await tapMenuItem(tester, 'Edit', 'Paste');
      expect(c.program.instances, hasLength(3));
      await tapMenuItem(tester, 'Edit', 'Delete');
      expect(c.program.instances, hasLength(2));

      // Select All + Cut empties the patch and refills the
      // clipboard; Paste brings both boxes back.
      await tapMenuItem(tester, 'Edit', 'Select All');
      expect(c.selectedInstances, hasLength(2));
      await tapMenuItem(tester, 'Edit', 'Cut');
      expect(c.program.instances, isEmpty);
      await tapMenuItem(tester, 'Edit', 'Paste');
      expect(c.program.instances, hasLength(2));
    });

    testWidgets('Put menu: Comment Box adds, Object Box starts inline '
        'editing that Esc cancels', (tester) async {
      final (c, _) = await pumpWindow(tester, withPatch: true);

      await openMenu(tester, 'Put');
      for (final item in [
        'Object Box',
        'Comment Box',
        'Insert Image...',
        'Insert Button (Image)...',
        'Insert Button (PDF)...',
      ]) {
        expect(menuItemEnabled(tester, item), isTrue, reason: item);
      }
      await tester.tap(find.text('Comment Box'));
      await tester.pumpAndSettle();
      expect(c.program.comments, hasLength(1));
      expect(c.program.comments.single.comment, 'Enter your text here.');
      expect(c.dirty, isTrue);

      await tapMenuItem(tester, 'Put', 'Object Box');
      expect(find.byType(TextField), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.byType(TextField), findsNothing);
      expect(c.program.instances, isEmpty);
    });

    testWidgets('File menu: Close closes the active tab, Close All '
        'closes clean tabs without a prompt', (tester) async {
      final (c, _) = await pumpWindow(tester);
      c.loadProgram(ArProgram(), '/tmp/a.ard');
      c.loadProgram(ArProgram(), '/tmp/b.ard');
      c.loadProgram(ArProgram(), '/tmp/c.ard');
      await tester.pump();
      await tester.tap(find.text('b.ard'));
      await tester.pump();

      await tapMenuItem(tester, 'File', 'Close');
      expect(c.documents.map((d) => d.patchName), ['a.ard', 'c.ard']);
      expect(c.active.patchName, 'c.ard');

      await tapMenuItem(tester, 'File', 'Close All');
      expect(find.text('Unsaved changes'), findsNothing);
      expect(c.documents, isEmpty);
      expect(find.byType(PatchCanvas), findsNothing);
      expect(find.text('no active project.'), findsWidgets);
    });

    testWidgets('File menu: empty Recent Projects is disabled, New '
        'Patch without a project explains itself', (tester) async {
      final (c, _) = await pumpWindow(tester);

      await openMenu(tester, 'File');
      await tester.tap(find.text('Recent Projects'));
      await tester.pumpAndSettle();
      expect(find.text('(No Recent Projects)'), findsOneWidget);
      expect(menuItemEnabled(tester, '(No Recent Projects)'), isFalse);
      await openMenu(tester, 'File'); // close

      await tapMenuItem(tester, 'File', 'New Patch');
      expect(find.text('New Patch'), findsWidgets);
      // Dialog text plus the same line logged to the console.
      expect(find.textContaining('No project is open'), findsWidgets);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(c.documents, isEmpty);
    });

    testWidgets('Recent Projects lists seeded projects by file name; '
        'Tools and Help items are present', (tester) async {
      final settings = AppSettings.inMemory({
        'firstRunDone': true,
        'recentProjects': [
          '/tmp/Alpha/Alpha.arp',
          r'C:\Projects\Beta\Beta.arp',
        ],
      });
      await pumpWindow(tester, settings: settings, withPatch: true);

      await openMenu(tester, 'File');
      await tester.tap(find.text('Recent Projects'));
      await tester.pumpAndSettle();
      expect(find.text('(No Recent Projects)'), findsNothing);
      expect(menuItemEnabled(tester, 'Alpha.arp'), isTrue);
      expect(menuItemEnabled(tester, 'Beta.arp'), isTrue);
      await openMenu(tester, 'File'); // close

      // Presence/enablement only: tapping Tools items would
      // run arduino-cli, which a widget test must not do.
      await openMenu(tester, 'Tools');
      for (final item in [
        'Board Manager',
        'Update Core Index',
        'Library Manager',
        'Upgrade Libraries',
        'Update Library Index',
        'Select Connected Board',
        'Port',
        'Board',
      ]) {
        expect(find.text(item), findsOneWidget, reason: item);
        expect(menuItemEnabled(tester, item), isTrue, reason: item);
      }
      await openMenu(tester, 'Tools'); // close

      await openMenu(tester, 'Help');
      expect(find.text('List All Objects'), findsOneWidget);
      expect(find.text('Search Objects...'), findsOneWidget);
      if (!Platform.isMacOS) {
        // About lives in the OS app menu on macOS.
        await tester.tap(find.text('About'));
        await tester.pumpAndSettle();
        expect(find.text('About Ardestan IDE'), findsOneWidget);
        expect(find.textContaining('Version 1.0.0'), findsOneWidget);
        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();
        expect(find.text('About Ardestan IDE'), findsNothing);
      } else {
        await openMenu(tester, 'Help'); // close
      }
    });
  });
}
