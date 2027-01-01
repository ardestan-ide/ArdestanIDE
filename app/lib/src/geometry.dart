import 'package:ardestan/ardestan.dart';
import 'package:flutter/painting.dart';

/// Patch-space geometry mirroring Java `ObjectBox`/`CommentBox`:
/// height 16, inlet/outlet 8x2 with 4px gap, ports spread from the
/// left edge to the right edge of the box.
///
/// Text extents come from real font metrics ([TextPainter] with
/// the same style the painter draws with), as in Java
/// `ObjectBoxRenderer.updateDrawParameters` (string bounds plus
/// a two-character `__` margin on each side) and
/// `CommentBox.updateDrawParameters` (widest line, natural line
/// height per line). The stored `w`/`h` in the patch file are
/// not recomputed here: [boxSize] takes the maximum of the
/// measured width and the stored width, so a loaded patch keeps
/// its saved size (or grows to fit its text, as Java's draw-time
/// recomputation does), and saving an untouched patch does not
/// churn `w`/`h`. Boxes created or edited in the app get their
/// stored `w` synced to [boxSize] by the editor (see
/// EditorController.addObject/editInstanceText).
class PatchGeometry {
  PatchGeometry._();

  static const double boxHeight = 16;
  static const double portWidth = 8;
  static const double portHeight = 2;
  static const double portGap = 4;
  static const double fontSize = 14;

  /// Object-box font, as drawn by PatchPainter (Java GUIFont
  /// default: Courier / Courier New / Monospaced by platform).
  static const String boxFontFamily = 'Courier New';
  static const List<String> fontFallback = ['Courier', 'monospace'];

  /// Fallbacks for a comment font: a sans name (the Arial
  /// default, Helvetica, SansSerif, ...) falls back to other
  /// sans faces, not to Courier, so prose stays proportional
  /// on a machine without Arial (Linux: Liberation Sans /
  /// DejaVu Sans). Monospace names keep the Courier chain.
  static List<String> fontFallbackFor(String? fontName) {
    final name = (fontName ?? '').toLowerCase();
    const sansNames = [
      'arial',
      'helvetica',
      'sans',
      'liberation sans',
      'dejavu sans',
      'noto sans',
      'segoe',
      'roboto',
      'dialog',
    ];
    if (sansNames.any(name.contains)) {
      return const [
        'Helvetica',
        'Liberation Sans',
        'DejaVu Sans',
        'sans-serif',
      ];
    }
    return fontFallback;
  }

  /// Comment padding: 4px on each side horizontally (the painter
  /// draws at +4), 2px top/bottom. Java pads by twice the font
  /// leading instead, which is 0 for Courier; the small fixed
  /// padding keeps the selection rect off the glyphs.
  static const double commentPaddingX = 4;
  static const double commentPaddingY = 2;

  // Measurement cache: boxRect/commentRect are called per box,
  // per port and per connection on every paint and hit-test, and
  // TextPainter layout is the expensive part. Bounded by
  // clearing when full (a patch has far fewer distinct texts).
  static final Map<(String, double, String, bool), double> _widthCache = {};
  static final Map<(double, String), double> _lineHeightCache = {};

  static TextStyle _style(
    double size,
    String? fontName, {
    bool bold = false,
  }) => TextStyle(
    fontFamily: (fontName == null || fontName.isEmpty)
        ? boxFontFamily
        : fontName,
    fontFamilyFallback: fontFallbackFor(fontName),
    fontSize: size,
    fontWeight: bold ? FontWeight.bold : FontWeight.normal,
  );

  /// Width of [text] in [fontName] at [size], from the platform
  /// font's real advances (proportional fonts measure
  /// proportionally; CJK glyphs take their full advance).
  ///
  /// Java accepts any positive comment font size, so a huge
  /// stored size must not make TextPainter lay out at that size:
  /// measurement happens at most at 256px and scales linearly
  /// (font advances scale linearly), keeping rects finite.
  static double textWidth(
    String text, [
    double size = fontSize,
    String? fontName,
    bool bold = false,
  ]) {
    if (text.isEmpty) return 0;
    final effectiveSize = (size.isFinite && size > 0) ? size : fontSize;
    final family = (fontName == null || fontName.isEmpty)
        ? boxFontFamily
        : fontName;
    final key = (text, effectiveSize, family, bold);
    final cached = _widthCache[key];
    if (cached != null) return cached;
    final measureSize = effectiveSize > 256 ? 256.0 : effectiveSize;
    double width;
    try {
      final painter = TextPainter(
        text: TextSpan(text: text, style: _style(measureSize, family, bold: bold)),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
      width = painter.width * (effectiveSize / measureSize);
      painter.dispose();
    } catch (_) {
      width = _approxTextWidth(text, effectiveSize);
    }
    if (!width.isFinite) width = _approxTextWidth(text, effectiveSize);
    if (_widthCache.length >= 1024) _widthCache.clear();
    _widthCache[key] = width;
    return width;
  }

  /// Natural line height of [fontName] at [size] (Java
  /// `FontMetrics.getHeight() + getLeading()`): the painter's
  /// own line height with no forced `height` multiplier, scaled
  /// like [textWidth] for huge sizes.
  static double lineHeight(double size, [String? fontName]) {
    final effectiveSize = (size.isFinite && size > 0) ? size : fontSize;
    final family = (fontName == null || fontName.isEmpty)
        ? boxFontFamily
        : fontName;
    final key = (effectiveSize, family);
    final cached = _lineHeightCache[key];
    if (cached != null) return cached;
    final measureSize = effectiveSize > 256 ? 256.0 : effectiveSize;
    double height;
    try {
      final painter = TextPainter(
        text: TextSpan(text: 'Ag', style: _style(measureSize, family)),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
      height = painter.height * (effectiveSize / measureSize);
      painter.dispose();
    } catch (_) {
      height = effectiveSize * 1.25;
    }
    if (!height.isFinite || height <= 0) height = effectiveSize * 1.25;
    if (_lineHeightCache.length >= 256) _lineHeightCache.clear();
    _lineHeightCache[key] = height;
    return height;
  }

  /// Fallback advance estimate (Courier 0.6em half-width, 1em
  /// full-width) if font measurement is unavailable.
  static double _approxTextWidth(String text, double size) {
    var width = 0.0;
    for (final rune in text.runes) {
      width += (_isFullWidth(rune) ? 1.0 : 0.6) * size;
    }
    return width;
  }

  static bool _isFullWidth(int rune) =>
      (rune >= 0x1100 && rune <= 0x115F) || // Hangul Jamo
      (rune >= 0x2E80 && rune <= 0xA4CF) || // CJK radicals..Yi
      (rune >= 0xAC00 && rune <= 0xD7A3) || // Hangul syllables
      (rune >= 0xF900 && rune <= 0xFAFF) || // CJK compat ideographs
      (rune >= 0xFE30 && rune <= 0xFE6F) || // CJK compat forms
      (rune >= 0xFF00 && rune <= 0xFF60) || // full-width forms
      (rune >= 0xFFE0 && rune <= 0xFFE6) ||
      (rune >= 0x20000 && rune <= 0x3FFFD); // CJK ext. planes

  /// Java `textHorizontalMargin`: width of `__` in the box font,
  /// applied on both sides of the box text.
  static double get textHorizontalMargin => textWidth('__');

  /// Width a row of [count] ports needs (Java `updateDrawParameters`:
  /// `portWidth * count + portGap * (count - 1)`).
  static double portRowWidth(int count) =>
      count <= 0 ? 0 : portWidth * count + portGap * (count - 1);

  /// Final rendered size of an object box, port rows included: the
  /// width covers the measured text plus both `__` margins, the
  /// stored width, and both the inlet row (top) and the outlet
  /// row (bottom), as in Java. Rounded up to whole patch units,
  /// like Java's integer `scaledWidth`/`setWidth(ceil(...))`, so
  /// the stored `w` synced from this size reproduces it exactly.
  static Size boxSize(ArInstance i) {
    var w = textWidth(i.boxText) + textHorizontalMargin * 2;
    if (i.w.toDouble() > w) w = i.w.toDouble();
    final inlets = portRowWidth(i.numOfInlets);
    if (inlets > w) w = inlets;
    final outlets = portRowWidth(i.numOfOutlets);
    if (outlets > w) w = outlets;
    final h = i.h.toDouble() < boxHeight ? boxHeight : i.h.toDouble();
    return Size(w.ceilToDouble(), h);
  }

  static Rect boxRect(ArInstance i) {
    final size = boxSize(i);
    return Rect.fromLTWH(
      i.x.toDouble(),
      i.y.toDouble(),
      size.width,
      size.height,
    );
  }

  static double _portCenterX(Rect r, int index, int count) {
    if (count <= 1) return r.left + portWidth / 2;
    final gap = (r.width - count * portWidth) / (count - 1);
    return r.left + (portWidth + gap) * index + portWidth / 2;
  }

  static Offset inletCenter(ArInstance i, int inletNo) {
    final r = boxRect(i);
    return Offset(_portCenterX(r, inletNo, i.numOfInlets), r.top);
  }

  static Offset outletCenter(ArInstance i, int outletNo) {
    final r = boxRect(i);
    return Offset(_portCenterX(r, outletNo, i.numOfOutlets), r.bottom);
  }

  /// Final rendered size of a comment box with [text] in
  /// [fontName] at [size]: widest measured line plus padding,
  /// natural line height per line plus padding (Java CommentBox,
  /// which pads by the leading instead).
  static Size commentSizeForText(
    String text, {
    double size = fontSize,
    String? fontName,
  }) {
    // Java accepts any positive comment font size (<= 0 becomes
    // the default 14 in the dialog); geometry follows the stored
    // size as-is. Only a non-finite / non-positive stored size
    // falls back to the default so rects stay finite (M16), and
    // measurement of a huge size is scaled, not laid out at full
    // size (see textWidth). The PDF exporter's own clamp is
    // separate (lib/src/pdf.dart).
    final effectiveSize = (size.isFinite && size > 0) ? size : fontSize;
    // Heading lines (`#` / `##` / `###`, see comment_style.dart)
    // measure at their scaled, bold size; the marker itself is
    // not drawn and takes no width.
    var longestWidth = 0.0;
    var textHeight = 0.0;
    for (final line in parseCommentLines(text)) {
      final lineSize = line.fontSize(effectiveSize);
      final lineWidth = textWidth(line.text, lineSize, fontName, line.bold);
      if (lineWidth > longestWidth) longestWidth = lineWidth;
      textHeight += lineHeight(lineSize, fontName);
    }
    final w = longestWidth + commentPaddingX * 2;
    final h = textHeight + commentPaddingY * 2;
    return Size((w < 24 ? 24 : w).ceilToDouble(), h.ceilToDouble());
  }

  /// Placement rect of an image. A non-positive stored size
  /// (hand-edited file) reads as 100, matching the PDF
  /// exporter's rule, so hit-testing/drawing stay finite.
  static Rect imageRect(ArPatchImage image) => Rect.fromLTWH(
    image.x.toDouble(),
    image.y.toDouble(),
    image.w > 0 ? image.w.toDouble() : 100,
    image.h > 0 ? image.h.toDouble() : 100,
  );

  /// Placement rect of a button annotation. A non-positive
  /// stored size (hand-edited file) reads as the default
  /// 200x28, matching the PDF exporter's rule.
  static Rect buttonRect(ArPatchButton button) => Rect.fromLTWH(
    button.x.toDouble(),
    button.y.toDouble(),
    button.w > 0 ? button.w.toDouble() : 200,
    button.h > 0 ? button.h.toDouble() : 28,
  );

  static Rect commentRect(ArComment c) {
    final size = commentSizeForText(
      c.comment,
      size: c.fontSize,
      fontName: c.fontName,
    );
    return Rect.fromLTWH(
      c.x.toDouble(),
      c.y.toDouble(),
      size.width,
      size.height,
    );
  }

  /// Distance from [p] to segment [a]-[b] (for connection hit-testing).
  static double distanceToSegment(Offset p, Offset a, Offset b) {
    final ab = b - a;
    final len2 = ab.dx * ab.dx + ab.dy * ab.dy;
    if (len2 == 0) return (p - a).distance;
    var t = ((p - a).dx * ab.dx + (p - a).dy * ab.dy) / len2;
    t = t.clamp(0.0, 1.0);
    return (p - (a + ab * t)).distance;
  }

  // ---------------------------------------------------------------
  // Bent wires (bend points + jump symbol). The maths lives in
  // the core package (wire_geometry.dart) so the PDF exporter
  // draws the same wire; these are the Offset adapters.

  static ArWirePoint toWirePoint(Offset p) => ArWirePoint(p.dx, p.dy);

  static Offset fromWirePoint(ArWirePoint p) => Offset(p.x, p.y);

  /// Full polyline of [conn] between its port centres: outlet,
  /// bend points (fixed in patch coordinates; moving a box only
  /// moves the endpoints), inlet.
  static List<Offset> wirePoints(
    ArConnection conn,
    ArInstance src,
    ArInstance dest,
  ) => [
    outletCenter(src, conn.outletNo),
    for (final p in conn.points) fromWirePoint(p),
    inletCenter(dest, conn.inletNo),
  ];

  /// Distance from [p] to the nearest segment of [polyline].
  static double distanceToPolyline(Offset p, List<Offset> polyline) {
    var best = double.infinity;
    for (var i = 0; i + 1 < polyline.length; i++) {
      final d = distanceToSegment(p, polyline[i], polyline[i + 1]);
      if (d < best) best = d;
    }
    return best;
  }

  /// Nearest point on [polyline] to [p] and its segment index;
  /// a bend point inserted there goes into
  /// `ArConnection.points` at index `segment`.
  static ({Offset point, int segment})? projectionOnPolyline(
    Offset p,
    List<Offset> polyline,
  ) {
    final hit = wireProjection(toWirePoint(p), [
      for (final q in polyline) toWirePoint(q),
    ]);
    if (hit == null) return null;
    return (point: fromWirePoint(hit.point), segment: hit.segment);
  }

  // ---------------------------------------------------------------
  // Object drag snapping (PowerPoint style): while dragging,
  // the moving boxes' left / centre / right (and top / middle
  // / bottom) snap to the same anchors of the stationary
  // boxes when within tolerance, and a guide line shows the
  // alignment. Holding Option/Alt or Ctrl (Cmd on macOS)
  // during the drag disables it for fine adjustment; arrow
  // keys never snap (they move 1 unit at a time).

  /// Snap a proposed drag position. [moving] are the rects
  /// the selection would occupy without snapping, [stationary]
  /// the rects of everything not being dragged. Returns the
  /// adjustment to add to the drag delta (zero on an axis
  /// with no anchor within [tolerance]) and the guide lines
  /// to draw. Per axis the nearest anchor pair wins; every
  /// stationary anchor that the chosen adjustment also aligns
  /// gets its own guide.
  static DragSnap snapDrag(
    List<Rect> moving,
    List<Rect> stationary,
    double tolerance,
  ) {
    if (moving.isEmpty || stationary.isEmpty || tolerance < 0) {
      return const DragSnap(Offset.zero, []);
    }
    final x = _snapAxis(
      [for (final r in moving) (r.left, r.center.dx, r.right)],
      [for (final r in stationary) (r.left, r.center.dx, r.right)],
      tolerance,
    );
    final y = _snapAxis(
      [for (final r in moving) (r.top, r.center.dy, r.bottom)],
      [for (final r in stationary) (r.top, r.center.dy, r.bottom)],
      tolerance,
    );
    final guides = <SnapGuide>[];
    if (x != null) {
      for (final s in stationary) {
        for (final anchor in [s.left, s.center.dx, s.right]) {
          final aligned = moving.any(
            (m) => [
              m.left,
              m.center.dx,
              m.right,
            ].any((a) => (a + x - anchor).abs() < 0.001),
          );
          if (aligned) {
            var start = s.top;
            var end = s.bottom;
            for (final m in moving) {
              if (m.top < start) start = m.top;
              if (m.bottom > end) end = m.bottom;
            }
            guides.add(
              SnapGuide(
                vertical: true,
                position: anchor,
                start: start - 8,
                end: end + 8,
              ),
            );
            break; // one guide per stationary box per axis
          }
        }
      }
    }
    if (y != null) {
      for (final s in stationary) {
        for (final anchor in [s.top, s.center.dy, s.bottom]) {
          final aligned = moving.any(
            (m) => [
              m.top,
              m.center.dy,
              m.bottom,
            ].any((a) => (a + y - anchor).abs() < 0.001),
          );
          if (aligned) {
            var start = s.left;
            var end = s.right;
            for (final m in moving) {
              if (m.left < start) start = m.left;
              if (m.right > end) end = m.right;
            }
            guides.add(
              SnapGuide(
                vertical: false,
                position: anchor,
                start: start - 8,
                end: end + 8,
              ),
            );
            break;
          }
        }
      }
    }
    return DragSnap(Offset(x ?? 0, y ?? 0), guides);
  }

  /// Nearest anchor adjustment on one axis, or null when no
  /// moving anchor is within [tolerance] of a stationary one.
  static double? _snapAxis(
    List<(double, double, double)> moving,
    List<(double, double, double)> stationary,
    double tolerance,
  ) {
    double? best;
    for (final m in moving) {
      for (final s in stationary) {
        for (final ma in [m.$1, m.$2, m.$3]) {
          for (final sa in [s.$1, s.$2, s.$3]) {
            final adjustment = sa - ma;
            if (adjustment.abs() <= tolerance &&
                (best == null || adjustment.abs() < best.abs())) {
              best = adjustment;
            }
          }
        }
      }
    }
    return best;
  }

  /// Bend-point drag snapping: when [p] is within [tolerance]
  /// of horizontal/vertical alignment with a neighbouring
  /// vertex (the vertex before/after the bend point), snap
  /// that coordinate to the neighbour's, so orthogonal runs
  /// stay exactly orthogonal while dragging.
  static Offset snapBendPoint(
    Offset p,
    List<Offset> neighbours,
    double tolerance,
  ) {
    var x = p.dx;
    var y = p.dy;
    var bestX = tolerance;
    var bestY = tolerance;
    for (final n in neighbours) {
      final dx = (p.dx - n.dx).abs();
      if (dx <= bestX) {
        bestX = dx;
        x = n.dx;
      }
      final dy = (p.dy - n.dy).abs();
      if (dy <= bestY) {
        bestY = dy;
        y = n.dy;
      }
    }
    return Offset(x, y);
  }
}

/// One alignment guide line shown while a drag is snapped:
/// a vertical line at x = [position] spanning y
/// [start]..[end], or a horizontal line at y = [position]
/// spanning x [start]..[end] (patch coordinates).
class SnapGuide {
  const SnapGuide({
    required this.vertical,
    required this.position,
    required this.start,
    required this.end,
  });

  final bool vertical;
  final double position;
  final double start;
  final double end;
}

/// Result of [PatchGeometry.snapDrag]: the adjustment to add
/// to the drag delta, and the guide lines to draw (empty
/// when nothing snapped).
class DragSnap {
  const DragSnap(this.adjustment, this.guides);

  final Offset adjustment;
  final List<SnapGuide> guides;
}
