// In-tab PDF rendering: the PdfViewer widget (toolbar, page
// navigation, zoom/fit, scrolling) against a fake document,
// the AttachmentTabView fallback when rendering fails, the
// File-menu Print PDF / Open PDF Externally enablement in the
// main window, and a real PDFium render of a generated PDF.
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:ardestan/ardestan.dart';
import 'package:ardestan_app/src/button_attachment.dart';
import 'package:ardestan_app/src/main_window.dart';
import 'package:ardestan_app/src/pdf_viewer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'pdf_test_fakes.dart';

Future<FakePdfDocument> pumpViewer(
  WidgetTester tester, {
  PdfViewerController? controller,
}) async {
  tester.view.physicalSize = const Size(900, 700);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final document = FakePdfDocument();
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: PdfViewer(
          bytes: Uint8List.fromList([1, 2, 3]),
          fileName: 'tutorial.pdf',
          sizeLabel: '15 B',
          loader: fakePdfLoader(document),
          controller: controller,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return document;
}

String pageFieldText(WidgetTester tester) =>
    tester.widget<TextField>(find.byType(TextField)).controller!.text;

String percentText(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(const ValueKey('pdfZoomPercent'))).data!;

bool menuItemEnabled(WidgetTester tester, String label) {
  final item = tester.widget<MenuItemButton>(
    find.ancestor(of: find.text(label), matching: find.byType(MenuItemButton)),
  );
  return item.onPressed != null;
}

void main() {
  group('PdfViewer', () {
    testWidgets('toolbar, page navigation and zoom', (tester) async {
      final document = await pumpViewer(tester);
      expect(find.text('tutorial.pdf · 15 B'), findsOneWidget);
      expect(find.text('/ 3'), findsOneWidget);
      expect(pageFieldText(tester), '1');
      expect(find.byType(RawImage), findsWidgets);
      final initialPercent = percentText(tester);
      final initialRenderWidth = document.renderWidths.first;

      // Next / previous page buttons.
      await tester.tap(find.byTooltip('Next page (PageDown)'));
      await tester.pumpAndSettle();
      expect(pageFieldText(tester), '2');
      await tester.tap(find.byTooltip('Previous page (PageUp)'));
      await tester.pumpAndSettle();
      expect(pageFieldText(tester), '1');

      // Page number field.
      await tester.enterText(find.byType(TextField), '3');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(pageFieldText(tester), '3');

      // Zoom in re-renders at a larger pixel width.
      await tester.tap(find.byTooltip('Zoom in (Ctrl+=)'));
      await tester.pumpAndSettle();
      expect(percentText(tester), isNot(initialPercent));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      expect(document.renderWidths.last, greaterThan(initialRenderWidth));

      // Fit width returns to the initial zoom; 100% is actual
      // size; Fit page fits the whole page height.
      await tester.tap(find.text('Fit width'));
      await tester.pumpAndSettle();
      expect(percentText(tester), initialPercent);
      await tester.tap(find.text('100%'));
      await tester.pumpAndSettle();
      expect(percentText(tester), '100%');
      await tester.tap(find.text('Fit page'));
      await tester.pumpAndSettle();
      expect(find.text('Fit page'), findsOneWidget);
    });

    testWidgets('scrolling updates the current page', (tester) async {
      await pumpViewer(tester);
      expect(pageFieldText(tester), '1');
      await tester.drag(find.byType(ListView), const Offset(0, -1600));
      await tester.pumpAndSettle();
      expect(pageFieldText(tester), isNot('1'));
    });

    testWidgets('zoom/page survive unmount (tab switch)', (tester) async {
      tester.view.physicalSize = const Size(900, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      Widget viewer() => MaterialApp(
        home: Scaffold(
          body: PdfViewer(
            bytes: Uint8List.fromList([1, 2, 3]),
            fileName: 'tutorial.pdf',
            sizeLabel: '15 B',
            loader: fakePdfLoader(FakePdfDocument()),
            stateKey: 424242,
          ),
        ),
      );
      await tester.pumpWidget(viewer());
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Next page (PageDown)'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Zoom in (Ctrl+=)'));
      await tester.pumpAndSettle();
      final percent = percentText(tester);
      expect(pageFieldText(tester), '2');

      // Switch away and back: a fresh viewer with the same
      // stateKey restores page and zoom.
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      await tester.pumpWidget(viewer());
      await tester.pumpAndSettle();
      expect(pageFieldText(tester), '2');
      expect(percentText(tester), percent);
    });

    testWidgets('controller zooms (Edit menu path)', (tester) async {
      final controller = PdfViewerController();
      await pumpViewer(tester, controller: controller);
      expect(controller.isAttached, isTrue);
      final initialPercent = percentText(tester);
      controller.zoomIn();
      await tester.pumpAndSettle();
      expect(percentText(tester), isNot(initialPercent));
      controller.zoomOut();
      await tester.pumpAndSettle();
      expect(percentText(tester), initialPercent);
    });
  });

  group('AttachmentTabView', () {
    testWidgets('renders in tab; toolbar Open/Print call back', (tester) async {
      tester.view.physicalSize = const Size(1000, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final (:controller, :button) = controllerWithPdfButton();
      var opened = false;
      var printed = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AttachmentTabView(
              button: button,
              data: controller.program.attachmentData[button.data],
              loader: fakePdfLoader(FakePdfDocument()),
              onOpen: () async => opened = true,
              onPrint: () async => printed = true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(PdfViewer), findsOneWidget);
      expect(find.text('Ardestan-Tutorial.pdf · 15 B'), findsOneWidget);
      await tester.tap(find.text('Open in system viewer'));
      await tester.pumpAndSettle();
      expect(opened, isTrue);
      expect(find.text('Opened in the system viewer.'), findsOneWidget);
      await tester.tap(find.text('Print'));
      await tester.pumpAndSettle();
      expect(printed, isTrue);
      expect(find.text('Sent to the printer.'), findsOneWidget);
    });

    testWidgets('falls back to the launcher when rendering fails', (
      tester,
    ) async {
      final (:controller, :button) = controllerWithPdfButton();
      var opened = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AttachmentTabView(
              button: button,
              data: controller.program.attachmentData[button.data],
              loader: failingPdfLoader(StateError('no pdfium')),
              onOpen: () async => opened = true,
              onPrint: () async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(PdfViewer), findsNothing);
      expect(find.textContaining('could not be rendered'), findsOneWidget);
      expect(find.textContaining('15 B'), findsOneWidget);
      await tester.tap(find.text('Open in system viewer'));
      await tester.pumpAndSettle();
      expect(opened, isTrue);
    });
  });

  group('main window menus', () {
    testWidgets('Print/Open PDF enabled only on the PDF tab', (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final (:controller, :button) = controllerWithPdfButton();
      await tester.pumpWidget(
        MaterialApp(
          home: MainWindow(
            controller: controller,
            helpNames: const [],
            pdfDocumentLoader: fakePdfLoader(FakePdfDocument()),
          ),
        ),
      );
      await tester.pump();

      // On the patch tab both items are disabled.
      await tester.tap(find.text('File'));
      await tester.pumpAndSettle();
      expect(menuItemEnabled(tester, 'Print PDF'), isFalse);
      expect(menuItemEnabled(tester, 'Open PDF Externally'), isFalse);
      await tester.tapAt(const Offset(700, 450));
      await tester.pumpAndSettle();

      // On the PDF tab both are enabled, and Edit > Zoom In
      // zooms the PDF.
      controller.openAttachmentTab(
        button,
        controller.program.attachmentData[button.data],
      );
      await tester.pumpAndSettle();
      expect(find.byType(PdfViewer), findsOneWidget);
      final initialPercent = percentText(tester);
      await tester.tap(find.text('File'));
      await tester.pumpAndSettle();
      expect(menuItemEnabled(tester, 'Print PDF'), isTrue);
      expect(menuItemEnabled(tester, 'Open PDF Externally'), isTrue);
      await tester.tapAt(const Offset(700, 450));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      expect(menuItemEnabled(tester, 'Zoom In'), isTrue);
      await tester.tap(find.text('Zoom In'));
      await tester.pumpAndSettle();
      expect(percentText(tester), isNot(initialPercent));
    });
  });

  group('PDFium engine', () {
    test('renders a generated PDF page to pixels', () async {
      final program = ArProgram()
        ..comments.add(
          ArComment(x: 40, y: 40, comment: 'hello pdf', fontSize: 28),
        );
      final bytes = Uint8List.fromList(
        PatchPdfGenerator.generatePdf(program, title: 'probe'),
      );
      final document = await loadPdfWithPdfium(bytes, 'probe.pdf');
      try {
        expect(document.pageCount, greaterThanOrEqualTo(1));
        final size = document.pageSize(0);
        expect(size.width, greaterThan(0));
        expect(size.height, greaterThan(0));
        final image = await document.renderPage(0, 400);
        try {
          expect(image.width, 400);
          final data = await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          );
          final pixels = data!.buffer.asUint8List();
          var nonWhite = 0;
          for (var i = 0; i < pixels.length; i += 4) {
            if (pixels[i] < 250 || pixels[i + 1] < 250 || pixels[i + 2] < 250) {
              nonWhite++;
            }
          }
          expect(nonWhite, greaterThan(0), reason: 'page should not be blank');
        } finally {
          image.dispose();
        }
      } finally {
        await document.dispose();
      }
    });

    test('rejects bytes that are not a PDF', () async {
      await expectLater(
        loadPdfWithPdfium(Uint8List.fromList([1, 2, 3]), 'junk.pdf'),
        throwsA(anything),
      );
    });
  });
}
