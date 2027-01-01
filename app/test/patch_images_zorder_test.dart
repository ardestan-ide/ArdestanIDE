// Patch images + layer order (app side): editor operations
// (add/dedupe/copy/paste/duplicate/delete/undo, z-order on a
// mixed selection), image import policy (dart:ui decode,
// downscale, re-encode), and canvas interaction (topmost hit
// testing, drag move, corner resize aspect/Shift, rubber
// band, context menu).
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:ardestan/ardestan.dart';
import 'package:ardestan_app/src/editor_state.dart';
import 'package:ardestan_app/src/image_import.dart';
import 'package:ardestan_app/src/main_window.dart';
import 'package:ardestan_app/src/patch_canvas.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const pngRgba =
    'iVBORw0KGgoAAAANSUhEUgAAAAQAAAADCAYAAAC09K7GAAAAH0lEQVR4nGP4z8Dwn+E/QwMDw38GLhG5/0wMaABDAAD22AW8qXQnygAAAABJRU5ErkJggg==';
const gifTransparent =
    'R0lGODlhBAACAIEAAP8AAAD/AAAA/wAAACH5BAEAAAIALAAAAAAEAAIAAAgJAAEEECCQYICAADs=';
const webp16 =
    'UklGRi4AAABXRUJQVlA4TCIAAAAvD8ADAJkyRPQ/NhHR/wCRtk0l3L/hwdOBGMCYAKoO1H8A';
const jpeg32x16 =
    '/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAMCAgMCAgMDAwMEAwMEBQgFBQQEBQoHBwYIDAoMDAsKCwsNDhIQDQ4RDgsLEBYQERMUFRUVDA8XGBYUGBIUFRT/2wBDAQMEBAUEBQkFBQkUDQsNFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBT/wAARCAAQACADASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwCpRRRX4ef0gFFFFAH/2Q==';

ArClassDatabase testDb() => ArClassDatabase.fromJsonString('''
[
  {"className": "metro", "numOfInlets": 2, "numOfOutlets": 1,
   "minArgNum": 0, "maxArgNum": 1, "argTypes": ["if"]},
  {"className": "toggle", "numOfInlets": 1, "numOfOutlets": 1,
   "minArgNum": 0, "maxArgNum": 0, "argTypes": []}
]
''');

EditorController controllerWithPatch() {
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

ArImageData pngData() => ArImageData(mime: 'image/png', base64: pngRgba);

Future<void> pumpCanvas(
  WidgetTester tester,
  EditorController c, {
  void Function(Offset)? onInsertImage,
}) async {
  tester.view.physicalSize = const Size(800, 1000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: PatchCanvas(controller: c, onInsertImage: onInsertImage),
      ),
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
  group('editor image operations', () {
    test('addImage places, selects, dedupes; undo/redo/delete', () {
      final c = controllerWithPatch();
      final first = c.addImage(
        data: pngData(),
        at: const Offset(40, 40),
        width: 200,
        height: 150,
      );
      expect(first.id, 'img_1');
      expect(first.data, 'image_01');
      expect(c.selectedImages, {0});
      expect(c.dirty, isTrue);
      final second = c.addImage(
        data: pngData(),
        at: const Offset(400, 200),
        width: 100,
        height: 100,
        center: true,
      );
      expect(second.id, 'img_2');
      expect(second.data, 'image_01'); // identical content reused
      expect(c.program.imageData, hasLength(1));
      expect((second.x, second.y), (350, 150)); // centred on (400,200)

      c.undo();
      expect(c.program.images, hasLength(1));
      c.redo();
      expect(c.program.images, hasLength(2));

      c.selectImage(0);
      c.deleteSelected();
      expect(c.program.images.single.id, 'img_2');
      // Saved form keeps the still-referenced entry only.
      expect((c.program.toJson()['imageData'] as Map).keys, ['image_01']);
      c.undo();
      expect(c.program.images, hasLength(2));
    });

    test('copy/paste image across tabs dedupes data, fresh id', () {
      final c = controllerWithPatch();
      c.addImage(
        data: pngData(),
        at: const Offset(40, 40),
        width: 200,
        height: 150,
      );
      expect(c.copySelected(), isTrue);
      c.newPatch();
      c.paste();
      expect(c.program.images, hasLength(1));
      expect(c.program.images.single.id, 'img_1');
      expect(c.program.imageData.keys, ['image_01']);
      expect(c.selectedImages, {0});
      // Paste again into the same patch: data reused, new id,
      // sequential offset.
      c.paste();
      expect(c.program.images, hasLength(2));
      expect(c.program.images.last.id, 'img_2');
      expect(c.program.imageData, hasLength(1));
      expect(c.program.images.last.x, greaterThan(c.program.images.first.x));
      c.undo();
      expect(c.program.images, hasLength(1));
    });

    test('duplicate offsets and keeps clipboard; cut removes', () {
      final c = controllerWithPatch();
      c.addImage(
        data: pngData(),
        at: const Offset(40, 40),
        width: 200,
        height: 150,
      );
      expect(c.duplicateSelected(), isTrue);
      expect(c.program.images, hasLength(2));
      expect((c.program.images.last.x, c.program.images.last.y), (52, 48));
      expect(c.hasClipboard, isFalse); // duplicate did not set it
      expect(c.selectedImages, {1});
      c.cutSelected();
      expect(c.program.images, hasLength(1));
      expect(c.hasClipboard, isTrue);
      c.paste();
      expect(c.program.images, hasLength(2));
    });

    test('selectAll and arrow-move include images', () {
      final c = controllerWithPatch();
      c.addImage(
        data: pngData(),
        at: const Offset(40, 40),
        width: 200,
        height: 150,
      );
      c.selectAll();
      expect(c.selectedImages, {0});
      expect(c.selectedInstances, hasLength(2));
      c.moveSelectedBy(const Offset(3, -2));
      expect((c.program.images.single.x, c.program.images.single.y), (43, 38));
    });

    test('z-order on mixed selection incl. wire, undoable', () {
      final c = controllerWithPatch();
      c.addImage(
        data: pngData(),
        at: const Offset(40, 40),
        width: 200,
        height: 150,
      );
      // Image to front over the boxes.
      c.selectImage(0);
      c.applyZOrderToSelection(ZOrderAction.bringToFront);
      expect(c.program.images.single.z, 201);
      expect(c.program.layerOrder().last.kind, ArLayerKind.image);
      c.undo();
      expect(c.program.images.single.z, isNull);
      c.redo();
      expect(c.program.images.single.z, 201);
      // Wire to front over everything.
      c.selectConnection(0);
      c.applyZOrderToSelection(ZOrderAction.bringToFront);
      expect(c.program.layerOrder().last.kind, ArLayerKind.connection);
      // Box send to back under the image and wire.
      c.selectInstance('metro_0');
      c.applyZOrderToSelection(ZOrderAction.sendToBack);
      expect(c.program.layerOrder().first.kind, ArLayerKind.instance);
      // Already back: no undo entry.
      final undoDepth = c.active.undoStack.length;
      c.applyZOrderToSelection(ZOrderAction.sendToBack);
      expect(c.active.undoStack.length, undoDepth);
    });
  });

  group('image import', () {
    test('sniffing is by magic bytes', () {
      expect(sniffImageMime(base64Decode(pngRgba)), 'image/png');
      expect(sniffImageMime(base64Decode(jpeg32x16)), 'image/jpeg');
      expect(sniffImageMime(base64Decode(gifTransparent)), 'image/gif');
      expect(sniffImageMime(base64Decode(webp16)), 'image/webp');
      expect(sniffImageMime(Uint8List.fromList([1, 2, 3])), isNull);
    });

    testWidgets('small PNG/JPEG stored as-is; GIF/WebP become PNG', (
      tester,
    ) async {
      await tester.runAsync(() async {
        final png = await importImageBytes(base64Decode(pngRgba));
        expect(png.data.mime, 'image/png');
        expect(png.data.base64, pngRgba);
        expect(png.reEncoded, isFalse);
        expect((png.displayWidth, png.displayHeight), (4, 3));

        final jpeg = await importImageBytes(base64Decode(jpeg32x16));
        expect(jpeg.data.mime, 'image/jpeg');
        expect(jpeg.data.base64, jpeg32x16);
        expect((jpeg.pixelWidth, jpeg.pixelHeight), (32, 16));

        final gif = await importImageBytes(base64Decode(gifTransparent));
        expect(gif.data.mime, 'image/png');
        expect(gif.reEncoded, isTrue);
        expect((gif.pixelWidth, gif.pixelHeight), (4, 2));

        final webp = await importImageBytes(base64Decode(webp16));
        expect(webp.data.mime, 'image/png');
        expect((webp.pixelWidth, webp.pixelHeight), (16, 16));
      });
    });

    testWidgets('long edge downscaled to 1600, display capped at 400', (
      tester,
    ) async {
      await tester.runAsync(() async {
        final recorder = ui.PictureRecorder();
        final canvas = ui.Canvas(recorder);
        canvas.drawRect(
          const ui.Rect.fromLTWH(0, 0, 2000, 500),
          ui.Paint()..color = const ui.Color(0xFF336699),
        );
        final image = await recorder.endRecording().toImage(2000, 500);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        final imported = await importImageBytes(png!.buffer.asUint8List());
        expect(imported.downscaled, isTrue);
        expect((imported.pixelWidth, imported.pixelHeight), (1600, 400));
        expect((imported.displayWidth, imported.displayHeight), (400, 100));
        expect(imported.data.mime, 'image/png');
      });
    });

    testWidgets('EXIF orientation re-encodes rotated to PNG', (tester) async {
      // Insert an APP1/Exif segment (orientation 6 = rotate
      // 90 CW) after the JPEG SOI.
      final jpeg = base64Decode(jpeg32x16);
      final exif = <int>[
        0xff, 0xe1, 0x00, 0x22, // APP1, length 34
        ...'Exif\x00\x00'.codeUnits,
        0x49, 0x49, 0x2a, 0x00, 0x08, 0x00, 0x00, 0x00, // II, 42, IFD at 8
        0x01, 0x00, // one entry
        0x12, 0x01, 0x03, 0x00, 0x01, 0x00, 0x00, 0x00, // tag/type/count
        0x06, 0x00, 0x00, 0x00, // orientation 6
        0x00, 0x00, 0x00, 0x00, // next IFD
      ];
      final rotated = Uint8List.fromList([
        ...jpeg.sublist(0, 2),
        ...exif,
        ...jpeg.sublist(2),
      ]);
      expect(jpegExifOrientation(rotated), 6);
      expect(jpegExifOrientation(jpeg), 1);
      await tester.runAsync(() async {
        final imported = await importImageBytes(rotated);
        expect(imported.data.mime, 'image/png');
        expect(imported.reEncoded, isTrue);
        expect((imported.pixelWidth, imported.pixelHeight), (16, 32));
      });
    });

    testWidgets('unsupported/corrupt data throws, nothing stored', (
      tester,
    ) async {
      await tester.runAsync(() async {
        await expectLater(
          importImageBytes(Uint8List.fromList('hello'.codeUnits)),
          throwsA(isA<ImageImportException>()),
        );
        await expectLater(
          importImageBytes(
            Uint8List.fromList([0x89, 0x50, 0x4e, 0x47, 0, 0, 0, 0]),
          ),
          throwsA(isA<ImageImportException>()),
        );
      });
    });
  });

  group('canvas interaction', () {
    EditorController withImage({double? imageZ}) {
      final c = controllerWithPatch();
      c.program.images.add(
        ArPatchImage(
          id: 'img_1',
          x: 80,
          y: 80,
          w: 200,
          h: 150,
          z: imageZ,
          data: 'image_01',
        ),
      );
      c.program.imageData['image_01'] = pngData();
      return c;
    }

    testWidgets('topmost wins: box over image, image over box by z', (
      tester,
    ) async {
      // Default z: image (100) under metro box (200) at (100,100).
      var c = withImage();
      await pumpCanvas(tester, c);
      await tester.tapAt(const Offset(120, 108));
      await tester.pump();
      expect(c.selectedInstances, {'metro_0'});
      expect(c.selectedImages, isEmpty);
      // Image area away from the box selects the image.
      await tester.tapAt(const Offset(250, 200));
      await tester.pump();
      expect(c.selectedImages, {0});
      expect(c.selectedInstances, isEmpty);

      // Image brought to front covers the box click.
      c = withImage(imageZ: 300);
      await pumpCanvas(tester, c);
      await tester.tapAt(const Offset(120, 108));
      await tester.pump();
      expect(c.selectedImages, {0});
      expect(c.selectedInstances, isEmpty);
    });

    testWidgets('drag moves image; undo restores', (tester) async {
      final c = withImage();
      await pumpCanvas(tester, c);
      await tester.dragFrom(const Offset(250, 200), const Offset(30, 20));
      await tester.pump();
      expect(
        (c.program.images.single.x, c.program.images.single.y),
        (110, 100),
      );
      c.undo();
      expect((c.program.images.single.x, c.program.images.single.y), (80, 80));
    });

    testWidgets('corner resize is aspect-locked, Shift is free', (
      tester,
    ) async {
      final c = withImage();
      await pumpCanvas(tester, c);
      await tester.tapAt(const Offset(250, 200)); // select
      await tester.pump();
      // Bottom-right corner (280,230) dragged by (100,10):
      // aspect 200x150, ratio max(300/200, 160/150) = 1.5.
      await tester.dragFrom(const Offset(280, 230), const Offset(100, 10));
      await tester.pump();
      expect(
        (c.program.images.single.w, c.program.images.single.h),
        (300, 225),
      );
      expect((c.program.images.single.x, c.program.images.single.y), (80, 80));
      c.undo(); // (undo clears the selection)
      expect(
        (c.program.images.single.w, c.program.images.single.h),
        (200, 150),
      );
      await tester.tapAt(const Offset(250, 200)); // re-select
      await tester.pump();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.dragFrom(const Offset(280, 230), const Offset(100, 50));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      expect(
        (c.program.images.single.w, c.program.images.single.h),
        (300, 200),
      );
    });

    testWidgets('rubber band selects the image', (tester) async {
      final c = withImage();
      await pumpCanvas(tester, c);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.dragFrom(const Offset(50, 50), const Offset(300, 250));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      expect(c.selectedImages, {0});
      expect(c.selectedInstances, contains('metro_0'));
    });

    testWidgets('context menu: insert image, z-order, duplicate', (
      tester,
    ) async {
      final c = withImage();
      Offset? insertAt;
      await pumpCanvas(tester, c, onInsertImage: (pos) => insertAt = pos);
      await rightClick(tester, const Offset(250, 200));
      expect(find.text('Insert Image...\tCtrl+3'), findsOneWidget);
      expect(find.text('Bring to Front\tCtrl+Shift+]'), findsOneWidget);
      await tester.tap(find.text('Bring to Front\tCtrl+Shift+]'));
      await tester.pumpAndSettle();
      expect(c.program.images.single.z, 201);
      expect(c.selectedImages, {0});

      await rightClick(tester, const Offset(600, 500));
      await tester.tap(find.text('Insert Image...\tCtrl+3'));
      await tester.pumpAndSettle();
      expect(insertAt, const Offset(600, 500));

      await rightClick(tester, const Offset(250, 200));
      await tester.tap(find.text('Duplicate\tCtrl+D'));
      await tester.pumpAndSettle();
      expect(c.program.images, hasLength(2));
    });
  });

  group('menus', () {
    testWidgets('Put > Insert Image and Edit z-order items exist', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final c = controllerWithPatch();
      c.addImage(
        data: pngData(),
        at: const Offset(40, 40),
        width: 200,
        height: 150,
      );
      await tester.pumpWidget(MaterialApp(home: MainWindow(controller: c)));
      await tester.pump();
      await tester.tap(find.text('Put'));
      await tester.pumpAndSettle();
      expect(find.text('Insert Image...'), findsOneWidget);
      await tester.tap(find.text('Put')); // close menu, keep selection
      await tester.pumpAndSettle();
      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      expect(find.text('Bring to Front'), findsOneWidget);
      expect(find.text('Send to Back'), findsOneWidget);
      expect(find.text('Duplicate'), findsOneWidget);
      await tester.tap(find.text('Bring to Front'));
      await tester.pumpAndSettle();
      expect(c.program.images.single.z, 201);
    });
  });
}
