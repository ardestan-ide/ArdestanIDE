// Button annotations (app side): editor operations
// (add/dedupe/copy/paste/duplicate/delete/undo, z-order,
// layers label), canvas interaction (double-click opens,
// context-menu Open / Insert Button items, corner resize),
// the image popup dialog, the PDF attachment tab, and the
// OS print/open command construction.
import 'dart:convert';

import 'package:ardestan/ardestan.dart';
import 'package:ardestan_app/src/button_attachment.dart';
import 'package:ardestan_app/src/editor_state.dart';
import 'package:ardestan_app/src/main_window.dart';
import 'package:ardestan_app/src/patch_canvas.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'pdf_test_fakes.dart';

const pngRgba =
    'iVBORw0KGgoAAAANSUhEUgAAAAQAAAADCAYAAAC09K7GAAAAH0lEQVR4nGP4z8Dwn+E/QwMDw38GLhG5/0wMaABDAAD22AW8qXQnygAAAABJRU5ErkJggg==';
const pdfBase64 = 'JVBERi0xLjQKJSVFT0YK'; // "%PDF-1.4\n%%EOF\n"

ArClassDatabase testDb() => ArClassDatabase.fromJsonString('''
[
  {"className": "metro", "numOfInlets": 2, "numOfOutlets": 1,
   "minArgNum": 0, "maxArgNum": 1, "argTypes": ["if"]}
]
''');

EditorController controllerWithPatch() {
  final c = EditorController(db: testDb())..newPatch();
  c.program.instances.add(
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
  );
  return c;
}

ArAttachmentData pngAttachment() =>
    ArAttachmentData(mime: 'image/png', base64: pngRgba);
ArAttachmentData pdfAttachment() =>
    ArAttachmentData(mime: 'application/pdf', base64: pdfBase64);

ArPatchButton addPdfButton(EditorController c) => c.addButton(
  data: pdfAttachment(),
  kind: ArPatchButton.kindPdf,
  label: 'Open the tutorial (PDF)',
  fileName: 'Ardestan-Tutorial.pdf',
  at: const Offset(40, 200),
);

Future<void> pumpCanvas(
  WidgetTester tester,
  EditorController c, {
  void Function(ArPatchButton)? onOpenButton,
  void Function(Offset)? onInsertButtonImage,
  void Function(Offset)? onInsertButtonPdf,
}) async {
  tester.view.physicalSize = const Size(800, 1000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: PatchCanvas(
          controller: c,
          onOpenButton: onOpenButton,
          onInsertButtonImage: onInsertButtonImage,
          onInsertButtonPdf: onInsertButtonPdf,
        ),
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
  group('editor button operations', () {
    test('addButton places 200x28, selects, dedupes; undo/delete', () {
      final c = controllerWithPatch();
      final first = c.addButton(
        data: pngAttachment(),
        kind: ArPatchButton.kindImage,
        label: 'Show circuit diagram',
        fileName: 'circuit.png',
        at: const Offset(40, 40),
      );
      expect(first.id, 'btn_1');
      expect((first.w, first.h), (200, 28));
      expect(first.data, 'attachment_01');
      expect(c.selectedButtons, {0});
      expect(c.dirty, isTrue);
      final second = c.addButton(
        data: pngAttachment(),
        kind: ArPatchButton.kindImage,
        label: 'Again',
        fileName: 'circuit.png',
        at: const Offset(400, 200),
        center: true,
      );
      expect(second.id, 'btn_2');
      expect(second.data, 'attachment_01'); // identical content reused
      expect(c.program.attachmentData, hasLength(1));
      expect((second.x, second.y), (300, 186)); // centred on (400,200)

      c.undo();
      expect(c.program.buttons, hasLength(1));
      c.redo();
      expect(c.program.buttons, hasLength(2));

      c.selectButton(0);
      c.deleteSelected();
      expect(c.program.buttons.single.id, 'btn_2');
      c.undo();
      expect(c.program.buttons, hasLength(2));
    });

    test('copy/paste/duplicate button, fresh id, deduped data', () {
      final c = controllerWithPatch();
      addPdfButton(c);
      expect(c.copySelected(), isTrue);
      c.paste();
      expect(c.program.buttons, hasLength(2));
      expect(c.program.buttons.last.id, 'btn_2');
      expect(c.program.buttons.last.data, 'attachment_01');
      expect(c.program.attachmentData, hasLength(1));
      expect(c.selectedButtons, {1});

      expect(c.duplicateSelected(), isTrue);
      expect(c.program.buttons, hasLength(3));
      expect(c.program.buttons.map((b) => b.id).toSet(), hasLength(3));
    });

    test('z-order and layers label include buttons', () {
      final c = controllerWithPatch();
      addPdfButton(c);
      // Frontmost at the defaults (button over the box).
      expect(c.layerItemsFrontToBack.first.kind, ArLayerKind.button);
      expect(
        c.layerLabel(c.layerItemsFrontToBack.first),
        'Button: Open the tutorial (PDF)',
      );
      c.selectButton(0);
      c.applyZOrderToSelection(ZOrderAction.sendToBack);
      expect(c.layerItemsFrontToBack.last.kind, ArLayerKind.button);
      c.undo();
      expect(c.layerItemsFrontToBack.first.kind, ArLayerKind.button);
    });

    test('openAttachmentTab dedupes and snapshots', () {
      final c = controllerWithPatch();
      final button = addPdfButton(c);
      c.openAttachmentTab(button, c.program.attachmentData[button.data]);
      expect(c.documents, hasLength(2));
      expect(c.active.isAttachment, isTrue);
      expect(c.active.patchName, 'Ardestan-Tutorial.pdf');
      expect(c.active.dirty, isFalse);
      // Patch editing is inert on the attachment tab.
      expect(c.hasSelection, isFalse);
      c.selectAll();
      expect(c.selectedButtons, isEmpty);

      c.activateDocument(0);
      c.openAttachmentTab(button, c.program.attachmentData[button.data]);
      expect(c.documents, hasLength(2)); // switched, not duplicated
      expect(c.active.isAttachment, isTrue);
    });
  });

  group('canvas button interaction', () {
    testWidgets('double-click opens, drag moves, corner resizes', (
      tester,
    ) async {
      final c = controllerWithPatch();
      final button = addPdfButton(c); // at (40,200), 200x28
      ArPatchButton? opened;
      await pumpCanvas(tester, c, onOpenButton: (b) => opened = b);

      // Double-click the button centre.
      await tester.tapAt(const Offset(140, 214));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tapAt(const Offset(140, 214));
      await tester.pump();
      expect(opened?.id, button.id);
      expect(c.selectedButtons, {0});

      // Drag moves it.
      await tester.dragFrom(const Offset(140, 214), const Offset(30, 20));
      await tester.pump();
      expect((button.x, button.y), (70, 220));

      // Corner resize (bottom-right handle), free aspect,
      // min 60x20.
      await tester.dragFrom(
        Offset(button.x + button.w.toDouble(), button.y + button.h.toDouble()),
        const Offset(50, 12),
      );
      await tester.pump();
      expect((button.w, button.h), (250, 40));
      await tester.dragFrom(
        Offset(button.x + button.w.toDouble(), button.y + button.h.toDouble()),
        const Offset(-500, -500),
      );
      await tester.pump();
      expect((button.w, button.h), (60, 20));
    });

    testWidgets('context menu: Open + Insert Button items', (tester) async {
      final c = controllerWithPatch();
      addPdfButton(c);
      ArPatchButton? opened;
      Offset? insertImageAt;
      Offset? insertPdfAt;
      await pumpCanvas(
        tester,
        c,
        onOpenButton: (b) => opened = b,
        onInsertButtonImage: (at) => insertImageAt = at,
        onInsertButtonPdf: (at) => insertPdfAt = at,
      );
      await rightClick(tester, const Offset(140, 214));
      expect(find.text('Open Document (PDF)'), findsOneWidget);
      expect(find.text('Insert Button (Image)...'), findsOneWidget);
      expect(find.text('Insert Button (PDF)...'), findsOneWidget);
      await tester.tap(find.text('Open Document (PDF)'));
      await tester.pumpAndSettle();
      expect(opened?.label, 'Open the tutorial (PDF)');

      await rightClick(tester, const Offset(500, 500));
      await tester.tap(find.text('Insert Button (Image)...'));
      await tester.pumpAndSettle();
      expect(insertImageAt, const Offset(500, 500));

      await rightClick(tester, const Offset(500, 500));
      await tester.tap(find.text('Insert Button (PDF)...'));
      await tester.pumpAndSettle();
      expect(insertPdfAt, const Offset(500, 500));
    });
  });

  group('opening attachments', () {
    testWidgets('image dialog shows image, Print and Close', (tester) async {
      final c = controllerWithPatch();
      final button = c.addButton(
        data: pngAttachment(),
        kind: ArPatchButton.kindImage,
        label: 'Show circuit diagram',
        fileName: 'circuit.png',
        at: const Offset(40, 40),
      );
      var printed = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showButtonImageDialog(
                  context,
                  button: button,
                  data: c.program.attachmentData[button.data],
                  onPrint: () async => printed = true,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('Show circuit diagram'), findsOneWidget);
      expect(find.byType(Image), findsOneWidget);
      await tester.tap(find.text('Print'));
      await tester.pumpAndSettle();
      expect(printed, isTrue);
      expect(find.text('Sent to the printer.'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsNothing);
    });

    testWidgets('pdf tab in the main window', (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final c = controllerWithPatch();
      final button = addPdfButton(c);
      await tester.pumpWidget(
        MaterialApp(
          home: MainWindow(
            controller: c,
            helpNames: const [],
            pdfDocumentLoader: fakePdfLoader(FakePdfDocument()),
          ),
        ),
      );
      await tester.pump();
      // Put menu carries both insert items.
      await tester.tap(find.text('Put'));
      await tester.pumpAndSettle();
      expect(find.text('Insert Button (Image)...'), findsOneWidget);
      expect(find.text('Insert Button (PDF)...'), findsOneWidget);
      await tester.tapAt(const Offset(700, 450)); // dismiss menu
      await tester.pumpAndSettle();

      c.openAttachmentTab(button, c.program.attachmentData[button.data]);
      await tester.pumpAndSettle();
      // The PDF renders in the tab, with Open/Print in the
      // viewer toolbar (and in the File menu).
      expect(find.text('Ardestan-Tutorial.pdf'), findsWidgets);
      expect(find.text('Open in system viewer'), findsOneWidget);
      expect(find.text('Print'), findsOneWidget);
      expect(find.textContaining('15 B'), findsOneWidget);
      expect(find.byType(RawImage), findsWidgets);
    });

    test('print/open commands per OS', () {
      void check(
        ({String executable, List<String> arguments}) command,
        String executable,
        List<String> arguments,
      ) {
        expect(command.executable, executable);
        expect(command.arguments, arguments);
      }

      check(
        printCommand(r'C:\tmp\a.png', isPdf: false, operatingSystem: 'windows'),
        'mspaint',
        ['/pt', r'C:\tmp\a.png'],
      );
      final pdfPrint = printCommand(
        r'C:\tmp\a.pdf',
        isPdf: true,
        operatingSystem: 'windows',
      );
      expect(pdfPrint.executable, 'powershell');
      expect(pdfPrint.arguments.last, contains('-Verb Print'));
      check(
        printCommand('/tmp/a.pdf', isPdf: true, operatingSystem: 'macos'),
        'lpr',
        ['/tmp/a.pdf'],
      );
      check(
        printCommand('/tmp/a.png', isPdf: false, operatingSystem: 'linux'),
        'lpr',
        ['/tmp/a.png'],
      );
      expect(
        openCommand(r'C:\tmp\a.pdf', operatingSystem: 'windows').executable,
        'cmd',
      );
      check(openCommand('/tmp/a.pdf', operatingSystem: 'macos'), 'open', [
        '/tmp/a.pdf',
      ]);
      check(openCommand('/tmp/a.pdf', operatingSystem: 'linux'), 'xdg-open', [
        '/tmp/a.pdf',
      ]);
    });

    test('attachment bytes / temp file name', () {
      expect(attachmentBytes(pdfAttachment()), base64Decode(pdfBase64));
      expect(attachmentBytes(null), isNull);
      expect(
        attachmentBytes(
          ArAttachmentData(mime: 'application/pdf', base64: '!!'),
        ),
        isNull,
      );
      final button = ArPatchButton(
        kind: ArPatchButton.kindPdf,
        fileName: r'../../evil:name.pdf',
      );
      expect(attachmentTempFileName(button, pdfAttachment()), 'evil_name.pdf');
      expect(
        attachmentTempFileName(
          ArPatchButton(kind: ArPatchButton.kindPdf),
          pdfAttachment(),
        ),
        'attachment.pdf',
      );
    });
  });
}
