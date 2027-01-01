import 'dart:math' as math;

import 'package:ardestan/ardestan.dart';
import 'package:flutter/material.dart';

import 'editor_state.dart';
import 'geometry.dart';
import 'patch_image_cache.dart';

/// Canvas palette, shared with Java: white canvas, pale
/// blue-grey boxes, near-black wires/text, a saturated blue
/// reserved for selection, and red reserved for invalid
/// boxes. The snap guide uses a deep teal -- related to the
/// box tint, clearly distinct from both selection blue and
/// invalid red -- drawn dashed so it reads as a temporary
/// alignment aid rather than another wire.
const Color boxBackground = Color.fromARGB(255, 246, 248, 248);
const Color selectedColor = Color.fromARGB(255, 32, 70, 240);
const Color invalidColor = Color.fromARGB(255, 233, 63, 51);
const Color snapGuideColor = Color.fromARGB(235, 14, 124, 134);

/// Snap-guide dash pattern, in screen pixels (divided by
/// zoom when drawn, so it looks the same at any zoom).
const double snapGuideDash = 6;
const double snapGuideGap = 4;
const double snapGuideWidth = 1.25;

/// Inlet/outlet rows drawn over the inline editor, at the same
/// places the confirmed box paints them.
class EditPortsPainter extends CustomPainter {
  EditPortsPainter({
    required this.numOfInlets,
    required this.numOfOutlets,
    required this.zoom,
  });

  final int numOfInlets;
  final int numOfOutlets;
  final double zoom;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.black
      ..strokeWidth = 1.0
      ..style = PaintingStyle.stroke;
    void row(int count, double top) {
      for (var n = 0; n < count; n++) {
        final double centerX;
        if (count <= 1) {
          centerX = PatchGeometry.portWidth * zoom / 2;
        } else {
          final gap =
              (size.width - count * PatchGeometry.portWidth * zoom) /
              (count - 1);
          centerX =
              (PatchGeometry.portWidth * zoom + gap) * n +
              PatchGeometry.portWidth * zoom / 2;
        }
        canvas.drawRect(
          Rect.fromLTWH(
            centerX - PatchGeometry.portWidth * zoom / 2,
            top,
            PatchGeometry.portWidth * zoom,
            PatchGeometry.portHeight * zoom,
          ),
          paint,
        );
      }
    }

    row(numOfInlets, 0);
    row(numOfOutlets, size.height - PatchGeometry.portHeight * zoom);
  }

  @override
  bool shouldRepaint(covariant EditPortsPainter oldDelegate) =>
      oldDelegate.numOfInlets != numOfInlets ||
      oldDelegate.numOfOutlets != numOfOutlets ||
      oldDelegate.zoom != zoom;
}

/// Corner-handle size for a selected image, in screen pixels
/// (divided by zoom when drawn/hit-tested).
const double imageHandleSize = 8;

/// Draws the whole patch in layer order (effective z, then
/// kind, then index: wires, images, comments, object boxes,
/// buttons at the defaults), plus overlays that always sit on
/// top: the in-progress connection line, snap guides,
/// bend-point and image/button-resize handles, and the
/// rubber-band rectangle. The
/// box being inline-edited is skipped (the editor overlay
/// draws in its place).
class PatchPainter extends CustomPainter {
  PatchPainter({
    required this.controller,
    required this.connectSrc,
    required this.connectOutlet,
    required this.connectTo,
    required this.rubberBand,
    this.editingInstanceName,
    this.hoverConnection,
    this.draggingConnection,
    this.snapGuides = const [],
  });

  final EditorController controller;
  final String? connectSrc;
  final int connectOutlet;
  final Offset connectTo;
  final Rect? rubberBand;
  final String? editingInstanceName;

  /// Cord under the cursor (wire or bend point), if any.
  final int? hoverConnection;

  /// Cord whose bend point is being dragged, if any.
  final int? draggingConnection;

  /// Alignment guides of a snapped object drag (PowerPoint
  /// style); empty when the drag is not snapped.
  final List<SnapGuide> snapGuides;

  /// Bend-point handles (the circles) show only while the
  /// cord is being worked with: hovered, selected (directly
  /// or via both endpoint boxes), or dragged. At rest the
  /// bent wire is just a line, with no circles on it.
  static bool shouldShowBendHandles({
    required bool selected,
    required bool bothEndpointsSelected,
    required bool hovered,
    required bool dragging,
  }) => selected || bothEndpointsSelected || hovered || dragging;

  @override
  void paint(Canvas canvas, Size size) {
    final c = controller;
    canvas.save();
    canvas.translate(c.pan.dx, c.pan.dy);
    canvas.scale(c.zoom);

    // Visible patch rect for culling (M18), and one name map
    // instead of a linear instanceByName per connection.
    final visible = Rect.fromLTWH(
      -c.pan.dx / c.zoom,
      -c.pan.dy / c.zoom,
      size.width / c.zoom,
      size.height / c.zoom,
    ).inflate(64);
    final byName = <String, ArInstance>{
      for (final i in c.program.instances) i.instanceName: i,
    };

    // Connections under boxes. Polylines first: a jump-symbol
    // cord needs every other cord's segments to find its
    // crossings, including ones culled from drawing.
    final polylines = <List<Offset>?>[
      for (final conn in c.program.connections)
        if (byName[conn.src] != null && byName[conn.dest] != null)
          PatchGeometry.wirePoints(conn, byName[conn.src]!, byName[conn.dest]!)
        else
          null,
    ];
    for (final item in c.program.layerOrder()) {
      switch (item.kind) {
        case ArLayerKind.connection:
          final i = item.index;
          final conn = item.connection!;
          final polyline = polylines[i];
          if (polyline == null) continue;
          final selected = c.selectedConnection == i;
          final bothSelected =
              c.selectedInstances.contains(conn.src) &&
              c.selectedInstances.contains(conn.dest);
          final paint = Paint()
            ..color = (selected || bothSelected) ? selectedColor : Colors.black
            ..strokeWidth = 1.2 / c.zoom
            ..style = PaintingStyle.stroke;
          var bounds = Rect.fromPoints(polyline.first, polyline.first);
          for (final p in polyline) {
            bounds = bounds.expandToInclude(Rect.fromPoints(p, p));
          }
          // Inflate past the jump arc's bulge (radius 6).
          if (!visible.overlaps(bounds.inflate(8))) continue;
          final crossings = conn.jump
              ? wireJumpCrossings(
                  [for (final p in polyline) PatchGeometry.toWirePoint(p)],
                  [
                    for (var j = 0; j < polylines.length; j++)
                      if (j != i && polylines[j] != null)
                        [
                          for (final p in polylines[j]!)
                            PatchGeometry.toWirePoint(p),
                        ],
                  ],
                )
              : const <WireJumpCrossing>[];
          canvas.drawPath(_wirePath(polyline, crossings), paint);
        case ArLayerKind.image:
          final rect = PatchGeometry.imageRect(item.image!);
          if (!visible.overlaps(rect)) continue;
          _paintImage(canvas, item.image!, rect);
        case ArLayerKind.comment:
          if (!visible.overlaps(PatchGeometry.commentRect(item.comment!))) {
            continue;
          }
          _paintComment(
            canvas,
            item.comment!,
            c.selectedComments.contains(item.index),
          );
        case ArLayerKind.instance:
          final instance = item.instance!;
          if (instance.instanceName == editingInstanceName) continue;
          if (!visible.overlaps(PatchGeometry.boxRect(instance))) continue;
          _paintBox(
            canvas,
            instance,
            c.selectedInstances.contains(instance.instanceName),
          );
        case ArLayerKind.button:
          final rect = PatchGeometry.buttonRect(item.button!);
          if (!visible.overlaps(rect)) continue;
          _paintButton(
            canvas,
            item.button!,
            rect,
            c.selectedButtons.contains(item.index),
          );
      }
    }

    if (connectSrc != null) {
      final src = c.program.instanceByName(connectSrc!);
      if (src != null) {
        final paint = Paint()
          ..color = selectedColor
          ..strokeWidth = 1.5 / c.zoom
          ..style = PaintingStyle.stroke;
        canvas.drawLine(
          PatchGeometry.outletCenter(src, connectOutlet),
          connectTo,
          paint,
        );
      }
    }

    // Alignment guides over the boxes while a drag is
    // snapped: deep-teal dashed lines (see the palette note
    // at the top), screen-constant dash and width.
    if (snapGuides.isNotEmpty) {
      final guidePaint = Paint()
        ..color = snapGuideColor
        ..strokeWidth = snapGuideWidth / c.zoom
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke;
      for (final guide in snapGuides) {
        final a = guide.vertical
            ? Offset(guide.position, guide.start)
            : Offset(guide.start, guide.position);
        final b = guide.vertical
            ? Offset(guide.position, guide.end)
            : Offset(guide.end, guide.position);
        _drawDashedLine(
          canvas,
          a,
          b,
          guidePaint,
          dash: snapGuideDash / c.zoom,
          gap: snapGuideGap / c.zoom,
        );
      }
    }

    // Bend-point handles over the boxes, only while the cord
    // is hovered / selected / dragged (see
    // shouldShowBendHandles); at rest no circles. Larger and
    // blue when selected or dragged, small black on hover.
    // Screen-constant size.
    for (var i = 0; i < c.program.connections.length; i++) {
      final conn = c.program.connections[i];
      if (conn.points.isEmpty) continue;
      final selected = c.selectedConnection == i;
      final dragging = draggingConnection == i;
      if (!shouldShowBendHandles(
        selected: selected,
        bothEndpointsSelected:
            c.selectedInstances.contains(conn.src) &&
            c.selectedInstances.contains(conn.dest),
        hovered: hoverConnection == i,
        dragging: dragging,
      )) {
        continue;
      }
      final radius = (selected || dragging ? 4.0 : 2.5) / c.zoom;
      final fill = Paint()..color = Colors.white;
      final border = Paint()
        ..color = (selected || dragging) ? selectedColor : Colors.black
        ..strokeWidth = 1.2 / c.zoom
        ..style = PaintingStyle.stroke;
      for (final p in conn.points) {
        final center = PatchGeometry.fromWirePoint(p);
        if (!visible.contains(center)) continue;
        canvas.drawCircle(center, radius, fill);
        canvas.drawCircle(center, radius, border);
      }
    }

    // Selected-image/button outline + corner resize handles,
    // over everything (like bend handles): the element itself
    // may sit behind boxes, but its handles must stay
    // grabbable.
    final handleRects = <Rect>[
      for (final index in c.selectedImages)
        if (index >= 0 && index < c.program.images.length)
          PatchGeometry.imageRect(c.program.images[index]),
      for (final index in c.selectedButtons)
        if (index >= 0 && index < c.program.buttons.length)
          PatchGeometry.buttonRect(c.program.buttons[index]),
    ];
    for (final rect in handleRects) {
      if (!visible.overlaps(rect.inflate(imageHandleSize / c.zoom))) {
        continue;
      }
      final border = Paint()
        ..color = selectedColor
        ..strokeWidth = 1.4 / c.zoom
        ..style = PaintingStyle.stroke;
      canvas.drawRect(rect, border);
      final handle = imageHandleSize / c.zoom;
      final fill = Paint()..color = Colors.white;
      for (final corner in [
        rect.topLeft,
        rect.topRight,
        rect.bottomLeft,
        rect.bottomRight,
      ]) {
        final handleRect = Rect.fromCenter(
          center: corner,
          width: handle,
          height: handle,
        );
        canvas.drawRect(handleRect, fill);
        canvas.drawRect(handleRect, border);
      }
    }

    if (rubberBand != null) {
      final paint = Paint()
        ..color = selectedColor.withValues(alpha: 0.12)
        ..style = PaintingStyle.fill;
      canvas.drawRect(rubberBand!, paint);
      final border = Paint()
        ..color = selectedColor
        ..strokeWidth = 1 / c.zoom
        ..style = PaintingStyle.stroke;
      canvas.drawRect(rubberBand!, border);
    }

    canvas.restore();
  }

  /// The stroked path of one cord. At a jump crossing the line
  /// breaks and a semicircle hops over the crossed cord,
  /// bulging always upward for a horizontal cord (left for a
  /// vertical one), whichever way the cord runs, as in the PDF
  /// export -- see wireJumpNormal.
  Path _wirePath(List<Offset> polyline, List<WireJumpCrossing> crossings) {
    final path = Path()..moveTo(polyline.first.dx, polyline.first.dy);
    var nextCrossing = 0;
    for (var i = 0; i + 1 < polyline.length; i++) {
      final a = polyline[i];
      final b = polyline[i + 1];
      final length = (b - a).distance;
      while (nextCrossing < crossings.length &&
          crossings[nextCrossing].segment == i &&
          length > 0) {
        final crossing = crossings[nextCrossing++];
        final unit = (b - a) / length;
        final center = PatchGeometry.fromWirePoint(crossing.center);
        final start = center - unit * crossing.radius;
        path.lineTo(start.dx, start.dy);
        // Semicircle start -> end around center. In y-down
        // coordinates a +pi sweep from the start angle passes
        // through center + (unit.dy, -unit.dx) * radius; pick
        // the sweep sign whose bulge is the wireJumpNormal
        // side (upward, or left for a vertical cord), so the
        // hop never flips with the direction of travel.
        final normal = wireJumpNormal(unit.dx, unit.dy);
        final sweep = (normal.x * unit.dy - normal.y * unit.dx) >= 0
            ? math.pi
            : -math.pi;
        path.arcTo(
          Rect.fromCircle(center: center, radius: crossing.radius),
          math.atan2(-unit.dy, -unit.dx),
          sweep,
          false,
        );
      }
      path.lineTo(b.dx, b.dy);
    }
    return path;
  }

  /// One placed image: the decoded bitmap stretched to the
  /// placement rect, or a placeholder (pale box, diagonals,
  /// data-key label) while decoding / when the embedded data
  /// is missing or undecodable.
  void _paintImage(Canvas canvas, ArPatchImage image, Rect rect) {
    final decoded = PatchImageCache.instance.imageFor(
      controller.program.imageData[image.data],
    );
    if (decoded != null) {
      canvas.drawImageRect(
        decoded,
        Rect.fromLTWH(
          0,
          0,
          decoded.width.toDouble(),
          decoded.height.toDouble(),
        ),
        rect,
        Paint()..filterQuality = FilterQuality.medium,
      );
      return;
    }
    canvas.drawRect(rect, Paint()..color = const Color(0xFFEEEEEE));
    final border = Paint()
      ..color = const Color(0xFF9E9E9E)
      ..strokeWidth = 1.0 / controller.zoom
      ..style = PaintingStyle.stroke;
    canvas.drawRect(rect, border);
    canvas.drawLine(rect.topLeft, rect.bottomRight, border);
    canvas.drawLine(rect.topRight, rect.bottomLeft, border);
    final label = image.data.isEmpty ? 'image' : image.data;
    final fontSize = math.min(12.0, math.min(rect.width, rect.height) / 3);
    if (fontSize >= 4) {
      final textPainter = TextPainter(
        text: TextSpan(
          text: label,
          style: TextStyle(
            color: const Color(0xFF616161),
            fontFamily: PatchGeometry.boxFontFamily,
            fontFamilyFallback: PatchGeometry.fontFallback,
            fontSize: fontSize,
            height: 1.0,
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout(maxWidth: rect.width);
      textPainter.paint(
        canvas,
        Offset(
          rect.left + (rect.width - textPainter.width) / 2,
          rect.top + (rect.height - textPainter.height) / 2,
        ),
      );
    }
  }

  /// One button annotation: light fill, dark border (blue
  /// when selected, like object boxes), a small IMG/PDF
  /// marker at the left edge and the label centred,
  /// truncated with an ellipsis when it does not fit.
  void _paintButton(
    Canvas canvas,
    ArPatchButton button,
    Rect rect,
    bool selected,
  ) {
    canvas.drawRect(rect, Paint()..color = const Color(0xFFF0F3F6));
    final border = Paint()
      ..color = selected ? selectedColor : const Color(0xFF333333)
      ..strokeWidth = (selected ? 1.6 : 1.0) / controller.zoom
      ..style = PaintingStyle.stroke;
    canvas.drawRect(rect, border);
    final fontSize = math.min(12.0, rect.height * 0.5);
    if (fontSize < 4) return;
    TextPainter painter(String text, double size, Color color) => TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontFamily: PatchGeometry.boxFontFamily,
          fontFamilyFallback: PatchGeometry.fontFallback,
          fontSize: size,
          height: 1.0,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    );
    final marker = painter(
      button.isPdf ? 'PDF' : 'IMG',
      math.min(7.0, fontSize),
      const Color(0xFF6E6E6E),
    )..layout();
    marker.paint(
      canvas,
      Offset(rect.left + 4, rect.top + (rect.height - marker.height) / 2),
    );
    final label = painter(
      button.label,
      fontSize,
      selected ? selectedColor : Colors.black,
    );
    final maxLabelWidth = rect.width - marker.width - 16;
    if (maxLabelWidth <= 0) return;
    label
      ..ellipsis = '...'
      ..layout(maxWidth: maxLabelWidth);
    label.paint(
      canvas,
      Offset(
        rect.left + (rect.width - label.width) / 2,
        rect.top + (rect.height - label.height) / 2,
      ),
    );
  }

  void _paintBox(Canvas canvas, ArInstance instance, bool selected) {
    final rect = PatchGeometry.boxRect(instance);
    canvas.drawRect(rect, Paint()..color = boxBackground);

    final borderColor = !instance.valid
        ? invalidColor
        : (selected ? selectedColor : Colors.black);
    final border = Paint()
      ..color = borderColor
      ..strokeWidth = (selected ? 1.6 : 1.0) / controller.zoom
      ..style = PaintingStyle.stroke;
    if (instance.valid) {
      canvas.drawRect(rect, border);
    } else {
      _drawDashedRect(canvas, rect, border);
    }

    final textPainter = TextPainter(
      text: TextSpan(
        text: instance.boxText,
        style: TextStyle(
          color: selected ? selectedColor : Colors.black,
          fontFamily: PatchGeometry.boxFontFamily,
          fontFamilyFallback: PatchGeometry.fontFallback,
          fontSize: PatchGeometry.fontSize,
          height: 1.0,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    textPainter.paint(
      canvas,
      // Java draws at textHorizontalMargin (width of '__') + 1;
      // the box width is text + both margins, so this centres
      // the text in the measured area.
      Offset(
        rect.left + PatchGeometry.textHorizontalMargin,
        rect.top + (rect.height - textPainter.height) / 2,
      ),
    );

    if (!instance.valid) return;
    // Inlet/outlet outline rects, 8x2 as in Java.
    final portPaint = Paint()
      ..color = Colors.black
      ..strokeWidth = 1.0 / controller.zoom
      ..style = PaintingStyle.stroke;
    for (var n = 0; n < instance.numOfInlets; n++) {
      final center = PatchGeometry.inletCenter(instance, n);
      canvas.drawRect(
        Rect.fromLTWH(
          center.dx - PatchGeometry.portWidth / 2,
          rect.top,
          PatchGeometry.portWidth,
          2,
        ),
        portPaint,
      );
    }
    for (var n = 0; n < instance.numOfOutlets; n++) {
      final center = PatchGeometry.outletCenter(instance, n);
      canvas.drawRect(
        Rect.fromLTWH(
          center.dx - PatchGeometry.portWidth / 2,
          rect.bottom - 2,
          PatchGeometry.portWidth,
          2,
        ),
        portPaint,
      );
    }
  }

  void _paintComment(Canvas canvas, ArComment comment, bool selected) {
    final rect = PatchGeometry.commentRect(comment);
    if (selected) {
      final border = Paint()
        ..color = selectedColor
        ..strokeWidth = 1.2 / controller.zoom
        ..style = PaintingStyle.stroke;
      _drawDashedRect(canvas, rect, border);
    }
    // Any positive size as stored (Java); non-positive /
    // non-finite falls back to 14, matching PatchGeometry.
    final size = (comment.fontSize.isFinite && comment.fontSize > 0)
        ? comment.fontSize
        : 14.0;
    final color = selected
        ? selectedColor
        : Color.fromARGB(
            255,
            comment.r.clamp(0, 255),
            comment.g.clamp(0, 255),
            comment.b.clamp(0, 255),
          );
    // Heading lines (`#` / `##` / `###`, see comment_style.dart)
    // draw bold at their scaled size with the marker removed;
    // body lines draw as stored. No forced height multiplier:
    // natural line height per line, matching
    // PatchGeometry.commentSizeForText.
    final lines = parseCommentLines(comment.comment);
    final textPainter = TextPainter(
      text: TextSpan(
        children: [
          for (var i = 0; i < lines.length; i++) ...[
            if (i > 0) const TextSpan(text: '\n'),
            TextSpan(
              text: lines[i].text,
              style: TextStyle(
                color: color,
                fontFamily: comment.fontName.isEmpty
                    ? PatchGeometry.boxFontFamily
                    : comment.fontName,
                fontFamilyFallback:
                    PatchGeometry.fontFallbackFor(comment.fontName),
                fontSize: lines[i].fontSize(size),
                fontWeight:
                    lines[i].bold ? FontWeight.bold : FontWeight.normal,
              ),
            ),
          ],
        ],
      ),
      textDirection: TextDirection.ltr,
      // No soft wrap: Java draws each stored line as-is, and
      // the rect is already sized to the widest measured line.
    )..layout();
    textPainter.paint(
      canvas,
      Offset(
        rect.left + PatchGeometry.commentPaddingX,
        rect.top + PatchGeometry.commentPaddingY,
      ),
    );
  }

  void _drawDashedLine(
    Canvas canvas,
    Offset a,
    Offset b,
    Paint paint, {
    required double dash,
    required double gap,
  }) {
    final total = (b - a).distance;
    if (total == 0) return;
    final dir = (b - a) / total;
    var t = 0.0;
    while (t < total) {
      final end = (t + dash).clamp(0.0, total);
      canvas.drawLine(a + dir * t, a + dir * end, paint);
      t += dash + gap;
    }
  }

  void _drawDashedRect(Canvas canvas, Rect rect, Paint paint) {
    _drawDashedLine(
      canvas,
      rect.topLeft,
      rect.topRight,
      paint,
      dash: 4,
      gap: 3,
    );
    _drawDashedLine(
      canvas,
      rect.topRight,
      rect.bottomRight,
      paint,
      dash: 4,
      gap: 3,
    );
    _drawDashedLine(
      canvas,
      rect.bottomRight,
      rect.bottomLeft,
      paint,
      dash: 4,
      gap: 3,
    );
    _drawDashedLine(
      canvas,
      rect.bottomLeft,
      rect.topLeft,
      paint,
      dash: 4,
      gap: 3,
    );
  }

  @override
  bool shouldRepaint(covariant PatchPainter oldDelegate) => true;
}
