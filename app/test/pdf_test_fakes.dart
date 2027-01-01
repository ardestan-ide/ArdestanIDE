// Shared fakes for the in-tab PDF viewer tests: a
// PdfRenderDocument that renders solid-colour pages without
// the native PDFium library, plus a minimal editor with a PDF
// button for the main-window menu test.
import 'dart:ui' as ui;

import 'package:ardestan/ardestan.dart';
import 'package:ardestan_app/src/editor_state.dart';
import 'package:ardestan_app/src/pdf_viewer.dart';
import 'package:flutter/material.dart';

class FakePdfDocument implements PdfRenderDocument {
  FakePdfDocument({this.pageCount = 3, this.pageSizePt = const Size(612, 792)});

  @override
  final int pageCount;
  final Size pageSizePt;

  /// Pixel widths renderPage was called with, in order.
  final List<int> renderWidths = [];
  bool disposed = false;

  @override
  Size pageSize(int index) => pageSizePt;

  @override
  Future<ui.Image> renderPage(int index, int pixelWidth) async {
    renderWidths.add(pixelWidth);
    final pixelHeight = (pixelWidth * pageSizePt.height / pageSizePt.width)
        .round();
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawRect(
      Rect.fromLTWH(0, 0, pixelWidth.toDouble(), pixelHeight.toDouble()),
      Paint()..color = Colors.primaries[index % Colors.primaries.length],
    );
    final picture = recorder.endRecording();
    final image = await picture.toImage(pixelWidth, pixelHeight);
    picture.dispose();
    return image;
  }

  @override
  Future<void> dispose() async {
    disposed = true;
  }
}

PdfDocumentLoader fakePdfLoader(FakePdfDocument document) =>
    (bytes, sourceName) async => document;

PdfDocumentLoader failingPdfLoader(Object error) =>
    (bytes, sourceName) async => throw error;

ArClassDatabase pdfTestDb() => ArClassDatabase.fromJsonString('''
[
  {"className": "metro", "numOfInlets": 2, "numOfOutlets": 1,
   "minArgNum": 0, "maxArgNum": 1, "argTypes": ["if"]}
]
''');

/// Editor with one patch carrying a PDF button (not yet opened).
({EditorController controller, ArPatchButton button})
controllerWithPdfButton() {
  final controller = EditorController(db: pdfTestDb())..newPatch();
  final button = controller.addButton(
    data: ArAttachmentData(
      mime: 'application/pdf',
      base64: 'JVBERi0xLjQKJSVFT0YK', // "%PDF-1.4\n%%EOF\n"
    ),
    kind: ArPatchButton.kindPdf,
    label: 'Open the tutorial (PDF)',
    fileName: 'Ardestan-Tutorial.pdf',
    at: const Offset(40, 200),
  );
  return (controller: controller, button: button);
}
