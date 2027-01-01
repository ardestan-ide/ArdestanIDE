/// Hand-written PDF 1.4 document assembly for patch export.
///
/// This is the file-format layer only: it takes finished content
/// streams (drawing operators produced by `pdf.dart`), compresses
/// them with FlateDecode (dart:io [ZLibEncoder]) and wraps them
/// in the catalog / pages / page / contents / Courier font /
/// info objects with a classic xref table, plus any image
/// XObjects (payloads decoded by `pdf_image.dart`) the content
/// streams paint with `Do`. The first page is the patch page;
/// [PdfExtraPage]s after it carry button-attachment pages
/// (an image attachment printed full-page, a note page for a
/// PDF attachment). With no extra pages the output is
/// byte-identical to the single-page assembly. It knows
/// nothing about patches, layout, or fonts beyond the
/// built-in Courier reference.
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

/// One image XObject to embed: a resource [name] (`Im1`, ...)
/// the content stream references, and its already-filtered
/// [stream]. [alphaStream], when present, becomes a DeviceGray
/// SMask object of the same size.
class PdfImageXObject {
  const PdfImageXObject({
    required this.name,
    required this.width,
    required this.height,
    required this.colorSpace,
    required this.filter,
    required this.stream,
    this.decodeArray,
    this.alphaStream,
  });

  final String name;
  final int width;
  final int height;
  final String colorSpace;
  final String filter;
  final List<int> stream;
  final List<double>? decodeArray;
  final List<int>? alphaStream;
}

/// One page after the patch page: its own content stream,
/// page size, and the image XObjects that stream paints
/// (names must be unique across the document; an XObject
/// already embedded for an earlier page is shared, not
/// duplicated).
class PdfExtraPage {
  const PdfExtraPage({
    required this.contentStream,
    required this.pageWidth,
    required this.pageHeight,
    this.images = const [],
  });

  final String contentStream;
  final double pageWidth;
  final double pageHeight;
  final List<PdfImageXObject> images;
}

/// Assembles PDF 1.4 documents (patch page plus any
/// [PdfExtraPage]s).
class PdfDocument {
  PdfDocument._();

  /// Builds the document bytes for one page of [pageWidth] x
  /// [pageHeight] points whose drawing operators are
  /// [contentStream], followed by any [extraPages], with
  /// [title] in the info dictionary. The output is
  /// deterministic: no timestamps or document IDs.
  static List<int> assemble({
    required String contentStream,
    required double pageWidth,
    required double pageHeight,
    required String title,
    List<PdfImageXObject> images = const [],
    List<PdfExtraPage> extraPages = const [],
  }) {
    // Every page in order; the first is the patch page.
    final pages = <PdfExtraPage>[
      PdfExtraPage(
        contentStream: contentStream,
        pageWidth: pageWidth,
        pageHeight: pageHeight,
        images: images,
      ),
      ...extraPages,
    ];

    // Object numbers: 1 catalog, 2 pages, 3 page, 4 contents,
    // 5 Courier, 6 info, then the patch page's images (each
    // with its SMask) -- exactly the single-page numbering --
    // then, per extra page, its page and contents objects
    // followed by any of its images not already embedded.
    final pageObjectNumbers = <int>[3];
    final contentObjectNumbers = <int>[4];
    final imageObjectNumbers = <String, int>{}; // name -> object
    final smaskObjectNumbers = <String, int>{}; // name -> object
    final uniqueImages = <PdfImageXObject>[];
    var nextObject = 7;
    void allocateImages(List<PdfImageXObject> pageImages) {
      for (final image in pageImages) {
        if (imageObjectNumbers.containsKey(image.name)) continue;
        imageObjectNumbers[image.name] = nextObject++;
        if (image.alphaStream != null) {
          smaskObjectNumbers[image.name] = nextObject++;
        }
        uniqueImages.add(image);
      }
    }

    allocateImages(images);
    for (final page in extraPages) {
      pageObjectNumbers.add(nextObject++);
      contentObjectNumbers.add(nextObject++);
      allocateImages(page.images);
    }
    final objectCount = nextObject - 1;

    // ------------------------------------------------------
    // Assemble the PDF file.
    final pdf = BytesBuilder();
    final offsets = List<int>.filled(objectCount + 1, 0);
    void writeAscii(String s) => pdf.add(latin1.encode(s));

    // Header with the conventional binary-marker comment line
    // (bytes e2 e3 cf d3, as written by the Java version).
    pdf.add(latin1.encode('%PDF-1.4\n%'));
    pdf.add(const [0xe2, 0xe3, 0xcf, 0xd3]);
    pdf.add(latin1.encode('\n'));

    offsets[1] = pdf.length;
    writeAscii('1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n');

    offsets[2] = pdf.length;
    final kids = [for (final n in pageObjectNumbers) '$n 0 R'].join(' ');
    writeAscii('2 0 obj\n<< /Type /Pages /Kids [$kids] '
        '/Count ${pages.length} >>\nendobj\n');

    for (var i = 0; i < pages.length; i++) {
      final page = pages[i];
      final pageObject = pageObjectNumbers[i];
      offsets[pageObject] = pdf.length;
      final xobjects = page.images.isEmpty
          ? ''
          : ' /XObject << ${[
              for (final image in page.images)
                '/${image.name} ${imageObjectNumbers[image.name]} 0 R'
            ].join(' ')} >>';
      writeAscii('$pageObject 0 obj\n<< /Type /Page /Parent 2 0 R '
          '/MediaBox [0 0 ${pdfNumber(page.pageWidth, 2)} '
          '${pdfNumber(page.pageHeight, 2)}] '
          // /F2 (Courier-Bold, comment headings) is an inline
          // font dictionary so object numbering does not shift,
          // and is only declared on pages whose content uses
          // it, so a patch without headings exports
          // byte-identically to before.
          '/Resources << /Font << /F1 5 0 R '
          '${page.contentStream.contains('/F2 ') ? '/F2 << /Type /Font /Subtype /Type1 /BaseFont /Courier-Bold /Encoding /WinAnsiEncoding >> ' : ''}'
          '>>$xobjects >> '
          '/Contents ${contentObjectNumbers[i]} 0 R >>\nendobj\n');

      final content =
          ZLibEncoder(level: 9).convert(utf8.encode(page.contentStream));
      final contentObject = contentObjectNumbers[i];
      offsets[contentObject] = pdf.length;
      writeAscii('$contentObject 0 obj\n<< /Length ${content.length} '
          '/Filter /FlateDecode >>\nstream\n');
      pdf.add(content);
      writeAscii('\nendstream\nendobj\n');
    }

    offsets[5] = pdf.length;
    writeAscii('5 0 obj\n<< /Type /Font /Subtype /Type1 '
        '/BaseFont /Courier /Encoding /WinAnsiEncoding >>\nendobj\n');

    offsets[6] = pdf.length;
    writeAscii('6 0 obj\n<< /Title ${_pdfTitle(title)} '
        '/Producer (Ardestan IDE) >>\nendobj\n');

    for (final image in uniqueImages) {
      final imageObject = imageObjectNumbers[image.name]!;
      final smask = smaskObjectNumbers[image.name];
      offsets[imageObject] = pdf.length;
      final decode = image.decodeArray == null
          ? ''
          : ' /Decode [${image.decodeArray!.map((v) => pdfNumber(v, 1)).join(' ')}]';
      writeAscii('$imageObject 0 obj\n'
          '<< /Type /XObject /Subtype /Image '
          '/Width ${image.width} /Height ${image.height} '
          '/ColorSpace /${image.colorSpace} /BitsPerComponent 8 '
          '/Filter /${image.filter}$decode'
          '${smask == null ? '' : ' /SMask $smask 0 R'} '
          '/Length ${image.stream.length} >>\nstream\n');
      pdf.add(image.stream);
      writeAscii('\nendstream\nendobj\n');
      if (smask != null) {
        offsets[smask] = pdf.length;
        writeAscii('$smask 0 obj\n'
            '<< /Type /XObject /Subtype /Image '
            '/Width ${image.width} /Height ${image.height} '
            '/ColorSpace /DeviceGray /BitsPerComponent 8 '
            '/Filter /FlateDecode '
            '/Length ${image.alphaStream!.length} >>\nstream\n');
        pdf.add(image.alphaStream!);
        writeAscii('\nendstream\nendobj\n');
      }
    }

    final xref = pdf.length;
    final buf = StringBuffer();
    buf.write('xref\n0 ${objectCount + 1}\n0000000000 65535 f \n');
    for (var i = 1; i <= objectCount; i++) {
      buf.write('${offsets[i].toString().padLeft(10, '0')} 00000 n \n');
    }
    buf.write('trailer\n<< /Size ${objectCount + 1} /Root 1 0 R '
        '/Info 6 0 R >>\nstartxref\n');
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
