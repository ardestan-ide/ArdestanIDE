import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import '../lib/src/comment_style.dart';
import '../lib/src/model.dart';
import '../lib/src/pdf.dart';

void main() {
  group('parseCommentLines', () {
    test('heading levels, markers stripped, scales', () {
      final lines = parseCommentLines(
        '# Title\n## Goal\nbody text\n### Detail\nmore',
      );
      expect(lines.map((l) => l.level), [1, 2, 0, 3, 0]);
      expect(lines.map((l) => l.text),
          ['Title', 'Goal', 'body text', 'Detail', 'more']);
      expect(lines[0].fontSize(14), closeTo(23.8, 0.001));
      expect(lines[1].fontSize(14), closeTo(18.9, 0.001));
      expect(lines[3].fontSize(14), closeTo(16.1, 0.001));
      expect(lines[2].fontSize(14), 14);
      expect(lines.map((l) => l.bold), [true, true, false, true, false]);
    });

    test('non-headings stay body text', () {
      final lines = parseCommentLines(
        '#hashtag\n#### too deep\n## \nplain # inside',
      );
      expect(lines.map((l) => l.level), [0, 0, 0, 0]);
      expect(lines.first.text, '#hashtag');
    });

    test('escaped marker and CRLF/tab handling', () {
      final lines = parseCommentLines('\\# not a heading\r\n\tindented');
      expect(lines.first.text, '# not a heading');
      expect(lines.first.level, 0);
      expect(lines.last.text, '    indented');
    });

    test('new comments default to Arial', () {
      expect(ArComment().fontName, 'Arial');
    });
  });

  test('PDF draws headings bold and larger, marker removed', () {
    final program = ArProgram(comments: [
      ArComment(
        x: 40,
        y: 20,
        comment: '# Title\n## Goal\nbody',
        fontName: 'Arial',
        fontSize: 14,
      ),
    ]);
    final pdf = PatchPdfGenerator.generatePdf(program);
    final text = latin1.decode(pdf);
    expect(text, contains('/BaseFont /Courier-Bold'));
    final start = text.indexOf('stream\n') + 'stream\n'.length;
    final end = text.indexOf('\nendstream');
    final content = utf8.decode(ZLibDecoder().convert(pdf.sublist(start, end)));
    expect(content, contains('/F2 23.80 Tf'));
    expect(content, contains('(Title) Tj'));
    expect(content, contains('/F2 18.90 Tf'));
    expect(content, contains('(Goal) Tj'));
    expect(content, contains('/F1 14.00 Tf'));
    expect(content, contains('(body) Tj'));
    expect(content, isNot(contains('# Title')));
  });
}
