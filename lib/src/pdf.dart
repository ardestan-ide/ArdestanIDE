/// Vector PDF export of an Ardestan patch.
///
/// Faithful Dart port of `org.ardestan.pdf.PatchPdfGenerator` (Java).
///
/// The patch is not rendered as an image. The program data -- object
/// boxes, inlets, outlets, connections and comments -- is translated
/// into PDF drawing operators (rectangles, lines and text), so the
/// result is a vector document that stays sharp at any size and whose
/// ASCII text remains selectable text.
///
/// Layout, mirroring the Java version:
///  * one A4 page, portrait or landscape chosen by the patch aspect;
///  * patch bounds (instances + comments) plus a 6-unit margin;
///  * fit into the page with an 18pt (about 6mm) page margin and
///    no upscale cap, so even a small patch fills the page
///    (user request 2026-12-30: margins were excessive);
///  * a `cm` matrix scales the patch and flips the Y axis, so program
///    coordinates (y growing downwards) are used verbatim;
///  * object boxes: background rgb(246,248,248), black frame, inlet /
///    outlet rects 8x2 with the first and last flush with the box
///    edges, Courier text with baseline at 0.75 of the box height;
///  * connections: polylines through any bend points, width 1.2,
///    from outlet centre to inlet centre, drawn on top; a cord
///    with the jump symbol hops (semicircle arc) over cords it
///    crosses, as on the canvas;
///  * comments first (as on the canvas), coloured, multi-line;
///  * invalid objects: red dashed frame, no inlets/outlets;
///  * hand-written PDF 1.4, FlateDecode content stream
///    (dart:io [ZLibEncoder]), classic xref table.
///
/// Non-ASCII text: like the Java version (which emits glyph
/// outlines via AWT `Font.createGlyphVector`), non-ASCII characters
/// are drawn as filled glyph-outline paths, extracted by the
/// small pure-Dart TrueType (`glyf`) parser in
/// `truetype_font.dart`. A system font is located at runtime (see
/// [FontResolver.systemFontPaths]: MS Gothic / Meiryo / Yu Gothic
/// on Windows, Hiragino / Arial Unicode on macOS, Noto CJK /
/// DejaVu on Linux),
/// or the font named by the `ARDESTAN_PDF_FONT` environment
/// variable / [PatchPdfGenerator.fontPathOverride] when set (that
/// override is then the only font tried). CFF-flavoured OpenType
/// fonts (`OTTO` faces, e.g. many Noto CJK / Hiragino builds) have
/// no `glyf` table and are skipped gracefully. When no suitable
/// font or glyph is found, the character falls back to a '?'
/// placeholder in Courier. Either way the advance is the one the
/// Java layout assumes (1 em for code units >= 0x1100, i.e.
/// full-width, 0.6 em otherwise), so layout, bounds and box widths
/// match the Java output. Glyph outlines are not selectable text;
/// ASCII runs remain selectable Courier text.
///
/// The three layers are separate files: this one is the public API
/// plus patch layout / drawing operators, `pdf_document.dart` is
/// PDF 1.4 assembly (objects, xref, content-stream compression),
/// and `truetype_font.dart` is font selection, TrueType parsing
/// and glyph outlines.
library;

import 'dart:io';
import 'dart:math' as math;

import 'errors.dart';
import 'model.dart';
import 'pdf_document.dart';
import 'wire_geometry.dart';
import 'truetype_font.dart';

class PatchPdfGenerator {
  // The same geometry as the canvas (ObjectBox / GUIFont).
  static const double defaultFontSize = 14.0;
  static const int defaultBoxHeight = 16;
  static const int inletWidth = 8;
  static const int inletHeight = 2;
  static const int inletGap = 4;
  static const int outletWidth = 8;
  static const int outletHeight = 2;
  static const int outletGap = 4;

  /// Courier advance width is 600/1000 em.
  static const double courierAdvance = 0.6;

  /// Explicit TrueType font file (`.ttf` / `.ttc`) to take
  /// non-ASCII glyph outlines from. When non-null this overrides
  /// both the `ARDESTAN_PDF_FONT` environment variable and the
  /// system font search, and is the only font tried; intended for
  /// tests and for embedding applications that ship a font. The
  /// parsed font is cached (keyed by path, size and mtime).
  static String? fontPathOverride;

  // A4 in points.
  static const double a4Short = 595.28;
  static const double a4Long = 841.89;
  static const double pageMargin = 18.0;
  static const double patchMargin = 6.0;

  PatchPdfGenerator._();

  /// Generates the PDF document bytes for [program].
  static List<int> generatePdf(ArProgram program,
      {String title = 'Ardestan Patch'}) {
    // ------------------------------------------------------
    // Bounds of the patch, in program coordinates.
    var minX = double.infinity;
    var minY = double.infinity;
    var maxX = double.negativeInfinity;
    var maxY = double.negativeInfinity;

    final nameToInstance = <String, ArInstance>{};
    for (final i in program.instances) {
      if (nameToInstance.containsKey(i.instanceName)) {
        // Mirror the generator: duplicate names make cords
        // ambiguous, so they are an error instead of silently
        // attaching every cord to the last instance (audit L5).
        throw ArdestanPatchException(
            'Duplicate instance name "${i.instanceName}" in one '
            'patch; connections would be ambiguous.',
            path: i.instanceName,
            nextAction: 'Rename one of the objects, then export again.');
      }
      nameToInstance[i.instanceName] = i;
      minX = math.min(minX, i.x.toDouble());
      minY = math.min(minY, i.y.toDouble());
      maxX = math.max(maxX, i.x + _boxWidth(i));
      maxY = math.max(maxY, i.y + _boxHeight(i));
    }
    for (final c in program.comments) {
      minX = math.min(minX, c.x.toDouble());
      minY = math.min(minY, c.y.toDouble());
      maxX = math.max(maxX, c.x + _commentWidth(c));
      maxY = math.max(maxY, c.y + _commentHeight(c));
    }
    // Bend points can route a cord outside the boxes/comments
    // bounds; include them (of drawable cords only) so the
    // whole wire fits the page.
    for (final c in program.connections) {
      if (_connectionPolyline(c, nameToInstance) == null) continue;
      for (final p in c.points) {
        if (!p.x.isFinite || !p.y.isFinite) continue;
        minX = math.min(minX, p.x);
        minY = math.min(minY, p.y);
        maxX = math.max(maxX, p.x);
        maxY = math.max(maxY, p.y);
      }
    }
    if (minX == double.infinity) {
      minX = 0;
      minY = 0;
      maxX = 400;
      maxY = 300;
    }
    minX -= patchMargin;
    minY -= patchMargin;
    maxX += patchMargin;
    maxY += patchMargin;
    final patchW = maxX - minX;
    final patchH = maxY - minY;

    // ------------------------------------------------------
    // Fit the patch into an A4 page, filling it (no upscale cap).
    final landscape = patchW > patchH;
    final pageW = landscape ? a4Long : a4Short;
    final pageH = landscape ? a4Short : a4Long;
    final scale = math.min(
        (pageW - pageMargin * 2) / patchW, (pageH - pageMargin * 2) / patchH);
    final tx = (pageW - patchW * scale) / 2 - minX * scale;
    final ty = (pageH + patchH * scale) / 2 + minY * scale;

    // ------------------------------------------------------
    // The content stream: PDF operators in program coordinates.
    // The cm matrix scales the patch and flips the y axis, so
    // y grows downwards exactly as in the .ard file.
    final cs = StringBuffer();
    cs.write('q ${_scaleNumber(scale)} 0 0 ${_scaleNumber(-scale)} '
        '${pdfNumber(tx, 2)} ${pdfNumber(ty, 2)} cm\n');

    // Resolved lazily on the first non-ASCII character and then
    // reused for the whole export: resolving (which stats every
    // candidate font) per rune made non-ASCII export ~40x slower
    // than ASCII (audit L4).
    final fonts = _LazyFontResolver();

    // Comments first, as on the canvas.
    for (final c in program.comments) {
      _appendComment(cs, c, fonts);
    }

    // Object boxes.
    for (final i in program.instances) {
      _appendObjectBox(cs, i, fonts);
    }

    // Connections on top, as on the canvas.
    cs.write('0 0 0 RG\n1.2 w\n');
    final polylines = <List<ArWirePoint>?>[
      for (final c in program.connections)
        _connectionPolyline(c, nameToInstance),
    ];
    for (var i = 0; i < program.connections.length; i++) {
      final polyline = polylines[i];
      if (polyline == null) continue;
      final crossings = program.connections[i].jump
          ? wireJumpCrossings(polyline, [
              for (var j = 0; j < polylines.length; j++)
                if (j != i && polylines[j] != null) polylines[j]!,
            ])
          : const <WireJumpCrossing>[];
      _appendConnection(cs, polyline, crossings);
    }
    cs.write('Q\n');

    return PdfDocument.assemble(
      contentStream: cs.toString(),
      pageWidth: pageW,
      pageHeight: pageH,
      title: title,
    );
  }

  /// Writes [generatePdf] output to [path]. Callers pass the patch
  /// file name as [title] (canonical, audit C11; the app and CLI
  /// do). When [title] is omitted
  /// the file name is used, as the Java command line tool does.
  static Future<void> writePdf(ArProgram program, String path,
      {String? title}) async {
    final effectiveTitle = title ?? path.split(RegExp(r'[/\\]')).last;
    await File(path).writeAsBytes(generatePdf(program, title: effectiveTitle));
  }

  /// The cm scale factor. Four decimals as before, except that a
  /// patch spanning ~10^9 units has a scale below 0.00005, which
  /// four decimals would round to `0.0000`, collapsing the whole
  /// drawing to a point (audit M10); such scales are printed
  /// with enough decimals to stay non-zero. (PDF numbers have
  /// no exponent notation.)
  static String _scaleNumber(double scale) {
    if (!scale.isFinite) return '0.0000';
    if (scale.abs() >= 0.00005) return pdfNumber(scale, 4);
    var text = scale.toStringAsFixed(12);
    while (text.endsWith('0')) {
      text = text.substring(0, text.length - 1);
    }
    return text;
  }

  // ----------------------------------------------------------
  // Object boxes

  static String _boxText(ArInstance i) {
    if (i.boxText.isNotEmpty) return i.boxText;
    final buf = StringBuffer(i.className);
    for (final arg in i.args) {
      buf.write(' ${arg.value}');
    }
    return buf.toString();
  }

  static double _fontSize(ArInstance i) {
    // ObjectBox scales the font with the box height. Clamped so
    // a corrupt box height cannot emit an absurd Tf size
    // (audit M10).
    final fs = defaultFontSize * _boxHeight(i) / defaultBoxHeight;
    return fs > 512 ? 512 : fs;
  }

  static double _boxHeight(ArInstance i) =>
      i.h > 0 ? i.h.toDouble() : defaultBoxHeight.toDouble();

  /// Effective inlet/outlet count for drawing: the stored count
  /// clamped to the framework maxima, so a corrupt count cannot
  /// make the box (or the port loop) enormous (audit L5/M10).
  static int _portCount(ArInstance i, bool inlet) {
    final n = inlet ? i.numOfInlets : i.numOfOutlets;
    final max = inlet ? 5 : 8;
    return n < 0 ? 0 : (n > max ? max : n);
  }

  static double _boxWidth(ArInstance i) {
    // The canvas recomputes the width from the text: text width
    // plus the "__" margin on both sides, and at least wide
    // enough for the inlets and the outlets.
    final fs = _fontSize(i);
    // Text width with the same advance the text is drawn with
    // (1 em for full-width characters): using the UTF-16 length
    // at Courier advance made Japanese box text overflow its
    // box (audit M11). ASCII widths are unchanged.
    var w = _textWidth(_boxText(i), fs) + 2 * (2 * courierAdvance * fs);
    final inlets = _portCount(i, true);
    if (inlets > 0) {
      w = math.max(
          w, (inlets * inletWidth + (inlets - 1) * inletGap).toDouble());
    }
    final outlets = _portCount(i, false);
    if (outlets > 0) {
      w = math.max(
          w, (outlets * outletWidth + (outlets - 1) * outletGap).toDouble());
    }
    return math.max(w, i.w.toDouble());
  }

  static (double, double) _inletCenter(ArInstance i, int inletNo) {
    var gap = 0.0;
    final inlets = _portCount(i, true);
    if (inlets >= 2) {
      gap = (_boxWidth(i) - inlets * inletWidth) / (inlets - 1);
    }
    final x = (inletWidth + gap) * inletNo + inletWidth / 2.0 + i.x;
    return (x, i.y.toDouble());
  }

  /// The drawable polyline of a cord (outlet centre, bend
  /// points, inlet centre), or null when an endpoint instance
  /// is missing or a port number is out of range: a cord to a
  /// port the box does not have used to be drawn far outside
  /// the page; skip it instead (audit L5). The generator
  /// rejects such cords at build time. Non-finite bend points
  /// (only settable programmatically; the loader drops them)
  /// are skipped so they cannot emit invalid operators.
  static List<ArWirePoint>? _connectionPolyline(
    ArConnection c,
    Map<String, ArInstance> nameToInstance,
  ) {
    final src = nameToInstance[c.src];
    final dst = nameToInstance[c.dest];
    if (src == null || dst == null) return null;
    if (c.outletNo < 0 ||
        c.outletNo >= _portCount(src, false) ||
        c.inletNo < 0 ||
        c.inletNo >= _portCount(dst, true)) {
      return null;
    }
    final o = _outletCenter(src, c.outletNo);
    final inlet = _inletCenter(dst, c.inletNo);
    return <ArWirePoint>[
      ArWirePoint(o.$1, o.$2),
      for (final p in c.points)
        if (p.x.isFinite && p.y.isFinite) p,
      ArWirePoint(inlet.$1, inlet.$2),
    ];
  }

  /// One cord as a stroked path. Without crossings this is the
  /// plain polyline (`m`, one `l` per vertex, `S`) -- for a
  /// straight cord byte-identical to the pre-bend output. At a
  /// jump crossing the line breaks and a semicircle hops over
  /// the crossed cord, bulging to the same side as on the
  /// canvas: always upward for a horizontal cord (left for a
  /// vertical one), whichever way the cord runs -- see
  /// [wireJumpNormal].
  static void _appendConnection(
    StringBuffer cs,
    List<ArWirePoint> polyline,
    List<WireJumpCrossing> crossings,
  ) {
    String pt(ArWirePoint p) => '${pdfNumber(p.x, 2)} ${pdfNumber(p.y, 2)}';
    cs.write('${pt(polyline.first)} m ');
    var nextCrossing = 0;
    for (var i = 0; i + 1 < polyline.length; i++) {
      final a = polyline[i];
      final b = polyline[i + 1];
      final dx = b.x - a.x;
      final dy = b.y - a.y;
      final length = math.sqrt(dx * dx + dy * dy);
      while (nextCrossing < crossings.length &&
          crossings[nextCrossing].segment == i &&
          length > 0) {
        final crossing = crossings[nextCrossing++];
        final ux = dx / length;
        final uy = dy / length;
        // Normal the hop bulges towards: always the upward
        // side (left for a vertical cord), independent of the
        // cord's direction of travel.
        final normal = wireJumpNormal(ux, uy);
        final nx = normal.x;
        final ny = normal.y;
        final r = crossing.radius;
        final start = ArWirePoint(
          crossing.center.x - ux * r,
          crossing.center.y - uy * r,
        );
        final mid = ArWirePoint(
          crossing.center.x + nx * r,
          crossing.center.y + ny * r,
        );
        final end = ArWirePoint(
          crossing.center.x + ux * r,
          crossing.center.y + uy * r,
        );
        // Semicircle as two quarter arcs, cubic-approximated
        // with the usual kappa = 4/3 * (sqrt(2) - 1).
        const kappa = 0.5522847498307936;
        ArWirePoint offset(ArWirePoint p, double du, double dn) => ArWirePoint(
              p.x + ux * du + nx * dn,
              p.y + uy * du + ny * dn,
            );
        cs.write('${pt(start)} l '
            '${pt(offset(start, 0, kappa * r))} '
            '${pt(offset(mid, -kappa * r, 0))} ${pt(mid)} c '
            '${pt(offset(mid, kappa * r, 0))} '
            '${pt(offset(end, 0, kappa * r))} ${pt(end)} c ');
      }
      cs.write('${pt(b)} l ');
    }
    cs.write('S\n');
  }

  static (double, double) _outletCenter(ArInstance i, int outletNo) {
    var gap = 0.0;
    final outlets = _portCount(i, false);
    if (outlets >= 2) {
      gap = (_boxWidth(i) - outlets * outletWidth) / (outlets - 1);
    }
    final x = (outletWidth + gap) * outletNo + outletWidth / 2.0 + i.x;
    return (x, i.y + _boxHeight(i));
  }

  static void _appendObjectBox(
      StringBuffer cs, ArInstance i, _LazyFontResolver fonts) {
    final w = _boxWidth(i);
    final h = _boxHeight(i);
    final fs = _fontSize(i);

    // Background: Color(246, 248, 248) on the canvas.
    cs.write('0.965 0.973 0.973 rg '
        '${pdfNumber(i.x.toDouble(), 2)} ${pdfNumber(i.y.toDouble(), 2)} '
        '${pdfNumber(w, 2)} ${pdfNumber(h, 2)} re f\n');

    // The text, baseline at 0.75 of the box height as drawn.
    final margin = 2 * courierAdvance * fs;
    _appendText(cs, _boxText(i), i.x + margin + 1, i.y + h * 0.75 - 1, fs, 0, 0,
        0, fonts);

    if (!i.valid) {
      // Invalid objects are drawn with a red dashed frame
      // and no inlets/outlets.
      cs.write('0.914 0.247 0.200 RG 1 w [5 2] 0 d '
          '${pdfNumber(i.x.toDouble(), 2)} ${pdfNumber(i.y.toDouble(), 2)} '
          '${pdfNumber(w, 2)} ${pdfNumber(h, 2)} re S [] 0 d\n');
      return;
    }

    cs.write('0 0 0 RG\n1 w\n');
    _appendPorts(cs, i, true, w);
    _appendPorts(cs, i, false, w);
    cs.write('${pdfNumber(i.x.toDouble(), 2)} ${pdfNumber(i.y.toDouble(), 2)} '
        '${pdfNumber(w, 2)} ${pdfNumber(h, 2)} re S\n');
  }

  static void _appendPorts(
      StringBuffer cs, ArInstance i, bool inlet, double boxW) {
    final num = _portCount(i, inlet);
    final portW = inlet ? inletWidth : outletWidth;
    final portH = inlet ? inletHeight : outletHeight;
    final y = inlet ? i.y.toDouble() : i.y + _boxHeight(i) - portH;
    for (var n = 0; n < num; n++) {
      final center = inlet ? _inletCenter(i, n) : _outletCenter(i, n);
      var x = center.$1 - portW / 2.0;
      // The first and the last port sit flush with the box edges.
      if (n == 0) {
        x = i.x.toDouble();
      } else if (n == num - 1) {
        x = i.x + boxW - portW;
      }
      cs.write('${pdfNumber(x, 2)} ${pdfNumber(y, 2)} $portW $portH re S\n');
    }
  }

  // ----------------------------------------------------------
  // Comments

  /// Comment lines: CRLF/CR line endings are line breaks (not
  /// '?' placeholders) and tabs expand to spaces, so width and
  /// drawing agree (audit L4).
  static List<String> _commentLines(ArComment c) => c.comment
      .split(RegExp(r'\r\n|\r|\n'))
      .map((line) => line.replaceAll('\t', '    '))
      .toList();

  /// Sanitised comment font size: non-finite or non-positive
  /// sizes (JSON `1e999`, a programmatic Infinity) fall back to
  /// the default and huge sizes are clamped, so the content
  /// stream never contains `Infinity Tf` (audit M10).
  static double _commentFontSize(ArComment c) {
    if (!c.fontSize.isFinite || c.fontSize <= 0) return defaultFontSize;
    return c.fontSize > 512 ? 512 : c.fontSize.toDouble();
  }

  static double _commentWidth(ArComment c) {
    var w = 0.0;
    for (final line in _commentLines(c)) {
      w = math.max(w, _textWidth(line, _commentFontSize(c)));
    }
    return w;
  }

  static double _commentHeight(ArComment c) =>
      _commentLines(c).length * _commentFontSize(c) * 1.2;

  static void _appendComment(
      StringBuffer cs, ArComment c, _LazyFontResolver fonts) {
    final fs = _commentFontSize(c);
    var y = c.y + fs; // baseline of the first line
    for (final line in _commentLines(c)) {
      _appendText(cs, line, c.x.toDouble(), y, fs, c.r, c.g, c.b, fonts);
      y += fs * 1.2;
    }
  }

  // ----------------------------------------------------------
  // Text

  static double _textWidth(String text, double fontSize) {
    var w = 0.0;
    // Iterate UTF-16 code units, as the Java version does.
    for (final unit in text.codeUnits) {
      // Full-width characters take one em, others Courier's 0.6 em.
      w += (unit < 0x1100 ? courierAdvance : 1.0) * fontSize;
    }
    return w;
  }

  static bool _isPdfTextChar(int unit) => unit >= 0x20 && unit < 0x7f;

  /// Appends one line of text with its baseline at (x, y) in program
  /// coordinates. ASCII runs are emitted as selectable PDF text in
  /// Courier. Non-ASCII characters are emitted as filled glyph
  /// outlines from a system TrueType font when one provides the
  /// glyph, and as '?' placeholders otherwise -- see the library
  /// doc comment. Both keep the Java layout advance.
  static void _appendText(StringBuffer cs, String text, double x, double y,
      double fontSize, int r, int g, int b, _LazyFontResolver fonts) {
    if (text.isEmpty) {
      return;
    }
    // Colours are clamped into the PDF 0..1 range: a corrupt
    // r=999/g=-5 used to emit `3.918 -0.020 ... rg` (audit M10).
    double channel(int v) => (v < 0 ? 0 : (v > 255 ? 255 : v)) / 255.0;
    cs.write('${pdfNumber(channel(r), 3)} ${pdfNumber(channel(g), 3)} '
        '${pdfNumber(channel(b), 3)} rg\n');

    var cursorX = x;
    var k = 0;
    final units = text.codeUnits;
    while (k < units.length) {
      final ascii = _isPdfTextChar(units[k]);
      final start = k;
      while (k < units.length && _isPdfTextChar(units[k]) == ascii) {
        k++;
      }
      final run = text.substring(start, k);
      // The y axis is flipped by the cm matrix; the text matrix
      // flips it back for the glyphs themselves.
      if (ascii) {
        cs.write('BT /F1 ${pdfNumber(fontSize, 2)} Tf 1 0 0 -1 '
            '${pdfNumber(cursorX, 2)} ${pdfNumber(y, 2)} Tm '
            '(${escapePdfString(run)}) Tj ET\n');
      } else {
        _appendNonAsciiRun(cs, run, cursorX, y, fontSize, fonts);
      }
      cursorX += _textWidth(run, fontSize);
    }
  }

  /// Advance of one Unicode code point in em, matching [_textWidth]
  /// (which iterates UTF-16 code units): an astral character is two
  /// full-width code units, hence 2 em.
  static double _runeAdvanceEm(int rune) {
    if (rune > 0xffff) {
      return 2.0;
    }
    return rune < 0x1100 ? courierAdvance : 1.0;
  }

  /// Emits a run of non-ASCII characters starting at ([x], [y])
  /// (baseline, program coordinates). Characters with a glyph in
  /// the resolved system font become filled outline paths; the
  /// rest are grouped into '?' placeholder TJ runs. The cursor
  /// advances by [_runeAdvanceEm] either way, so the run occupies
  /// exactly the width [_textWidth] computed for it.
  static void _appendNonAsciiRun(StringBuffer cs, String run, double x,
      double y, double fontSize, _LazyFontResolver fonts) {
    var cursorX = x;
    final fallback = StringBuffer();
    var fallbackX = x;

    void flushFallback() {
      if (fallback.isEmpty) {
        return;
      }
      // '?' placeholders, TJ-spaced so each code unit keeps the
      // advance _textWidth assumes (TJ numbers are in thousandths
      // of an em and are subtracted from the advance, hence the
      // negative sign for extra space). A Courier '?' itself
      // advances 0.6 em.
      final tj = StringBuffer('BT /F1 ${pdfNumber(fontSize, 2)} Tf 1 0 0 -1 '
          '${pdfNumber(fallbackX, 2)} ${pdfNumber(y, 2)} Tm [');
      for (final unit in fallback.toString().codeUnits) {
        final advanceEm = unit < 0x1100 ? courierAdvance : 1.0;
        final adjust = -((advanceEm - courierAdvance) * 1000).round();
        tj.write('(?) $adjust ');
      }
      tj.write('] TJ ET\n');
      cs.write(tj.toString());
      fallback.clear();
    }

    for (final rune in run.runes) {
      // Control characters keep the old '?' behaviour even if a
      // font happens to map them to a blank glyph.
      final outline = (rune >= 0x20 && rune != 0x7f)
          ? fonts.resolver.outlineFor(rune)
          : null;
      if (outline == null) {
        if (fallback.isEmpty) {
          fallbackX = cursorX;
        }
        fallback.writeCharCode(rune);
      } else {
        flushFallback();
        // An empty contour list is a real blank glyph (e.g.
        // U+3000 ideographic space): draw nothing, no '?'.
        if (outline.contours.isNotEmpty) {
          _appendGlyphPath(cs, outline, cursorX, y, fontSize);
        }
      }
      cursorX += _runeAdvanceEm(rune) * fontSize;
    }
    flushFallback();
  }

  /// Emits one glyph as a filled path. Font coordinates (y up,
  /// origin at the left side bearing on the baseline) are scaled
  /// by fontSize / unitsPerEm and mapped to program coordinates
  /// (y down) at ([x], [baselineY]); the surrounding `cm` matrix
  /// flips y back for the page. Quadratic TrueType segments are
  /// converted to cubic `c` operators; `f` uses the nonzero
  /// winding rule, as TrueType fill requires.
  static void _appendGlyphPath(StringBuffer cs, GlyphOutline outline, double x,
      double baselineY, double fontSize) {
    final scale = fontSize / outline.unitsPerEm;
    (double, double) map(GlyphPoint p) =>
        (x + p.x * scale, baselineY - p.y * scale);
    String pt((double, double) p) =>
        '${pdfGlyphNumber(p.$1)} ${pdfGlyphNumber(p.$2)}';

    for (final contour in outline.contours) {
      final points = _expandContour(contour);
      if (points.isEmpty) {
        continue;
      }
      final start = map(points.first);
      cs.write('${pt(start)} m ');
      var current = start;
      var i = 1;
      while (i < points.length) {
        final p = points[i];
        if (p.onCurve) {
          current = map(p);
          cs.write('${pt(current)} l ');
          i++;
        } else {
          // Quadratic segment current -> (control p) -> end, where
          // end is the next point, wrapping to the start point.
          final control = map(p);
          final end = i + 1 < points.length ? map(points[i + 1]) : start;
          final c1 = (
            current.$1 + 2 / 3 * (control.$1 - current.$1),
            current.$2 + 2 / 3 * (control.$2 - current.$2)
          );
          final c2 = (
            end.$1 + 2 / 3 * (control.$1 - end.$1),
            end.$2 + 2 / 3 * (control.$2 - end.$2)
          );
          cs.write('${pt(c1)} ${pt(c2)} ${pt(end)} c ');
          current = end;
          i += i + 1 < points.length ? 2 : 1;
        }
      }
      cs.write('h\n');
    }
    cs.write('f\n');
  }

  /// Expands a raw TrueType contour for path emission: inserts the
  /// implied on-curve midpoint between consecutive off-curve
  /// points (including across the wrap) and rotates the list so it
  /// starts at an on-curve point. Returns [] for degenerate
  /// contours of fewer than two points.
  static List<GlyphPoint> _expandContour(List<GlyphPoint> contour) {
    if (contour.length < 2) {
      return const [];
    }
    final expanded = <GlyphPoint>[];
    for (var i = 0; i < contour.length; i++) {
      final cur = contour[i];
      final next = contour[(i + 1) % contour.length];
      expanded.add(cur);
      if (!cur.onCurve && !next.onCurve) {
        expanded
            .add(GlyphPoint((cur.x + next.x) / 2, (cur.y + next.y) / 2, true));
      }
    }
    final startAt = expanded.indexWhere((p) => p.onCurve);
    if (startAt < 0) {
      return const [];
    }
    return [
      ...expanded.sublist(startAt),
      ...expanded.sublist(0, startAt),
    ];
  }
}

/// Lazily resolves the [FontResolver] for one PDF export, on the
/// first non-ASCII character, and reuses it for every following
/// rune. Resolving stats every candidate font file, so doing it
/// per rune (as before) dominated non-ASCII export time, while
/// an all-ASCII export should not touch the font system at all
/// (audit L4).
class _LazyFontResolver {
  FontResolver? _resolver;

  FontResolver get resolver => _resolver ??=
      FontResolver.forOverride(PatchPdfGenerator.fontPathOverride);
}
