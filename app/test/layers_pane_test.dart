// Layers tab: editor-side layer list/selection/reorder API,
// the LayersPane rows (order, labels, click/shift-click
// selection sync, drag-and-drop reorder), and the left
// sidebar's Project Explorer / Layers tabs in the main window
// (including canvas -> list selection sync).
import 'package:ardestan/ardestan.dart';
import 'package:ardestan_app/src/editor_state.dart';
import 'package:ardestan_app/src/layers_pane.dart';
import 'package:ardestan_app/src/main_window.dart';
import 'package:ardestan_app/src/patch_canvas.dart';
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

/// metro + toggle + wire + comment + image, at default z:
/// front-to-back is toggle, metro, comment, image, wire.
EditorController mixedController() {
  final c = EditorController(db: testDb())..newPatch();
  c.program.instances.addAll([
    ArInstance(
      instanceName: 'metro_0',
      className: 'metro',
      x: 100,
      y: 100,
      w: 80,
      h: 16,
      numOfInlets: 2,
      numOfOutlets: 1,
      boxText: 'metro 1000',
    ),
    ArInstance(
      instanceName: 'toggle_0',
      className: 'toggle',
      x: 100,
      y: 200,
      w: 80,
      h: 16,
      boxText: 'toggle',
    ),
  ]);
  c.program.connections.add(ArConnection('metro_0', 0, 'toggle_0', 0));
  c.program.comments.add(ArComment(x: 300, y: 100, comment: 'hello\nworld'));
  c.program.images.add(
    ArPatchImage(id: 'img_1', x: 400, y: 300, w: 100, h: 80, data: 'image_01'),
  );
  c.active.savedSnapshot = c.program.toJsonString();
  c.active.dirty = false;
  return c;
}

Future<void> pumpPane(WidgetTester tester, EditorController c) async {
  tester.view.physicalSize = const Size(800, 600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 240,
            height: 600,
            child: LayersPane(controller: c),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

Finder rowOf(String kind, int index) =>
    find.byKey(ValueKey<String>('layer-row-$kind-$index'));

bool rowHighlighted(WidgetTester tester, String kind, int index) {
  final container = tester.widget<Container>(rowOf(kind, index));
  final decoration = container.decoration! as BoxDecoration;
  return decoration.color == const Color(0xFFD6DEFF);
}

void main() {
  group('editor layer API', () {
    test('front-to-back order and readable labels', () {
      final c = mixedController();
      final items = c.layerItemsFrontToBack;
      expect(
        [for (final item in items) '${item.kind.name}[${item.index}]'],
        [
          'instance[1]',
          'instance[0]',
          'comment[0]',
          'image[0]',
          'connection[0]',
        ],
      );
      expect(
        [for (final item in items) c.layerLabel(item)],
        [
          'toggle',
          'metro 1000',
          'hello world', // newline collapsed
          'img_1',
          'metro_0[0] -> toggle_0[0]',
        ],
      );
      // Explicit z wins over the kind defaults.
      c.program.connections.single.z = 500;
      expect(c.layerItemsFrontToBack.first.kind, ArLayerKind.connection);
    });

    test('label fallbacks are never blank', () {
      final c = mixedController();
      String label(ArLayerItem item) => c.layerLabel(item);
      expect(
        label(
          const ArLayerItem(
            kind: ArLayerKind.instance,
            index: 0,
            effectiveZ: 200,
            instance: null,
          ),
        ),
        '(empty object)',
      );
      expect(
        label(
          ArLayerItem(
            kind: ArLayerKind.instance,
            index: 0,
            effectiveZ: 200,
            instance: ArInstance(instanceName: 'metro_9'),
          ),
        ),
        'metro_9',
      );
      expect(
        label(
          ArLayerItem(
            kind: ArLayerKind.comment,
            index: 0,
            effectiveZ: 200,
            comment: ArComment(comment: '  \n '),
          ),
        ),
        '(empty comment)',
      );
      expect(
        label(
          ArLayerItem(
            kind: ArLayerKind.image,
            index: 0,
            effectiveZ: 100,
            image: ArPatchImage(),
          ),
        ),
        '(unnamed image)',
      );
      expect(
        label(
          ArLayerItem(
            kind: ArLayerKind.connection,
            index: 0,
            effectiveZ: 0,
            connection: ArConnection('', 1, '', 2),
          ),
        ),
        '?[1] -> ?[2]',
      );
    });

    test('selectLayer exclusive and toggle, incl. wire', () {
      final c = mixedController();
      c.selectLayer((kind: ArLayerKind.image, index: 0));
      expect(c.selectedImages, {0});
      expect(c.isLayerSelected((kind: ArLayerKind.image, index: 0)), isTrue);

      // Plain select replaces, as on the canvas.
      c.selectLayer((kind: ArLayerKind.instance, index: 0));
      expect(c.selectedInstances, {'metro_0'});
      expect(c.selectedImages, isEmpty);

      // Toggle adds/removes without clearing the rest.
      c.selectLayer((kind: ArLayerKind.comment, index: 0), toggle: true);
      expect(c.selectedInstances, {'metro_0'});
      expect(c.selectedComments, {0});
      c.selectLayer((kind: ArLayerKind.instance, index: 0), toggle: true);
      expect(c.selectedInstances, isEmpty);
      expect(c.selectedComments, {0});

      // Wire toggle coexists with the rest; plain wire select
      // clears everything (canvas behaviour).
      c.selectLayer((kind: ArLayerKind.connection, index: 0), toggle: true);
      expect(c.selectedConnection, 0);
      expect(c.selectedComments, {0});
      c.selectLayer((kind: ArLayerKind.connection, index: 0), toggle: true);
      expect(c.selectedConnection, isNull);
      c.selectLayer((kind: ArLayerKind.connection, index: 0));
      expect(c.selectedConnection, 0);
      expect(c.selectedComments, isEmpty);

      // Out-of-range refs are ignored.
      c.selectLayer((kind: ArLayerKind.instance, index: 99));
      expect(c.selectedConnection, 0);
      expect(
        c.isLayerSelected((kind: ArLayerKind.instance, index: 99)),
        isFalse,
      );
    });

    test('reorderLayers: normalized z, dirty, undo/redo, selection kept', () {
      final c = mixedController();
      c.selectImage(0);
      final refs = <ArLayerRef>[
        (kind: ArLayerKind.connection, index: 0),
        for (final item in c.layerItemsFrontToBack)
          if (item.kind != ArLayerKind.connection) item.ref,
      ];
      expect(c.reorderLayers(refs), isTrue);
      expect(c.layerItemsFrontToBack.first.kind, ArLayerKind.connection);
      expect(c.program.connections.single.z, 50); // 5 elements, front
      expect(c.dirty, isTrue);
      expect(c.canUndo, isTrue);
      expect(c.selectedImages, {0}); // indices do not move

      c.undo();
      expect(c.layerItemsFrontToBack.last.kind, ArLayerKind.connection);
      expect(c.program.connections.single.z, isNull);
      expect(c.dirty, isFalse); // back at the saved snapshot

      c.redo();
      expect(c.layerItemsFrontToBack.first.kind, ArLayerKind.connection);
      expect(c.dirty, isTrue);
    });

    test('reorderLayers no-op and stale list add no undo entry', () {
      final c = mixedController();
      final same = [for (final item in c.layerItemsFrontToBack) item.ref];
      expect(c.reorderLayers(same), isFalse);
      expect(c.reorderLayers(same.sublist(1)), isFalse);
      expect(c.canUndo, isFalse);
      expect(c.dirty, isFalse);
    });

    test('text tab and no tab: no layers, operations no-op', () {
      final empty = EditorController(db: testDb());
      expect(empty.layerItemsFrontToBack, isEmpty);
      expect(empty.reorderLayers(const []), isFalse);
      empty.selectLayer((kind: ArLayerKind.instance, index: 0));

      final c = mixedController();
      c.loadTextDocument('/tmp/udo.cpp', 'void setup() {}');
      expect(c.active.isText, isTrue);
      expect(c.layerItemsFrontToBack, isEmpty);
      expect(c.reorderLayers(const []), isFalse);
      expect(
        c.isLayerSelected((kind: ArLayerKind.instance, index: 0)),
        isFalse,
      );
    });
  });

  group('LayersPane widget', () {
    testWidgets('rows front-first with labels and z', (tester) async {
      final c = mixedController();
      await pumpPane(tester, c);
      for (final text in [
        'toggle',
        'metro 1000',
        'hello world',
        'img_1',
        'metro_0[0] -> toggle_0[0]',
        'z 200',
        'z 100',
        'z 0',
      ]) {
        expect(find.text(text), findsWidgets, reason: text);
      }
      double dy(String kind, int index) =>
          tester.getTopLeft(rowOf(kind, index)).dy;
      expect(dy('instance', 1), lessThan(dy('instance', 0)));
      expect(dy('instance', 0), lessThan(dy('comment', 0)));
      expect(dy('comment', 0), lessThan(dy('image', 0)));
      expect(dy('image', 0), lessThan(dy('connection', 0)));
    });

    testWidgets('click selects on canvas side; canvas selection highlights', (
      tester,
    ) async {
      final c = mixedController();
      await pumpPane(tester, c);

      await tester.tap(rowOf('image', 0));
      await tester.pump();
      expect(c.selectedImages, {0});
      expect(rowHighlighted(tester, 'image', 0), isTrue);

      // Selection made elsewhere (the canvas) highlights the row.
      c.selectInstance('metro_0');
      await tester.pump();
      expect(rowHighlighted(tester, 'instance', 0), isTrue);
      expect(rowHighlighted(tester, 'image', 0), isFalse);

      c.selectConnection(0);
      await tester.pump();
      expect(rowHighlighted(tester, 'connection', 0), isTrue);
      expect(rowHighlighted(tester, 'instance', 0), isFalse);
    });

    testWidgets('shift-click toggles rows in the selection', (tester) async {
      final c = mixedController();
      await pumpPane(tester, c);
      await tester.tap(rowOf('instance', 0));
      await tester.pump();
      expect(c.selectedInstances, {'metro_0'});

      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.tap(rowOf('comment', 0));
      await tester.tap(rowOf('connection', 0));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      expect(c.selectedInstances, {'metro_0'});
      expect(c.selectedComments, {0});
      expect(c.selectedConnection, 0);
      expect(rowHighlighted(tester, 'comment', 0), isTrue);
      expect(rowHighlighted(tester, 'connection', 0), isTrue);
    });

    testWidgets('dragging the wire row to the top restacks, undoable', (
      tester,
    ) async {
      final c = mixedController();
      await pumpPane(tester, c);
      final start = tester.getCenter(rowOf('connection', 0));
      final target = tester.getCenter(rowOf('instance', 1));
      final gesture = await tester.startGesture(start);
      await tester.pump();
      // Step upward past each row so the reorder target tracks.
      final steps = 12;
      for (var i = 1; i <= steps; i++) {
        await gesture.moveTo(
          Offset(start.dx, start.dy + (target.dy - 10 - start.dy) * i / steps),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      await gesture.up();
      await tester.pumpAndSettle();

      expect(c.layerItemsFrontToBack.first.kind, ArLayerKind.connection);
      expect(c.program.connections.single.z, 50); // normalized
      expect(c.dirty, isTrue);
      expect(c.selectedConnection, 0); // drag start selected it
      expect(
        tester.getTopLeft(rowOf('connection', 0)).dy,
        lessThan(tester.getTopLeft(rowOf('instance', 1)).dy),
      );

      c.undo();
      await tester.pump();
      expect(c.layerItemsFrontToBack.last.kind, ArLayerKind.connection);
      expect(c.dirty, isFalse);
      c.redo();
      await tester.pump();
      expect(c.layerItemsFrontToBack.first.kind, ArLayerKind.connection);
    });

    testWidgets('empty states: no patch, empty patch, text file', (
      tester,
    ) async {
      final noDoc = EditorController(db: testDb());
      await pumpPane(tester, noDoc);
      expect(find.text('no patch open.'), findsWidgets);

      final emptyPatch = EditorController(db: testDb())..newPatch();
      await pumpPane(tester, emptyPatch);
      expect(find.text('no objects yet.'), findsOneWidget);

      final c = mixedController();
      c.loadTextDocument('/tmp/udo.cpp', 'void setup() {}');
      await pumpPane(tester, c);
      expect(find.text('a text file has no layers.'), findsOneWidget);
    });
  });

  group('main window sidebar tabs', () {
    testWidgets('Project Explorer / Layers tabs, selection sync both ways', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final c = mixedController();
      await tester.pumpWidget(
        MaterialApp(
          home: MainWindow(controller: c, helpNames: const []),
        ),
      );
      await tester.pump();

      expect(find.text('Project Explorer'), findsOneWidget);
      expect(find.text('Layers'), findsOneWidget);
      expect(find.text('no active project.'), findsOneWidget);
      // Layers rows are offstage until the tab is chosen.
      expect(rowOf('instance', 0), findsNothing);

      await tester.tap(find.text('Layers'));
      await tester.pump();
      expect(find.text('no active project.'), findsNothing);
      expect(rowOf('instance', 0), findsOneWidget);
      expect(find.text('metro 1000'), findsOneWidget);

      // Canvas -> list: clicking the metro box highlights its row.
      final canvasTopLeft = tester.getTopLeft(find.byType(PatchCanvas));
      await tester.tapAt(canvasTopLeft + const Offset(110, 108));
      await tester.pump();
      expect(c.selectedInstances, {'metro_0'});
      expect(rowHighlighted(tester, 'instance', 0), isTrue);

      // List -> canvas: clicking the toggle row selects it.
      await tester.tap(rowOf('instance', 1));
      await tester.pump();
      expect(c.selectedInstances, {'toggle_0'});
      expect(rowHighlighted(tester, 'instance', 1), isTrue);
      expect(rowHighlighted(tester, 'instance', 0), isFalse);

      // Back to the project tree.
      await tester.tap(find.text('Project Explorer'));
      await tester.pump();
      expect(find.text('no active project.'), findsOneWidget);
      expect(rowOf('instance', 0), findsNothing);
    });
  });
}
