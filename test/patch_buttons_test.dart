// Button annotations: .ard format (buttons/attachmentData,
// canonical key order and omission, de-duplication/pruning,
// missing-data placeholders), layer order/z, PDF export
// (button drawing + appended attachment pages), and that the
// generator/validator ignore buttons.
import 'dart:convert';
import 'dart:io';

import 'package:ardestan/ardestan.dart';
import 'package:test/test.dart';

// Tiny real 4x3 RGBA PNG (same fixture as the patch-image tests).
const pngRgba =
    'iVBORw0KGgoAAAANSUhEUgAAAAQAAAADCAYAAAC09K7GAAAAH0lEQVR4nGP4z8Dwn+E/QwMDw38GLhG5/0wMaABDAAD22AW8qXQnygAAAABJRU5ErkJggg==';
const pdfBase64 = 'JVBERi0xLjQKJSVFT0YK'; // "%PDF-1.4\n%%EOF\n"

ArInstance box(String name, {double? z}) => ArInstance(
      instanceName: name,
      className: 'metro',
      x: 0,
      y: 0,
      w: 64,
      h: 16,
      numOfInlets: 2,
      numOfOutlets: 1,
      boxText: 'metro',
      z: z,
    );

ArPatchButton button(
  String id, {
  String kind = ArPatchButton.kindImage,
  String data = 'attachment_01',
  String label = 'Show circuit diagram',
  double? z,
}) =>
    ArPatchButton(
      id: id,
      x: 40,
      y: 40,
      w: 200,
      h: 28,
      z: z,
      label: label,
      kind: kind,
      data: data,
      fileName: kind == ArPatchButton.kindPdf ? 'doc.pdf' : 'circuit.png',
    );

/// All content streams of [pdf], decoded, in file order.
List<String> contentStreamsOf(List<int> pdf) {
  final text = latin1.decode(pdf);
  final streams = <String>[];
  var from = 0;
  while (true) {
    final start = text.indexOf('stream\n', from);
    if (start < 0) break;
    final dataStart = start + 'stream\n'.length;
    final end = text.indexOf('\nendstream', dataStart);
    try {
      streams.add(
        utf8.decode(
          ZLibDecoder().convert(latin1.encode(text.substring(dataStart, end))),
        ),
      );
    } catch (_) {
      // Image XObject stream (not zlib text); skip.
    }
    from = end + '\nendstream'.length;
  }
  return streams;
}

int pageCountOf(List<int> pdf) {
  final match = RegExp(r'/Type /Pages /Kids \[[^\]]*\] /Count (\d+)')
      .firstMatch(latin1.decode(pdf));
  return int.parse(match!.group(1)!);
}

void main() {
  group('format', () {
    test('no buttons: neither key, byte-identical old output', () {
      const old = '''
{
\t"instances": [],
\t"connections": [],
\t"comments": []
}''';
      final program = ArProgram.fromJsonString(old);
      expect(program.buttons, isEmpty);
      expect(program.attachmentData, isEmpty);
      expect(encodeJsonLikeGson(program.toJson()), old);
      // Images alone do not add the button keys either.
      final withImage = ArProgram(
        images: [ArPatchImage(id: 'img_1', data: 'image_01')],
        imageData: {
          'image_01': ArImageData(mime: 'image/png', base64: pngRgba),
        },
      );
      expect(withImage.toJson().keys, [
        'instances',
        'connections',
        'comments',
        'images',
        'imageData',
      ]);
    });

    test('buttons + attachmentData round-trip, canonical key order', () {
      final program = ArProgram(
        instances: [box('metro_0')],
        images: [ArPatchImage(id: 'img_1', data: 'image_01')],
        imageData: {
          'image_01': ArImageData(mime: 'image/png', base64: pngRgba),
        },
        buttons: [
          button('btn_1', z: 300),
          button(
            'btn_2',
            kind: ArPatchButton.kindPdf,
            data: 'attachment_02',
            label: 'Open the tutorial (PDF)',
          ),
        ],
        attachmentData: {
          'attachment_01': ArAttachmentData(mime: 'image/png', base64: pngRgba),
          'attachment_02':
              ArAttachmentData(mime: 'application/pdf', base64: pdfBase64),
        },
      );
      final text = encodeJsonLikeGson(program.toJson());
      final decoded = jsonDecode(text) as Map;
      expect(decoded.keys.toList(), [
        'instances',
        'connections',
        'comments',
        'images',
        'buttons',
        'imageData',
        'attachmentData',
      ]);
      // Button key order id,x,y,w,h,z,label,kind,data,fileName;
      // z only where set.
      expect((decoded['buttons'] as List).first.keys.toList(), [
        'id',
        'x',
        'y',
        'w',
        'h',
        'z',
        'label',
        'kind',
        'data',
        'fileName',
      ]);
      expect((decoded['buttons'] as List).last, isNot(contains('z')));
      final again = ArProgram.fromJsonString(text);
      expect(again.toJson(), program.toJson());
      expect(encodeJsonLikeGson(again.toJson()), text);
      expect(again.buttons.first.z, 300);
      expect(again.buttons.last.z, isNull);
      expect(again.buttons.last.isPdf, isTrue);
      expect(again.buttons.last.fileName, 'doc.pdf');
    });

    test('buttons without images: no image keys', () {
      final program = ArProgram(
        buttons: [button('btn_1')],
        attachmentData: {
          'attachment_01': ArAttachmentData(mime: 'image/png', base64: pngRgba),
        },
      );
      expect(program.toJson().keys, [
        'instances',
        'connections',
        'comments',
        'buttons',
        'attachmentData',
      ]);
    });

    test('unreferenced dropped, identical merged, missing kept', () {
      final program = ArProgram(
        buttons: [
          button('btn_1', data: 'attachment_02'),
          button('btn_2', data: 'attachment_01'),
          button('btn_3', data: 'gone'),
        ],
        attachmentData: {
          'attachment_01': ArAttachmentData(mime: 'image/png', base64: pngRgba),
          'attachment_02': ArAttachmentData(mime: 'image/png', base64: pngRgba),
          'attachment_99':
              ArAttachmentData(mime: 'application/pdf', base64: pdfBase64),
        },
      );
      final json = program.toJson();
      // First referenced key per distinct content is kept;
      // btn_2 is rewritten to it; the unreferenced entry is
      // dropped; the missing-data button stays a placeholder.
      expect((json['attachmentData'] as Map).keys, ['attachment_02']);
      expect(
        [for (final b in json['buttons'] as List) (b as Map)['data']],
        ['attachment_02', 'attachment_02', 'gone'],
      );
      // In-memory program is not mutated.
      expect(program.buttons[1].data, 'attachment_01');
      expect(program.attachmentData.keys, hasLength(3));
    });

    test('generateButtonId / addAttachmentData dedupe', () {
      final program = ArProgram(buttons: [button('btn_1'), button('btn_3')]);
      expect(program.generateButtonId(), 'btn_2');
      final data = ArAttachmentData(mime: 'image/png', base64: pngRgba);
      expect(program.addAttachmentData(data), 'attachment_01');
      expect(
        program.addAttachmentData(
          ArAttachmentData(mime: 'image/png', base64: pngRgba),
        ),
        'attachment_01',
      );
      expect(
        program.addAttachmentData(
          ArAttachmentData(mime: 'application/pdf', base64: pdfBase64),
        ),
        'attachment_02',
      );
    });
  });

  group('layer order', () {
    test('button default z 200, on top of boxes at equal z', () {
      final program = ArProgram(
        instances: [box('metro_0')],
        comments: [ArComment(comment: 'hi')],
        images: [ArPatchImage(id: 'img_1')],
        connections: [ArConnection('metro_0', 0, 'metro_0', 0)],
        buttons: [button('btn_1')],
      );
      expect(button('btn_1').effectiveZ, 200);
      expect(
        [for (final item in program.layerOrder()) item.kind],
        [
          ArLayerKind.connection,
          ArLayerKind.image,
          ArLayerKind.comment,
          ArLayerKind.instance,
          ArLayerKind.button,
        ],
      );
      expect(program.layerOrder().last.button?.id, 'btn_1');
    });

    test('applyZOrder / reorderLayers include buttons', () {
      final program = ArProgram(
        instances: [box('metro_0')],
        buttons: [button('btn_1')],
      );
      // Send the button behind the box.
      expect(
        program.applyZOrder(
          [(kind: ArLayerKind.button, index: 0)],
          ZOrderAction.sendBackward,
        ),
        isTrue,
      );
      expect(
        [for (final item in program.layerOrder()) item.kind],
        [ArLayerKind.button, ArLayerKind.instance],
      );
      // Layers-tab reorder back to front.
      expect(
        program.reorderLayers([
          (kind: ArLayerKind.button, index: 0),
          (kind: ArLayerKind.instance, index: 0),
        ]),
        isTrue,
      );
      expect(
        [for (final item in program.layerOrder()) item.kind],
        [ArLayerKind.instance, ArLayerKind.button],
      );
    });
  });

  group('pdf export', () {
    test('no buttons: single page, as before', () {
      final pdf = PatchPdfGenerator.generatePdf(
        ArProgram(instances: [box('metro_0')]),
      );
      expect(pageCountOf(pdf), 1);
    });

    test('image button: drawn on patch page + full extra page', () {
      final program = ArProgram(
        instances: [box('metro_0')],
        buttons: [button('btn_1')],
        attachmentData: {
          'attachment_01': ArAttachmentData(mime: 'image/png', base64: pngRgba),
        },
      );
      final pdf = PatchPdfGenerator.generatePdf(program);
      expect(pageCountOf(pdf), 2);
      final streams = contentStreamsOf(pdf);
      // Patch page: button label + marker.
      expect(streams.first, contains('(Show circuit diagram)'));
      expect(streams.first, contains('(IMG)'));
      // Extra page: caption label + file name, image painted.
      expect(streams.last, contains('(Show circuit diagram)'));
      expect(streams.last, contains('(circuit.png)'));
      expect(streams.last, contains(' Do '));
    });

    test('pdf button: note page naming the embedded PDF', () {
      final program = ArProgram(
        instances: [box('metro_0')],
        buttons: [
          button(
            'btn_1',
            kind: ArPatchButton.kindPdf,
            label: 'Open the tutorial (PDF)',
          ),
        ],
        attachmentData: {
          'attachment_01':
              ArAttachmentData(mime: 'application/pdf', base64: pdfBase64),
        },
      );
      final pdf = PatchPdfGenerator.generatePdf(program);
      expect(pageCountOf(pdf), 2);
      final streams = contentStreamsOf(pdf);
      expect(streams.first, contains('(PDF)'));
      expect(streams.last, contains('(Open the tutorial \\(PDF\\))'));
      expect(streams.last, contains('embedded in the'));
      expect(streams.last, contains('(File: doc.pdf)'));
      expect(streams.last, contains('(Size: 15 B)'));
    });

    test('missing attachment data still exports a note page', () {
      final program = ArProgram(
        instances: [box('metro_0')],
        buttons: [button('btn_1', data: 'gone')],
      );
      final pdf = PatchPdfGenerator.generatePdf(program);
      expect(pageCountOf(pdf), 2);
      expect(contentStreamsOf(pdf).last, contains('missing from'));
    });
  });

  group('generator / validator ignore buttons', () {
    test('validate reports no button problems', () async {
      final db = await ArClassDatabase.loadDefault();
      final program = ArProgram(
        instances: [box('metro_0')],
        buttons: [button('btn_1', data: 'missing')],
      );
      expect(validateProgram(program, db), isEmpty);
    });

    test('generated sketch identical with and without buttons', () async {
      final db = await ArClassDatabase.loadDefault();
      final gen = ArduinoSourceCodeGenerator(
        classDb: db,
        assetsDir: 'assets/arduino',
      );
      ArProgram program({required bool decorated}) => ArProgram(
            instances: [
              ArInstance(
                instanceName: 'loadbang_0',
                className: 'loadbang',
                boxText: 'loadbang',
              ),
              ArInstance(
                instanceName: 'dout_0',
                className: 'dout',
                args: [ArArg('INT', '13')],
                boxText: 'dout 13',
              ),
            ],
            connections: [ArConnection('loadbang_0', 0, 'dout_0', 0)],
            buttons: decorated ? [button('btn_1')] : [],
            attachmentData: decorated
                ? {
                    'attachment_01': ArAttachmentData(
                      mime: 'image/png',
                      base64: pngRgba,
                    ),
                  }
                : {},
          );
      final plain = await Directory.systemTemp.createTemp('ard_plain_btn');
      final decorated = await Directory.systemTemp.createTemp('ard_deco_btn');
      addTearDown(() => plain.delete(recursive: true));
      addTearDown(() => decorated.delete(recursive: true));
      await gen.generateToDirectory(
        program(decorated: false),
        plain.path,
        sketchName: 'sketch',
      );
      await gen.generateToDirectory(
        program(decorated: true),
        decorated.path,
        sketchName: 'sketch',
      );
      final a = await File('${plain.path}/sketch.ino').readAsString();
      final b = await File('${decorated.path}/sketch.ino').readAsString();
      expect(b, a);
    });
  });
}
