// Patch images + layer order (z): .ard format, defaults and
// stable ordering, the four z-order operations, image-data
// de-duplication/pruning, PDF embedding in z order, and that
// the generator/validator ignore images.
//
// Fixtures are tiny real images (4x3 RGBA PNG, 16x16
// interlaced PNG, 16x16 JPEG, 4x2 transparent GIF, 16x16
// lossless WebP) so the pure-Dart PDF decoders run on real
// encoder output, not hand-rolled bytes.
import 'dart:convert';
import 'dart:io';

import 'package:ardestan/ardestan.dart';
import 'package:test/test.dart';

const pngRgba =
    'iVBORw0KGgoAAAANSUhEUgAAAAQAAAADCAYAAAC09K7GAAAAH0lEQVR4nGP4z8Dwn+E/QwMDw38GLhG5/0wMaABDAAD22AW8qXQnygAAAABJRU5ErkJggg==';
const pngInterlaced =
    'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAIAAACQkWg2AAAAHUlEQVR4nGNkYGgQYGAgHrEwCDCQBEY1jGoYOhoAHgoCnuSqbggAAAAASUVORK5CYII=';
const jpeg16 =
    '/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAMCAgMCAgMDAwMEAwMEBQgFBQQEBQoHBwYIDAoMDAsKCwsNDhIQDQ4RDgsLEBYQERMUFRUVDA8XGBYUGBIUFRT/2wBDAQMEBAUEBQkFBQkUDQsNFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBT/wAARCAAQABADASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwD5V8KfCn7n7n9K9m8J/Cn7n7n9K9i8J/Cn7n7n9K9m8KfCn7n7n9K6854w394nw249+D3+x//Z';
const gifTransparent =
    'R0lGODlhBAACAIEAAP8AAAD/AAAA/wAAACH5BAEAAAIALAAAAAAEAAIAAAgJAAEEECCQYICAADs=';
const webp16 =
    'UklGRi4AAABXRUJQVlA4TCIAAAAvD8ADAJkyRPQ/NhHR/wCRtk0l3L/hwdOBGMCYAKoO1H8A';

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

List<String> orderNames(ArProgram p) => [
      for (final item in p.layerOrder()) '${item.kind.name}[${item.index}]',
    ];

String contentStreamOf(List<int> pdf) {
  final text = latin1.decode(pdf);
  final start = text.indexOf('stream\n') + 'stream\n'.length;
  final end = text.indexOf('\nendstream', start);
  return utf8.decode(
    ZLibDecoder().convert(latin1.encode(text.substring(start, end))),
  );
}

void main() {
  group('format', () {
    test('old file without images/z loads and re-saves identically', () {
      const old = '''
{
\t"instances": [],
\t"connections": [],
\t"comments": []
}''';
      final program = ArProgram.fromJsonString(old);
      expect(program.images, isEmpty);
      expect(program.imageData, isEmpty);
      expect(encodeJsonLikeGson(program.toJson()), old);
    });

    test('images + imageData round-trip, imageData last key', () {
      final program = ArProgram(
        instances: [box('metro_0', z: 250)],
        connections: [ArConnection('metro_0', 0, 'metro_0', 0, z: -5)],
        comments: [ArComment(x: 1, y: 2, comment: 'hi', z: 50)],
        images: [
          ArPatchImage(
            id: 'img_1',
            x: 40,
            y: 40,
            w: 320,
            h: 240,
            z: 150,
            data: 'image_01',
          ),
          ArPatchImage(id: 'img_2', x: 0, y: 0, w: 10, h: 10, data: 'image_01'),
        ],
        imageData: {
          'image_01': ArImageData(mime: 'image/png', base64: pngRgba),
        },
      );
      final text = encodeJsonLikeGson(program.toJson());
      final keys = (jsonDecode(text) as Map).keys.toList();
      expect(keys, [
        'instances',
        'connections',
        'comments',
        'images',
        'imageData',
      ]);
      // z written only where set; image key order id,x,y,w,h,z,data.
      final decoded = jsonDecode(text) as Map;
      expect((decoded['images'] as List).first.keys.toList(), [
        'id',
        'x',
        'y',
        'w',
        'h',
        'z',
        'data',
      ]);
      expect((decoded['images'] as List).last, isNot(contains('z')));
      expect(decoded['imageData'], {
        'image_01': {'mime': 'image/png', 'base64': pngRgba},
      });
      final again = ArProgram.fromJsonString(text);
      expect(again.toJson(), program.toJson());
      expect(encodeJsonLikeGson(again.toJson()), text);
      expect(again.instances.single.z, 250);
      expect(again.connections.single.z, -5);
      expect(again.comments.single.z, 50);
      expect(again.images.first.z, 150);
      expect(again.images.last.z, isNull);
    });

    test('explicit z equal to the default is preserved', () {
      final program = ArProgram.fromJsonString(
        '{"instances":[],"connections":[],"comments":[],'
        '"images":[{"id":"img_1","x":0,"y":0,"w":5,"h":5,"z":100,'
        '"data":"image_01"}],'
        '"imageData":{"image_01":{"mime":"image/png","base64":"AA=="}}}',
      );
      expect(program.images.single.z, 100);
      expect(program.toJsonString(), contains('"z":100.0'));
    });

    test('duplicate content merged, orphans pruned, missing ref kept', () {
      final program = ArProgram(
        images: [
          ArPatchImage(id: 'img_1', data: 'image_01'),
          ArPatchImage(id: 'img_2', data: 'image_02'), // same content
          ArPatchImage(id: 'img_3', data: 'gone'), // missing entry
        ],
        imageData: {
          'image_01': ArImageData(mime: 'image/png', base64: pngRgba),
          'image_02': ArImageData(mime: 'image/png', base64: pngRgba),
          'image_03': ArImageData(mime: 'image/png', base64: pngInterlaced),
        },
      );
      final json = program.toJson();
      expect((json['imageData'] as Map).keys, ['image_01']);
      final images = json['images'] as List;
      expect((images[1] as Map)['data'], 'image_01');
      expect((images[2] as Map)['data'], 'gone');
      // In-memory program is not mutated by canonicalisation.
      expect(program.images[1].data, 'image_02');
      expect(program.imageData.keys, hasLength(3));
    });

    test('no images omits both keys even with orphan data', () {
      final program = ArProgram(
        imageData: {'image_01': ArImageData(base64: pngRgba)},
      );
      expect(program.toJson().keys, ['instances', 'connections', 'comments']);
    });

    test('addImageData dedupes by content and keys image_NN', () {
      final program = ArProgram();
      final a = program.addImageData(
        ArImageData(mime: 'image/png', base64: pngRgba),
      );
      final b = program.addImageData(
        ArImageData(mime: 'image/png', base64: pngRgba),
      );
      final c = program.addImageData(
        ArImageData(mime: 'image/jpeg', base64: pngRgba),
      );
      expect(a, 'image_01');
      expect(b, a);
      expect(c, 'image_02');
      expect(program.generateImageId(), 'img_1');
      program.images.add(ArPatchImage(id: 'img_1'));
      program.images.add(ArPatchImage(id: 'img_3'));
      expect(program.generateImageId(), 'img_2');
    });

    test('malformed z / images / imageData are file-format errors', () {
      expect(
        () => ArProgram.fromJsonString(
          '{"instances":[],"connections":[],"comments":'
          '[{"x":0,"y":0,"comment":"","fontName":"Courier",'
          '"fontSize":14.0,"r":0,"g":0,"b":0,"z":"high"}]}',
        ),
        throwsFormatException,
      );
      expect(
        () => ArProgram.fromJsonString(
          '{"instances":[],"connections":[],"comments":[],"images":{}}',
        ),
        throwsFormatException,
      );
      expect(
        () => ArProgram.fromJsonString(
          '{"instances":[],"connections":[],"comments":[],'
          '"imageData":[]}',
        ),
        throwsFormatException,
      );
      // z: null is the unset form and loads as null.
      final program = ArProgram.fromJsonString(
        '{"instances":[],"connections":[],"comments":[],'
        '"images":[{"id":"img_1","x":0,"y":0,"w":5,"h":5,"z":null,'
        '"data":"image_01"}],"imageData":{}}',
      );
      expect(program.images.single.z, isNull);
    });
  });

  group('layer order', () {
    ArProgram mixed() => ArProgram(
          instances: [box('a_0'), box('b_0')],
          connections: [ArConnection('a_0', 0, 'b_0', 0)],
          comments: [ArComment(comment: 'c')],
          images: [ArPatchImage(id: 'img_1', data: 'image_01')],
        );

    test('defaults: wires 0, images 100, comments/boxes 200', () {
      expect(orderNames(mixed()), [
        'connection[0]',
        'image[0]',
        'comment[0]',
        'instance[0]',
        'instance[1]',
      ]);
      final p = mixed();
      expect(p.connections.single.effectiveZ, 0);
      expect(p.images.single.effectiveZ, 100);
      expect(p.comments.single.effectiveZ, 200);
      expect(p.instances.first.effectiveZ, 200);
    });

    test('explicit z overrides; ties break by kind then index', () {
      final p = mixed();
      p.images.single.z = 300; // image over everything
      p.connections.single.z = 200; // tie with comment/boxes: wire first
      p.instances[0].z = 100; // box under comment, over wire? no: 100 < 200
      expect(orderNames(p), [
        'instance[0]',
        'connection[0]',
        'comment[0]',
        'instance[1]',
        'image[0]',
      ]);
    });

    test('bring to front / send to back, no-op when already there', () {
      final p = mixed();
      expect(
        p.applyZOrder(
            [(kind: ArLayerKind.image, index: 0)], ZOrderAction.bringToFront),
        isTrue,
      );
      expect(orderNames(p).last, 'image[0]');
      expect(p.images.single.z, 201);
      // Already front: no change, no z churn.
      expect(
        p.applyZOrder(
            [(kind: ArLayerKind.image, index: 0)], ZOrderAction.bringToFront),
        isFalse,
      );
      expect(p.images.single.z, 201);
      expect(
        p.applyZOrder(
            [(kind: ArLayerKind.image, index: 0)], ZOrderAction.sendToBack),
        isTrue,
      );
      expect(orderNames(p).first, 'image[0]');
      expect(p.images.single.z, -1);
      expect(
        p.applyZOrder(
            [(kind: ArLayerKind.image, index: 0)], ZOrderAction.sendToBack),
        isFalse,
      );
    });

    test('bring forward / send backward step one element', () {
      final p = mixed();
      // Image (100) forward past comment (200): lands between
      // comment and boxes... both 200, so renumbering kicks in
      // and the image ends exactly one step up.
      expect(
        p.applyZOrder(
            [(kind: ArLayerKind.image, index: 0)], ZOrderAction.bringForward),
        isTrue,
      );
      expect(orderNames(p), [
        'connection[0]',
        'comment[0]',
        'image[0]',
        'instance[0]',
        'instance[1]',
      ]);
      expect(
        p.applyZOrder(
            [(kind: ArLayerKind.image, index: 0)], ZOrderAction.sendBackward),
        isTrue,
      );
      expect(orderNames(p), [
        'connection[0]',
        'image[0]',
        'comment[0]',
        'instance[0]',
        'instance[1]',
      ]);
      // Wire forward past the image, then back.
      p.applyZOrder([(kind: ArLayerKind.connection, index: 0)],
          ZOrderAction.bringForward);
      expect(orderNames(p).first, 'image[0]');
      expect(orderNames(p)[1], 'connection[0]');
    });

    test('multi-selection keeps internal order', () {
      final p = mixed();
      p.applyZOrder(
        [
          (kind: ArLayerKind.connection, index: 0),
          (kind: ArLayerKind.comment, index: 0),
        ],
        ZOrderAction.bringToFront,
      );
      expect(orderNames(p), [
        'image[0]',
        'instance[0]',
        'instance[1]',
        'connection[0]',
        'comment[0]',
      ]);
      p.applyZOrder(
        [
          (kind: ArLayerKind.connection, index: 0),
          (kind: ArLayerKind.comment, index: 0),
        ],
        ZOrderAction.sendBackward,
      );
      expect(orderNames(p), [
        'image[0]',
        'instance[0]',
        'connection[0]',
        'comment[0]',
        'instance[1]',
      ]);
    });

    test('z landing on the kind default is stored unset', () {
      final p = ArProgram(
        instances: [box('a_0')],
        images: [ArPatchImage(id: 'img_1', z: 500)],
      );
      // Send the image back behind... only two elements: back
      // puts it under the box (200) at 199, not the default.
      p.applyZOrder(
          [(kind: ArLayerKind.image, index: 0)], ZOrderAction.sendToBack);
      expect(p.images.single.z, 199);
      // Bring the box to front over an image at 199: 200 is
      // the instance default, stored as null.
      p.applyZOrder(
          [(kind: ArLayerKind.instance, index: 0)], ZOrderAction.bringToFront);
      expect(p.instances.single.z, isNull);
      expect(orderNames(p), ['image[0]', 'instance[0]']);
    });
  });

  group('PDF image decoding', () {
    test('RGBA PNG: samples + SMask alpha', () {
      final payload = decodeImageForPdf(
        ArImageData(mime: 'image/png', base64: pngRgba),
      )!;
      expect(payload.width, 4);
      expect(payload.height, 3);
      expect(payload.colorSpace, 'DeviceRGB');
      expect(payload.filter, 'FlateDecode');
      final raw = ZLibDecoder().convert(payload.stream);
      expect(raw.sublist(0, 12), [255, 0, 0, 0, 255, 0, 0, 0, 255, 10, 20, 30]);
      final alpha = ZLibDecoder().convert(payload.alphaStream!);
      expect(alpha.sublist(0, 4), [255, 128, 0, 255]);
    });

    test('interlaced PNG decodes in raster order', () {
      final payload = decodeImageForPdf(
        ArImageData(mime: 'image/png', base64: pngInterlaced),
      )!;
      expect((payload.width, payload.height), (16, 16));
      expect(payload.alphaStream, isNull);
      final raw = ZLibDecoder().convert(payload.stream);
      // Pixel (x, y) = (x*16, y*16, 128).
      expect(raw.sublist(0, 6), [0, 0, 128, 16, 0, 128]);
      final last = (15 * 16 + 15) * 3;
      expect(raw.sublist(last, last + 3), [240, 240, 128]);
    });

    test('JPEG embedded as DCTDecode', () {
      final payload = decodeImageForPdf(
        ArImageData(mime: 'image/jpeg', base64: jpeg16),
      )!;
      expect((payload.width, payload.height), (16, 16));
      expect(payload.colorSpace, 'DeviceRGB');
      expect(payload.filter, 'DCTDecode');
      expect(payload.stream, base64Decode(jpeg16));
    });

    test('GIF first frame with transparency', () {
      final payload = decodeImageForPdf(
        ArImageData(mime: 'image/gif', base64: gifTransparent),
      )!;
      expect((payload.width, payload.height), (4, 2));
      final raw = ZLibDecoder().convert(payload.stream);
      expect(raw.sublist(0, 12), [255, 0, 0, 0, 255, 0, 0, 0, 0, 255, 0, 0]);
      final alpha = ZLibDecoder().convert(payload.alphaStream!);
      expect(alpha, [255, 255, 0, 255, 255, 0, 255, 255]);
    });

    test('larger GIF exercises LZW code-width growth', () {
      // 64x64, 16 colours, seeded random indices: dictionary
      // grows through several code widths.
      const gif64 =
          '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';
      final payload = decodeImageForPdf(
        ArImageData(mime: 'image/gif', base64: gif64),
      )!;
      expect((payload.width, payload.height), (64, 64));
      final raw = ZLibDecoder().convert(payload.stream);
      expect(raw.length, 64 * 64 * 3);
      expect(raw.fold<int>(0, (a, b) => a + b), 1457096);
      expect(raw.sublist(0, 12),
          [48, 207, 111, 0, 255, 0, 128, 127, 40, 112, 143, 3]);
    });

    test('palette PNG with tRNS and 16-bit gray PNG', () {
      // Hand-built PNGs (decoder ignores CRC, so zero CRCs):
      // 3x1 palette [red, green, blue] alpha [255,128,0].
      List<int> chunk(String type, List<int> data) => [
            (data.length >> 24) & 0xff,
            (data.length >> 16) & 0xff,
            (data.length >> 8) & 0xff,
            data.length & 0xff,
            ...type.codeUnits,
            ...data,
            0,
            0,
            0,
            0,
          ];
      List<int> png(List<List<int>> chunks) => [
            0x89,
            0x50,
            0x4e,
            0x47,
            0x0d,
            0x0a,
            0x1a,
            0x0a,
            for (final c in chunks) ...c,
          ];
      List<int> ihdr(int w, int h, int depth, int type) => chunk('IHDR', [
            0,
            0,
            0,
            w,
            0,
            0,
            0,
            h,
            depth,
            type,
            0,
            0,
            0,
          ]);
      final palettePng = png([
        ihdr(3, 1, 8, 3),
        chunk('PLTE', [255, 0, 0, 0, 255, 0, 0, 0, 255]),
        chunk('tRNS', [255, 128, 0]),
        chunk('IDAT', ZLibEncoder().convert([0, 0, 1, 2])),
        chunk('IEND', []),
      ]);
      final palette = decodeImageForPdf(
        ArImageData(mime: 'image/png', base64: base64Encode(palettePng)),
      )!;
      expect(
        ZLibDecoder().convert(palette.stream),
        [255, 0, 0, 0, 255, 0, 0, 0, 255],
      );
      expect(ZLibDecoder().convert(palette.alphaStream!), [255, 128, 0]);

      // 2x1 16-bit gray: 0x0000, 0x8080 -> 0, 128.
      final gray16Png = png([
        ihdr(2, 1, 16, 0),
        chunk('IDAT', ZLibEncoder().convert([0, 0, 0, 0x80, 0x80])),
        chunk('IEND', []),
      ]);
      final gray = decodeImageForPdf(
        ArImageData(mime: 'image/png', base64: base64Encode(gray16Png)),
      )!;
      expect(gray.colorSpace, 'DeviceGray');
      expect(ZLibDecoder().convert(gray.stream), [0, 128]);
      expect(gray.alphaStream, isNull);
    });

    test('WebP and corrupt data return null (placeholder)', () {
      expect(
        decodeImageForPdf(ArImageData(mime: 'image/webp', base64: webp16)),
        isNull,
      );
      expect(
        decodeImageForPdf(ArImageData(mime: 'image/png', base64: 'AA==')),
        isNull,
      );
      expect(
        decodeImageForPdf(ArImageData(mime: 'image/png', base64: '!!!')),
        isNull,
      );
    });
  });

  group('PDF export with images', () {
    ArProgram withImage({double? imageZ, double? boxZ}) => ArProgram(
          instances: [
            ArInstance(
              instanceName: 'metro_0',
              className: 'metro',
              x: 10,
              y: 10,
              w: 96,
              h: 16,
              numOfInlets: 2,
              numOfOutlets: 1,
              boxText: 'metro 1000',
              z: boxZ,
            ),
          ],
          images: [
            ArPatchImage(
              id: 'img_1',
              x: 0,
              y: 0,
              w: 200,
              h: 150,
              z: imageZ,
              data: 'image_01',
            ),
          ],
          imageData: {
            'image_01': ArImageData(mime: 'image/png', base64: pngRgba),
          },
        );

    test('embeds XObject + SMask and paints it under the box', () {
      final pdf = PatchPdfGenerator.generatePdf(withImage());
      final text = latin1.decode(pdf);
      expect(text, contains('/Subtype /Image'));
      expect(text, contains('/SMask'));
      expect(text, contains('/XObject << /Im1'));
      final content = contentStreamOf(pdf);
      final imageAt = content.indexOf('/Im1 Do');
      final boxAt = content.indexOf('(metro 1000)');
      expect(imageAt, greaterThanOrEqualTo(0));
      expect(boxAt, greaterThan(imageAt)); // default: image under box
    });

    test('explicit z paints the image over the box', () {
      final content = contentStreamOf(
        PatchPdfGenerator.generatePdf(withImage(imageZ: 300)),
      );
      expect(content.indexOf('/Im1 Do'),
          greaterThan(content.indexOf('(metro 1000)')));
    });

    test('shared data embeds one XObject for two placements', () {
      final program = withImage();
      program.images.add(
        ArPatchImage(id: 'img_2', x: 300, y: 0, w: 50, h: 50, data: 'image_01'),
      );
      final pdf = PatchPdfGenerator.generatePdf(program);
      expect('/Subtype /Image'.allMatches(latin1.decode(pdf)), hasLength(2));
      // (image + its SMask = 2; a second copy would make 4)
      final content = contentStreamOf(pdf);
      expect('/Im1 Do'.allMatches(content), hasLength(2));
    });

    test('missing/WebP data draws a placeholder, export succeeds', () {
      final program = ArProgram(
        images: [
          ArPatchImage(id: 'img_1', x: 0, y: 0, w: 100, h: 80, data: 'gone'),
          ArPatchImage(
            id: 'img_2',
            x: 120,
            y: 0,
            w: 100,
            h: 80,
            data: 'image_01',
          ),
        ],
        imageData: {
          'image_01': ArImageData(mime: 'image/webp', base64: webp16),
        },
      );
      final pdf = PatchPdfGenerator.generatePdf(program);
      final content = contentStreamOf(pdf);
      expect(content, contains('(gone)'));
      expect(content, contains('(image_01)'));
      expect(latin1.decode(pdf), isNot(contains('/Subtype /Image')));
    });

    test('image-only patch fits the page', () {
      final program = ArProgram(
        images: [
          ArPatchImage(
              id: 'img_1', x: 500, y: 500, w: 400, h: 100, data: 'image_01'),
        ],
        imageData: {
          'image_01': ArImageData(mime: 'image/png', base64: pngRgba),
        },
      );
      final pdf = latin1.decode(PatchPdfGenerator.generatePdf(program));
      expect(pdf, contains('/MediaBox [0 0 841.89 595.28]')); // landscape
    });
  });

  group('generator / validator ignore images', () {
    test('validate reports no image problems', () async {
      final db = await ArClassDatabase.loadDefault();
      final program = ArProgram(
        instances: [box('metro_0')],
        images: [ArPatchImage(id: 'img_1', data: 'missing')],
      );
      expect(validateProgram(program, db), isEmpty);
    });

    test('generated sketch identical with and without images/z', () async {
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
                z: decorated ? 999 : null,
              ),
              ArInstance(
                instanceName: 'dout_0',
                className: 'dout',
                args: [ArArg('INT', '13')],
                boxText: 'dout 13',
              ),
            ],
            connections: [
              ArConnection('loadbang_0', 0, 'dout_0', 0,
                  z: decorated ? -1 : null),
            ],
            images:
                decorated ? [ArPatchImage(id: 'img_1', data: 'image_01')] : [],
            imageData: decorated
                ? {'image_01': ArImageData(mime: 'image/png', base64: pngRgba)}
                : {},
          );
      final plain = await Directory.systemTemp.createTemp('ard_plain');
      final decorated = await Directory.systemTemp.createTemp('ard_deco');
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
