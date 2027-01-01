/// Hand-written PDF 1.4 document assembly for patch export.
///
/// This is the file-format layer only: it takes a finished content
/// stream (drawing operators produced by `pdf.dart`), compresses it
/// with FlateDecode (dart:io [ZLibEncoder]) and wraps it in the
/// catalog / pages / page / contents / Courier font / info objects
/// with a classic xref table. It knows nothing about patches,
/// layout, or fonts beyond the built-in Courier reference.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Java `String.format(Locale.US, "%.Nf", v)` equivalent, used for
/// every number written into the content stream and document.
/// A non-finite value is written as 0: `NaN`/`Infinity` are not
/// PDF numbers, and emitting them (from a corrupt font size or
/// coordinate) produced an invalid content stream (audit M10).
/// Callers sanitise their inputs; this is the last line of
/// defence so the document is always syntactically valid.
String pdfNumber(double v, int digits) =>
    (v.isFinite ? v : 0.0).toStringAsFixed(digits);

/// Glyph path coordinate: 3 decimals (finer than the 2 used for
/// boxes, since a 14pt glyph step is ~0.014 units), no "-0.000".
String pdfGlyphNumber(double v) => pdfNumber(v.abs() < 0.0005 ? 0 : v, 3);

/// Escapes [s] for a PDF literal string: parentheses and backslash
/// are backslash-escaped, non-printable / non-ASCII code units
/// become '?'.
String escapePdfString(String? s) {
  if (s == null) {
    return '';
  }
  final buf = StringBuffer();
  for (final unit in s.codeUnits) {
    if (unit == 0x28 || unit == 0x29 || unit == 0x5c) {
      // '(' , ')' , '\'
      buf.write('\\');
      buf.writeCharCode(unit);
    } else if (unit >= 0x20 && unit < 0x7f) {
      buf.writeCharCode(unit);
    } else {
      buf.write('?');
    }
  }
  return buf.toString();
}

/// Assembles single-page PDF 1.4 documents.
class PdfDocument {
  PdfDocument._();

  /// Builds the document bytes for one page of [pageWidth] x
  /// [pageHeight] points whose drawing operators are
  /// [contentStream], with [title] in the info dictionary. The
  /// output is deterministic: no timestamps or document IDs.
  static List<int> assemble({
    required String contentStream,
    required double pageWidth,
    required double pageHeight,
    required String title,
  }) {
    final content = ZLibEncoder(level: 9).convert(utf8.encode(contentStream));

    // ------------------------------------------------------
    // Assemble the PDF file.
    final pdf = BytesBuilder();
    final offsets = List<int>.filled(7, 0);
    void writeAscii(String s) => pdf.add(latin1.encode(s));

    // Header with the conventional binary-marker comment line
    // (bytes e2 e3 cf d3, as written by the Java version).
    pdf.add(latin1.encode('%PDF-1.4\n%'));
    pdf.add(const [0xe2, 0xe3, 0xcf, 0xd3]);
    pdf.add(latin1.encode('\n'));

    offsets[1] = pdf.length;
    writeAscii('1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n');

    offsets[2] = pdf.length;
    writeAscii('2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n');

    offsets[3] = pdf.length;
    writeAscii('3 0 obj\n<< /Type /Page /Parent 2 0 R '
        '/MediaBox [0 0 ${pdfNumber(pageWidth, 2)} ${pdfNumber(pageHeight, 2)}] '
        '/Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>\nendobj\n');

    offsets[4] = pdf.length;
    writeAscii('4 0 obj\n<< /Length ${content.length} '
        '/Filter /FlateDecode >>\nstream\n');
    pdf.add(content);
    writeAscii('\nendstream\nendobj\n');

    offsets[5] = pdf.length;
    writeAscii('5 0 obj\n<< /Type /Font /Subtype /Type1 '
        '/BaseFont /Courier /Encoding /WinAnsiEncoding >>\nendobj\n');

    offsets[6] = pdf.length;
    writeAscii('6 0 obj\n<< /Title ${_pdfTitle(title)} '
        '/Producer (Ardestan IDE) >>\nendobj\n');

    final xref = pdf.length;
    final buf = StringBuffer();
    buf.write('xref\n0 7\n0000000000 65535 f \n');
    for (var i = 1; i <= 6; i++) {
      buf.write('${offsets[i].toString().padLeft(10, '0')} 00000 n \n');
    }
    buf.write('trailer\n<< /Size 7 /Root 1 0 R /Info 6 0 R >>\nstartxref\n');
    buf.write('$xref\n%%EOF\n');
    writeAscii(buf.toString());

    return pdf.toBytes();
  }
}

/// The info-dictionary title as a PDF string. A printable-ASCII
/// title keeps the literal-string form (byte-identical to
/// before); anything else is written as a UTF-16BE hex string
/// with a byte-order mark, the PDF text-string encoding, instead
/// of turning every non-ASCII character into '?' (audit L4: a
/// Japanese patch title became `??????`).
String _pdfTitle(String title) {
  if (title.codeUnits.every((u) => u >= 0x20 && u < 0x7f)) {
    return '(${escapePdfString(title)})';
  }
  final buf = StringBuffer('<FEFF');
  for (final unit in title.codeUnits) {
    buf.write(unit.toRadixString(16).padLeft(4, '0').toUpperCase());
  }
  buf.write('>');
  return buf.toString();
}
