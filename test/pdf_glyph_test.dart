import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import '../lib/src/model.dart';
import '../lib/src/pdf.dart';

/// Extracts and inflates the (single) FlateDecode content stream.
String contentStreamOf(List<int> pdf) {
  final text = latin1.decode(pdf);
  final start = text.indexOf('stream\n') + 'stream\n'.length;
  final end = text.indexOf('\nendstream');
  expect(start, greaterThan('stream\n'.length - 1));
  expect(end, greaterThan(start));
  return utf8.decode(ZLibDecoder().convert(pdf.sublist(start, end)));
}

ArProgram programWithComment(String comment) => ArProgram(
      instances: [
        ArInstance(
          instanceName: 'metro1',
          className: 'metro',
          x: 100,
          y: 80,
          w: 0,
          h: 16,
          numOfInlets: 2,
          numOfOutlets: 1,
          args: [],
          valid: true,
          boxText: 'metro 100',
        ),
      ],
      connections: [],
      comments: [
        ArComment(
          x: 100,
          y: 20,
          comment: comment,
          fontName: 'SansSerif',
          fontSize: 14,
          r: 0,
          g: 0,
          b: 0,
        ),
      ],
    );

void main() {
  // Font under test: the ARDESTAN_PDF_FONT override when the test
  // run provides one, else a locally downloaded Noto Sans JP.
  // Without either there is no known glyf CJK font to assert
  // against (system fonts may legitimately be CFF), so skip.
  final envFont = Platform.environment['ARDESTAN_PDF_FONT'];
  final fontPath = (envFont != null && envFont.isNotEmpty)
      ? envFont
      : (File('/tmp/NotoSansJP.ttf').existsSync()
          ? '/tmp/NotoSansJP.ttf'
          : null);

  group('non-ASCII glyph outlines', () {
    setUp(() {
      PatchPdfGenerator.fontPathOverride = fontPath;
    });
    tearDown(() {
      PatchPdfGenerator.fontPathOverride = null;
    });

    test('Japanese comment renders as filled paths, not ?', () {
      final pdf = PatchPdfGenerator.generatePdf(programWithComment('日本語テスト'));
      final content = contentStreamOf(pdf);

      // No '?' placeholder for any of the 6 characters.
      expect(content, isNot(contains('(?)')));
      // One filled path per glyph, built from m/l/c operators.
      expect('\nf\n'.allMatches(content).length, 6,
          reason: 'expected one fill per Japanese glyph');
      expect(content, matches(RegExp(r'[\d.-]+ [\d.-]+ m ')));
      expect(content, matches(RegExp(r'[\d.-]+ [\d.-]+ l ')));
      expect(
          content,
          matches(
              RegExp(r'[\d.-]+ [\d.-]+ [\d.-]+ [\d.-]+ [\d.-]+ [\d.-]+ c ')));
      // ASCII box text is still selectable Courier text.
      expect(content, contains('(metro 100) Tj'));
    }, skip: fontPath == null ? 'no glyf CJK test font available' : false);

    test('mixed ASCII / Japanese keeps both representations', () {
      final content = contentStreamOf(
          PatchPdfGenerator.generatePdf(programWithComment('a日b')));
      expect(content, contains('(a) Tj'));
      expect(content, contains('(b) Tj'));
      expect(content, isNot(contains('(?)')));
      expect('\nf\n'.allMatches(content).length, 1);
      // Order in the stream follows the text order.
      expect(content.indexOf('(a) Tj'), lessThan(content.indexOf('\nf\n')));
      expect(content.indexOf('\nf\n'), lessThan(content.indexOf('(b) Tj')));
    }, skip: fontPath == null ? 'no glyf CJK test font available' : false);

    test('missing override font falls back to ? placeholders', () {
      // The override is authoritative: a nonexistent font means no
      // glyphs, even on a machine with system CJK fonts.
      PatchPdfGenerator.fontPathOverride = '/tmp/ardestan-no-such-font-xyz.ttf';
      final content = contentStreamOf(
          PatchPdfGenerator.generatePdf(programWithComment('あい')));
      expect(content, contains('[(?) -400 (?) -400 ] TJ'));
      expect(content, isNot(contains('\nf\n')));
    });

    test('rendered page is non-blank (pdftoppm)', () async {
      final dir = await Directory.systemTemp.createTemp('ardestan_glyph_');
      try {
        final pdfPath = '${dir.path}/glyph.pdf';
        await File(pdfPath).writeAsBytes(
            PatchPdfGenerator.generatePdf(programWithComment('日本語テスト')));
        final ProcessResult result;
        try {
          result = await Process.run('pdftoppm', [
            '-gray',
            '-r',
            '72',
            '-singlefile',
            pdfPath,
            '${dir.path}/page',
          ]);
        } on ProcessException {
          markTestSkipped('pdftoppm not available');
          return;
        }
        if (result.exitCode != 0) {
          markTestSkipped('pdftoppm failed: ${result.stderr}');
          return;
        }
        final pgm = await File('${dir.path}/page.pgm').readAsBytes();
        // Parse the binary PGM (P5) header: magic, width, height,
        // maxval, single whitespace, then raw gray bytes.
        var pos = 0;
        String token() {
          while (pos < pgm.length &&
              (pgm[pos] == 0x20 ||
                  pgm[pos] == 0x0a ||
                  pgm[pos] == 0x0d ||
                  pgm[pos] == 0x09)) {
            pos++;
          }
          final start = pos;
          while (pos < pgm.length &&
              pgm[pos] != 0x20 &&
              pgm[pos] != 0x0a &&
              pgm[pos] != 0x0d &&
              pgm[pos] != 0x09) {
            pos++;
          }
          return ascii.decode(pgm.sublist(start, pos));
        }

        expect(token(), 'P5');
        final width = int.parse(token());
        final height = int.parse(token());
        final maxval = int.parse(token());
        pos++; // single whitespace after maxval
        expect(pgm.length - pos, width * height);
        var dark = 0;
        var sum = 0;
        for (var i = pos; i < pgm.length; i++) {
          final v = pgm[i] * 255 ~/ maxval;
          sum += v;
          if (v < 128) {
            dark++;
          }
        }
        // The 6 glyphs (scaled to fill the page) plus the object
        // box must ink a substantial number of pixels; a '?'-only
        // or blank rendering would ink far fewer / none of the
        // comment area. Threshold is deliberately loose.
        expect(dark, greaterThan(500),
            reason: 'dark pixels: $dark, mean gray: '
                '${sum / (width * height)}');
      } finally {
        await dir.delete(recursive: true);
      }
    }, skip: fontPath == null ? 'no glyf CJK test font available' : false);
  });
}
