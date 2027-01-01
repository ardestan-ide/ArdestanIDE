/// Core patch model for Ardestan.
///
/// Faithful Dart port of the Java classes:
///  * `org.ardestan.json.JsonARProgram` / `JsonARInstanceInfo` /
///    `JsonARInstanceInfoArg` / `JsonCommentBox` (the `.ard` / `.arh`
///    JSON format, written by Gson with a tab indent),
///  * `org.ardestan.generator.ARConnectionInfo`,
///  * `org.ardestan.generator.ArgType` (argument type classification),
///  * `org.ardestan.gui.visual.ObjectBox.parseBoxText` and friends
///    (object box text tokenising), and
///  * `org.ardestan.generator.InstanceNameGenerator` (instance naming).
///
/// Canonical format (2026-12-30, FORMAT-COMPAT in
/// BUG-AUDIT-20261230.md), shared with the Java version: canonical
/// key order, explicit nulls, `''` className for an invalid
/// instance, Java/Gson double spelling, stored comment font name
/// `Courier` for the OS default fonts, strict JSON + strict field
/// types on load with documented defaults for missing/null
/// fields. Old files still load: omitted nulls, a `null`
/// className, OS font names, and a UTF-8 BOM are dual-read and
/// migrated to the canonical form on the next save.
///
/// Patch images and layer order (z-order) extend the format
/// backwards-compatibly: instances, connections, comments and
/// images may carry a `z` number (omitted when unset), placed
/// images live in `images`, and their embedded bytes in the
/// last key, `imageData`. A file with no images writes neither
/// key, byte-identically to before; see [ArPatchImage],
/// [ArImageData] and [ArProgram.layerOrder].
///
/// Button annotations extend it the same way: a labelled
/// button on the patch (`buttons`) opens an embedded image or
/// PDF document (`attachmentData`, after `imageData`, so the
/// bulky base64 stays last). A file with no buttons writes
/// neither key; see [ArPatchButton] and [ArAttachmentData].
/// Buttons are display/annotation only: the sketch generator
/// and validation ignore them entirely.
library;

import 'dart:convert';
import 'dart:io';

import 'atomic_file.dart';
import 'class_database.dart';
import 'errors.dart';
import 'json_codec.dart';

/// Encodes [value] in the canonical Ardestan JSON form: Gson
/// pretty printing with a tab indent, explicit nulls (the model
/// `toJson` maps already carry them), Gson's default HTML
/// escaping (`<`, `>`, `&`, `=`, `'` become `\uXXXX`, as do
/// U+2028/U+2029), and Java `Double.toString` spelling for
/// doubles (`1.0E21`, `1.0E-5`, `14.0` -- audit C3; Dart's own
/// spelling was `1e+21` / `0.00001`). The Java version writes
/// exactly this via Gson; both read any JSON number spelling.
String encodeJsonLikeGson(Object? value) {
  final out = StringBuffer();
  _writeCanonicalJson(out, value, 0);
  return out.toString();
}

void _writeCanonicalJson(StringBuffer out, Object? value, int depth) {
  switch (value) {
    case null:
      out.write('null');
    case bool b:
      out.write(b ? 'true' : 'false');
    case int i:
      out.write(i);
    case double d:
      out.write(formatJavaDouble(d));
    case String s:
      out.write(_canonicalJsonString(s));
    case List<Object?> list:
      if (list.isEmpty) {
        out.write('[]');
        return;
      }
      out.writeln('[');
      for (var i = 0; i < list.length; i++) {
        out.write('\t' * (depth + 1));
        _writeCanonicalJson(out, list[i], depth + 1);
        if (i < list.length - 1) out.write(',');
        out.writeln();
      }
      out.write('${'\t' * depth}]');
    case Map<String, Object?> map:
      if (map.isEmpty) {
        out.write('{}');
        return;
      }
      out.writeln('{');
      final entries = map.entries.toList();
      for (var i = 0; i < entries.length; i++) {
        out.write('${'\t' * (depth + 1)}'
            '${_canonicalJsonString(entries[i].key)}: ');
        _writeCanonicalJson(out, entries[i].value, depth + 1);
        if (i < entries.length - 1) out.write(',');
        out.writeln();
      }
      out.write('${'\t' * depth}}');
    default:
      throw ArgumentError('not a JSON value: $value');
  }
}

String _canonicalJsonString(String s) {
  final out = StringBuffer('"');
  for (var i = 0; i < s.length; i++) {
    final u = s.codeUnitAt(i);
    switch (u) {
      case 0x22:
        out.write(r'\"');
      case 0x5c:
        out.write(r'\\');
      case 0x08:
        out.write(r'\b');
      case 0x0c:
        out.write(r'\f');
      case 0x0a:
        out.write(r'\n');
      case 0x0d:
        out.write(r'\r');
      case 0x09:
        out.write(r'\t');
      case 0x3c:
        out.write(r'\u003c');
      case 0x3e:
        out.write(r'\u003e');
      case 0x26:
        out.write(r'\u0026');
      case 0x3d:
        out.write(r'\u003d');
      case 0x27:
        out.write(r'\u0027');
      case 0x2028:
        out.write(r'\u2028');
      case 0x2029:
        out.write(r'\u2029');
      default:
        if (u < 0x20 ||
            (u >= 0xd800 &&
                u <= 0xdfff &&
                // Lone surrogate: escape it (Gson does); a valid
                // pair is written as the raw character.
                !(u <= 0xdbff &&
                    i + 1 < s.length &&
                    s.codeUnitAt(i + 1) >= 0xdc00 &&
                    s.codeUnitAt(i + 1) <= 0xdfff) &&
                !(u >= 0xdc00 &&
                    i > 0 &&
                    s.codeUnitAt(i - 1) >= 0xd800 &&
                    s.codeUnitAt(i - 1) <= 0xdbff))) {
          out.write('\\u${u.toRadixString(16).padLeft(4, '0')}');
        } else {
          out.writeCharCode(u);
        }
    }
  }
  out.write('"');
  return out.toString();
}

/// Java `Double.toString` spelling of [d]: plain decimal for
/// `10^-3 <= |d| < 10^7`, otherwise scientific with at least one
/// fractional digit and a bare exponent (`1.0E21`, `1.0E-5`).
/// The shortest round-trip digits come from Dart's own spelling,
/// which uses the same shortest-digits algorithm; only the
/// presentation differs. Non-finite values have no JSON form and
/// throw, as Gson's writer does.
String formatJavaDouble(double d) {
  if (!d.isFinite) {
    throw ArgumentError('non-finite double has no JSON form: $d');
  }
  if (d == 0) return d.isNegative ? '-0.0' : '0.0';
  final sign = d < 0 ? '-' : '';
  // Shortest round-trip digits, Java-style: the fewest
  // significant digits that parse back to exactly d (Dart's own
  // spelling differs for e.g. the smallest subnormal: 5e-324
  // where Java prints 4.9E-324; both round-trip, Java's has the
  // correctly rounded digits). Then decompose into digits and
  // the position of the decimal point.
  var s = d.abs().toStringAsExponential(16);
  // Start at 2 significant digits, not 1: Java never prints a
  // single significant digit without a following fractional
  // digit, and for the smallest subnormals the correctly
  // rounded 2-digit form differs from the 1-digit form that
  // also round-trips (Double.toString(Double.MIN_VALUE) is
  // "4.9E-324", not "5.0E-324"; likewise 9.9E-324). Trailing
  // zeros are stripped below, so ordinary values (1.0E7, 14.0)
  // are unaffected.
  for (var precision = 2; precision <= 17; precision++) {
    final candidate = d.abs().toStringAsExponential(precision - 1);
    if (double.parse(candidate) == d.abs()) {
      s = candidate;
      break;
    }
  }
  var exp = 0;
  final eIndex = s.indexOf('e');
  if (eIndex >= 0) {
    exp = int.parse(s.substring(eIndex + 1));
    s = s.substring(0, eIndex);
  }
  final dot = s.indexOf('.');
  var digits = dot >= 0 ? s.replaceAll('.', '') : s;
  var pointPos = (dot >= 0 ? dot : s.length) + exp;
  // Strip leading zeros (adjusting the point) and trailing zeros.
  var lead = 0;
  while (lead < digits.length - 1 && digits[lead] == '0') {
    lead++;
  }
  if (lead > 0) {
    digits = digits.substring(lead);
    pointPos -= lead;
  }
  digits = digits.replaceAll(RegExp(r'0+$'), '');
  if (digits.isEmpty) digits = '0';
  if (pointPos >= -2 && pointPos <= 7) {
    // Plain form (Java: 10^-3 <= |d| < 10^7).
    if (pointPos <= 0) {
      return '${sign}0.${'0' * (-pointPos)}$digits';
    }
    if (pointPos >= digits.length) {
      return '$sign$digits${'0' * (pointPos - digits.length)}.0';
    }
    return '$sign${digits.substring(0, pointPos)}.'
        '${digits.substring(pointPos)}';
  }
  final exponent = pointPos - 1;
  final fraction = digits.length > 1 ? digits.substring(1) : '0';
  return '$sign${digits[0]}.${fraction}E$exponent';
}

/// The stored (canonical) comment font name: the OS default
/// fonts -- macOS `Courier`, Windows `Courier NEW`, Linux
/// `Monospaced` -- are all stored as `Courier`, as Java's
/// `GUIFont.convertCommentFontNameIfNecessaryWhenSaving` does
/// (audit C8). An empty/missing name is the default. Any other
/// name is stored as-is. Java converts `Courier` back to the OS
/// default for display; the file form is always `Courier`.
String canonicalCommentFontName(String? fontName) {
  if (fontName == null ||
      fontName.isEmpty ||
      fontName == 'Courier NEW' ||
      fontName == 'Monospaced') {
    return 'Courier';
  }
  return fontName;
}

/// One argument of an object instance: `JsonARInstanceInfoArg`.
///
/// [type] is one of the strings produced by [argTypeOf] (`INT`,
/// `FLOAT`, `SYM_ID`, `STRING`, `Parameter`, `INVALID`) and [value]
/// is the raw token as typed in the object box (string arguments keep
/// their surrounding double quotes).
class ArArg {
  String type;
  String value;

  ArArg(this.type, this.value);

  factory ArArg.fromJson(JsonObject json) =>
      ArArg(jsonString(json, 'type', 'INVALID'), jsonString(json, 'value'));

  JsonObject toJson() => <String, Object?>{
        'type': type,
        'value': value,
      };

  @override
  String toString() => 'ArArg($type, $value)';
}

/// One object instance in a patch: `JsonARInstanceInfo`.
class ArInstance {
  String instanceName;

  /// Name of the class this is an instance of, e.g. `metro`, `==`.
  /// Empty when the box text does not name a known class (Java: null).
  String className;

  int x;
  int y;
  int w;
  int h;
  int numOfInlets;
  int numOfOutlets;
  List<ArArg> args;

  /// Whether the class exists and [args] pass its argument check.
  bool valid;

  /// The object box text exactly as typed, e.g. `metro 1000`.
  String boxText;

  /// Explicit layer order, or null for the kind default
  /// ([ArLayerKind.instance] default 200). Written as `z`
  /// after `boxText`, omitted when null.
  double? z;

  ArInstance({
    this.instanceName = '',
    this.className = '',
    this.x = 0,
    this.y = 0,
    this.w = 64,
    this.h = 16,
    this.numOfInlets = 1,
    this.numOfOutlets = 1,
    List<ArArg>? args,
    this.valid = true,
    this.boxText = '',
    this.z,
  }) : args = args ?? <ArArg>[];

  factory ArInstance.fromJson(JsonObject json) => ArInstance(
        instanceName: jsonString(json, 'instanceName'),
        className: jsonString(json, 'className'),
        x: jsonInt(json, 'x'),
        y: jsonInt(json, 'y'),
        w: jsonInt(json, 'w', 64),
        h: jsonInt(json, 'h', 16),
        numOfInlets: jsonInt(json, 'numOfInlets', 1),
        numOfOutlets: jsonInt(json, 'numOfOutlets', 1),
        args: jsonObjectList(json, 'args').map(ArArg.fromJson).toList(),
        valid: jsonBool(json, 'valid', true),
        boxText: jsonString(json, 'boxText'),
        z: jsonDoubleOrNull(json, 'z'),
      );

  /// Keys in the same order Gson writes the Java fields.
  JsonObject toJson() => <String, Object?>{
        'instanceName': instanceName,
        'className': className,
        'x': x,
        'y': y,
        'w': w,
        'h': h,
        'numOfInlets': numOfInlets,
        'numOfOutlets': numOfOutlets,
        'args': args.map((a) => a.toJson()).toList(),
        'valid': valid,
        'boxText': boxText,
        if (z != null && z!.isFinite) 'z': z,
      };

  /// Layer order actually used for drawing/hit-testing:
  /// the explicit [z], or the instance default (200).
  double get effectiveZ => (z != null && z!.isFinite) ? z! : 200;

  /// Just the argument values, as `ARInstanceInfo.getArgValues()`.
  List<String> get argValues => args.map((a) => a.value).toList();

  /// Just the argument types, as `ARInstanceInfo.getArgTypes()`.
  List<String> get argTypes => args.map((a) => a.type).toList();

  @override
  String toString() =>
      'ArInstance($instanceName: $boxText${valid ? '' : ' [invalid]'})';
}

/// One bend point of a patch cord, in patch coordinates
/// (y growing downwards, as everywhere in the patch file).
class ArWirePoint {
  double x;
  double y;

  ArWirePoint(this.x, this.y);

  @override
  bool operator ==(Object other) =>
      other is ArWirePoint && other.x == x && other.y == y;

  @override
  int get hashCode => Object.hash(x, y);

  @override
  String toString() => 'ArWirePoint($x, $y)';
}

/// A patch cord: `ARConnectionInfo`.
///
/// [points] (bend points, in order from outlet to inlet) and
/// [jump] (draw a circuit-diagram hop where this cord crosses
/// another) are display-only: the sketch generator ignores
/// both. In the file they are the optional `points`
/// (`[[x, y], ...]`, omitted when empty) and `jump` (`true`,
/// omitted when false) fields after `inletNo`, so old files
/// without them load as straight cords with no jump, and a
/// straight cord saves byte-identically to before.
class ArConnection {
  String src;
  int outletNo;
  String dest;
  int inletNo;
  List<ArWirePoint> points;
  bool jump;

  /// Explicit layer order, or null for the wire default (0).
  /// Written as `z` after `jump`, omitted when null.
  double? z;

  ArConnection(
    this.src,
    this.outletNo,
    this.dest,
    this.inletNo, {
    List<ArWirePoint>? points,
    this.jump = false,
    this.z,
  }) : points = points ?? <ArWirePoint>[];

  factory ArConnection.fromJson(JsonObject json) => ArConnection(
        jsonString(json, 'src'),
        jsonInt(json, 'outletNo'),
        jsonString(json, 'dest'),
        jsonInt(json, 'inletNo'),
        points: _wirePointsFromJson(json['points']),
        // Tolerant, unlike the strict field types elsewhere:
        // only a literal `true` turns the jump symbol on, any
        // other value (missing, null, `"true"`, 1) is absent.
        jump: json['jump'] == true,
        z: jsonDoubleOrNull(json, 'z'),
      );

  /// Bend points from the optional `points` field. Malformed
  /// content never fails the load (the fields are display-only,
  /// so a hand-edited or corrupt value must not lose the whole
  /// patch): a non-list value is absent, and entries that are
  /// not `[x, y]` pairs of finite numbers are dropped.
  static List<ArWirePoint> _wirePointsFromJson(Object? raw) {
    if (raw is! List) return <ArWirePoint>[];
    final points = <ArWirePoint>[];
    for (final entry in raw) {
      if (entry is! List || entry.length != 2) continue;
      final x = entry[0];
      final y = entry[1];
      if (x is! num || y is! num) continue;
      if (!x.isFinite || !y.isFinite) continue;
      points.add(ArWirePoint(x.toDouble(), y.toDouble()));
    }
    return points;
  }

  JsonObject toJson() => <String, Object?>{
        'src': src,
        'outletNo': outletNo,
        'dest': dest,
        'inletNo': inletNo,
        // A programmatically set non-finite coordinate would
        // make jsonEncode throw (undo snapshots / dirty
        // checks); drop such points, as the loader does.
        if (points.any((p) => p.x.isFinite && p.y.isFinite))
          'points': [
            for (final p in points)
              if (p.x.isFinite && p.y.isFinite) <Object?>[p.x, p.y],
          ],
        if (jump) 'jump': true,
        if (z != null && z!.isFinite) 'z': z,
      };

  /// Layer order actually used: explicit [z] or the wire
  /// default (0, under images/boxes/comments).
  double get effectiveZ => (z != null && z!.isFinite) ? z! : 0;

  @override
  String toString() => 'ArConnection($src:$outletNo -> $dest:$inletNo)';
}

/// A comment box: `JsonCommentBox`.
///
/// Defaults follow the Java GUI: `GUIFont.DefaultFontSize` is 14
/// and new comment boxes are black. New comments use Arial, a
/// proportional sans that reads better than the old Courier
/// default for prose (object boxes stay Courier, like Max/Pd);
/// comments stored by older versions keep their stored font
/// name, and a missing/empty name still canonicalises to
/// `Courier` (see [canonicalCommentFontName]). Lines starting
/// with `# ` / `## ` / `### ` are headings -- see
/// `comment_style.dart`.
class ArComment {
  int x;
  int y;
  String comment;
  String fontName;
  double fontSize;
  int r;
  int g;
  int b;

  /// Explicit layer order, or null for the comment default
  /// (200, level with object boxes). Written as `z` after
  /// `b`, omitted when null.
  double? z;

  ArComment({
    this.x = 0,
    this.y = 0,
    this.comment = '',
    this.fontName = 'Arial',
    this.fontSize = 14,
    this.r = 0,
    this.g = 0,
    this.b = 0,
    this.z,
  });

  factory ArComment.fromJson(JsonObject json) => ArComment(
        x: jsonInt(json, 'x'),
        y: jsonInt(json, 'y'),
        comment: jsonString(json, 'comment'),
        fontName: canonicalCommentFontName(jsonStringOrNull(json, 'fontName')),
        fontSize: jsonDouble(json, 'fontSize', 14),
        r: jsonInt(json, 'r'),
        g: jsonInt(json, 'g'),
        b: jsonInt(json, 'b'),
        z: jsonDoubleOrNull(json, 'z'),
      );

  JsonObject toJson() => <String, Object?>{
        'x': x,
        'y': y,
        'comment': comment,
        'fontName': canonicalCommentFontName(fontName),
        // A programmatically set non-finite size would make
        // jsonEncode throw (undo snapshots / dirty checks); write
        // the default instead. Loading rejects non-finite sizes
        // (jsonDouble), so this only covers in-memory values.
        'fontSize': fontSize.isFinite ? fontSize : 14.0,
        'r': r,
        'g': g,
        'b': b,
        if (z != null && z!.isFinite) 'z': z,
      };

  /// Layer order actually used: explicit [z] or the comment
  /// default (200).
  double get effectiveZ => (z != null && z!.isFinite) ? z! : 200;

  @override
  String toString() => 'ArComment($x, $y, "$comment")';
}

/// The kind of a drawable patch element, for layer order.
///
/// Drawing and hit-testing order is by effective z, then by
/// kind (in the declaration order here: wires under images
/// under comments under object boxes under buttons, which
/// reproduces the
/// pre-z canvas/PDF order at the defaults), then by index in
/// the element's own list. The sort is stable and total, so
/// every element has a definite place.
enum ArLayerKind {
  connection(0),
  image(100),
  comment(200),
  instance(200),

  /// After [instance], so a button draws and hit-tests on top
  /// of an object box at the same effective z (both default
  /// to 200): a button is meant to be clicked.
  button(200);

  const ArLayerKind(this.defaultZ);

  /// Effective z of an element of this kind whose `z` is unset:
  /// wires 0, images 100, comments, object boxes and buttons
  /// 200.
  final double defaultZ;
}

/// Identifies one drawable element: its [kind] and its index
/// in the corresponding [ArProgram] list.
typedef ArLayerRef = ({ArLayerKind kind, int index});

/// One element in [ArProgram.layerOrder]: a reference plus the
/// element object itself (exactly one of the five fields is
/// non-null, matching [kind]) and its effective z.
class ArLayerItem {
  const ArLayerItem({
    required this.kind,
    required this.index,
    required this.effectiveZ,
    this.instance,
    this.connection,
    this.comment,
    this.image,
    this.button,
  });

  final ArLayerKind kind;
  final int index;
  final double effectiveZ;
  final ArInstance? instance;
  final ArConnection? connection;
  final ArComment? comment;
  final ArPatchImage? image;
  final ArPatchButton? button;

  ArLayerRef get ref => (kind: kind, index: index);

  @override
  String toString() => 'ArLayerItem($kind[$index] z=$effectiveZ)';
}

/// The four layer-order operations (Edit menu / context menu).
enum ZOrderAction { bringToFront, sendToBack, bringForward, sendBackward }

/// Embedded bytes of one patch image: an entry of the
/// program's `imageData` map, e.g.
/// `"image_01": {"mime": "image/png", "base64": "..."}`.
///
/// The app imports PNG/JPEG/GIF/WebP; JPEG at or under the
/// import size cap is stored as-is, everything else is stored
/// as PNG (see the app's image import), so files the app
/// writes hold `image/png` or `image/jpeg`. Hand-written
/// files may hold other mimes: the canvas decodes what the
/// platform codec supports, and the PDF exporter embeds
/// PNG/JPEG/GIF and draws a placeholder for the rest.
class ArImageData {
  String mime;
  String base64;

  ArImageData({this.mime = 'image/png', this.base64 = ''});

  factory ArImageData.fromJson(JsonObject json) => ArImageData(
        mime: jsonString(json, 'mime', 'image/png'),
        base64: jsonString(json, 'base64'),
      );

  JsonObject toJson() => <String, Object?>{
        'mime': mime,
        'base64': base64,
      };

  /// Identity for de-duplication: identical mime + identical
  /// base64 text is the same embedded image. (The same pixels
  /// in a different encoding are a different entry.)
  bool sameContentAs(ArImageData other) =>
      mime == other.mime && base64 == other.base64;

  @override
  String toString() => 'ArImageData($mime, ${base64.length} base64 chars)';
}

/// One placed image on the patch canvas:
/// `{"id": "img_1", "x": 40, "y": 40, "w": 320, "h": 240,
/// "z": 100.0, "data": "image_01"}` (`z` omitted when unset).
///
/// [id] identifies the placement (unique within the patch;
/// generated as `img_1`, `img_2`, ...), [data] keys into
/// [ArProgram.imageData], so several placements can share one
/// embedded copy. Coordinates/size are patch units like object
/// boxes. Images are display-only: the sketch generator and
/// validation ignore them entirely.
class ArPatchImage {
  String id;
  int x;
  int y;
  int w;
  int h;

  /// Explicit layer order, or null for the image default
  /// (100: over wires, under comments/object boxes).
  double? z;

  /// Key into [ArProgram.imageData].
  String data;

  ArPatchImage({
    this.id = '',
    this.x = 0,
    this.y = 0,
    this.w = 100,
    this.h = 100,
    this.z,
    this.data = '',
  });

  factory ArPatchImage.fromJson(JsonObject json) => ArPatchImage(
        id: jsonString(json, 'id'),
        x: jsonInt(json, 'x'),
        y: jsonInt(json, 'y'),
        w: jsonInt(json, 'w', 100),
        h: jsonInt(json, 'h', 100),
        z: jsonDoubleOrNull(json, 'z'),
        data: jsonString(json, 'data'),
      );

  /// Keys in spec order: id, x, y, w, h, z (when set), data.
  JsonObject toJson() => <String, Object?>{
        'id': id,
        'x': x,
        'y': y,
        'w': w,
        'h': h,
        if (z != null && z!.isFinite) 'z': z,
        'data': data,
      };

  /// Layer order actually used: explicit [z] or 100.
  double get effectiveZ => (z != null && z!.isFinite) ? z! : 100;

  @override
  String toString() => 'ArPatchImage($id, $x, $y, ${w}x$h, data: $data)';
}

/// Embedded bytes of one button attachment: an entry of the
/// program's `attachmentData` map, e.g.
/// `"attachment_01": {"mime": "application/pdf",
/// "base64": "..."}`. The app stores `image/png` /
/// `image/jpeg` (the patch-image import policy) for image
/// buttons and `application/pdf` (the file as-is) for PDF
/// buttons. Hand-written files may hold other mimes; opening
/// such a button reports the unsupported type instead of
/// failing the load.
class ArAttachmentData {
  String mime;
  String base64;

  ArAttachmentData({this.mime = 'application/pdf', this.base64 = ''});

  factory ArAttachmentData.fromJson(JsonObject json) => ArAttachmentData(
        mime: jsonString(json, 'mime', 'application/pdf'),
        base64: jsonString(json, 'base64'),
      );

  JsonObject toJson() => <String, Object?>{
        'mime': mime,
        'base64': base64,
      };

  /// Identity for de-duplication, as [ArImageData.sameContentAs]:
  /// identical mime + identical base64 text is the same
  /// embedded document.
  bool sameContentAs(ArAttachmentData other) =>
      mime == other.mime && base64 == other.base64;

  @override
  String toString() => 'ArAttachmentData($mime, ${base64.length} base64 chars)';
}

/// One button annotation on the patch canvas:
/// `{"id": "btn_1", "x": 40, "y": 40, "w": 200, "h": 28,
/// "z": 200.0, "label": "Show circuit diagram",
/// "kind": "image", "data": "attachment_01",
/// "fileName": "circuit.png"}` (`z` omitted when unset).
///
/// Clicking (double-click / context-menu Open in the app)
/// opens the embedded document [data] keys into
/// [ArProgram.attachmentData]: an image popup for
/// [kind] `image`, a document tab for [kind] `pdf`. Several
/// buttons can share one embedded copy. [fileName] is the
/// original file's name, kept for display and for the
/// extracted temp file when printing/opening externally.
/// Coordinates/size are patch units like object boxes.
/// Buttons are annotation only: the sketch generator and
/// validation ignore them entirely.
class ArPatchButton {
  /// [kind] value for an image button.
  static const String kindImage = 'image';

  /// [kind] value for a PDF button.
  static const String kindPdf = 'pdf';

  String id;
  int x;
  int y;
  int w;
  int h;

  /// Explicit layer order, or null for the button default
  /// (200, level with object boxes but drawn/hit-tested on
  /// top of them at equal z; see [ArLayerKind.button]).
  double? z;

  /// Text drawn on the button.
  String label;

  /// [kindImage] or [kindPdf]. Any other value (hand-edited
  /// file) is preserved on save and treated as an image
  /// button by [isPdf] being false; the app reports the
  /// attachment's mime when it cannot open it.
  String kind;

  /// Key into [ArProgram.attachmentData].
  String data;

  /// Original file name of the embedded document.
  String fileName;

  ArPatchButton({
    this.id = '',
    this.x = 0,
    this.y = 0,
    this.w = 200,
    this.h = 28,
    this.z,
    this.label = '',
    this.kind = kindImage,
    this.data = '',
    this.fileName = '',
  });

  factory ArPatchButton.fromJson(JsonObject json) => ArPatchButton(
        id: jsonString(json, 'id'),
        x: jsonInt(json, 'x'),
        y: jsonInt(json, 'y'),
        w: jsonInt(json, 'w', 200),
        h: jsonInt(json, 'h', 28),
        z: jsonDoubleOrNull(json, 'z'),
        label: jsonString(json, 'label'),
        kind: jsonString(json, 'kind', kindImage),
        data: jsonString(json, 'data'),
        fileName: jsonString(json, 'fileName'),
      );

  /// Keys in spec order: id, x, y, w, h, z (when set),
  /// label, kind, data, fileName.
  JsonObject toJson() => <String, Object?>{
        'id': id,
        'x': x,
        'y': y,
        'w': w,
        'h': h,
        if (z != null && z!.isFinite) 'z': z,
        'label': label,
        'kind': kind,
        'data': data,
        'fileName': fileName,
      };

  bool get isPdf => kind == kindPdf;

  /// Layer order actually used: explicit [z] or 200.
  double get effectiveZ => (z != null && z!.isFinite) ? z! : 200;

  @override
  String toString() =>
      'ArPatchButton($id, $x, $y, ${w}x$h, $kind, "$label", data: $data)';
}

/// A whole patch: `JsonARProgram`, the content of a `.ard` (patch) or
/// `.arh` (help) file.
class ArProgram {
  List<ArInstance> instances;
  List<ArConnection> connections;
  List<ArComment> comments;

  /// Placed images, in list order (the layer-order tie-break).
  List<ArPatchImage> images;

  /// Embedded image bytes by key (`image_01`, ...). Entries
  /// no placed image references, and duplicate-content
  /// entries, are pruned/merged by [toJson]; see there.
  Map<String, ArImageData> imageData;

  /// Button annotations, in list order (the layer-order
  /// tie-break).
  List<ArPatchButton> buttons;

  /// Embedded button documents by key (`attachment_01`,
  /// ...). Pruned/merged by [toJson] exactly like
  /// [imageData].
  Map<String, ArAttachmentData> attachmentData;

  ArProgram({
    List<ArInstance>? instances,
    List<ArConnection>? connections,
    List<ArComment>? comments,
    List<ArPatchImage>? images,
    Map<String, ArImageData>? imageData,
    List<ArPatchButton>? buttons,
    Map<String, ArAttachmentData>? attachmentData,
  })  : instances = instances ?? <ArInstance>[],
        connections = connections ?? <ArConnection>[],
        comments = comments ?? <ArComment>[],
        images = images ?? <ArPatchImage>[],
        imageData = imageData ?? <String, ArImageData>{},
        buttons = buttons ?? <ArPatchButton>[],
        attachmentData = attachmentData ?? <String, ArAttachmentData>{};

  /// Missing/null lists become empty, as in
  /// `JsonProgramLoader.parseJsonARProgram`. `images` /
  /// `imageData` / `buttons` / `attachmentData` are missing
  /// in old files and load empty.
  factory ArProgram.fromJson(JsonObject json) => ArProgram(
        instances:
            jsonObjectList(json, 'instances').map(ArInstance.fromJson).toList(),
        connections: jsonObjectList(json, 'connections')
            .map(ArConnection.fromJson)
            .toList(),
        comments:
            jsonObjectList(json, 'comments').map(ArComment.fromJson).toList(),
        images:
            jsonObjectList(json, 'images').map(ArPatchImage.fromJson).toList(),
        imageData: _imageDataFromJson(json['imageData']),
        buttons: jsonObjectList(json, 'buttons')
            .map(ArPatchButton.fromJson)
            .toList(),
        attachmentData: _attachmentDataFromJson(json['attachmentData']),
      );

  /// The `imageData` map. Missing/null is empty; a non-object
  /// value or a non-object entry is a file-format error
  /// (strict field types, as elsewhere); a null entry becomes
  /// an empty entry, matching the null-element handling of
  /// [jsonObjectList].
  static Map<String, ArImageData> _imageDataFromJson(Object? raw) {
    if (raw == null) return <String, ArImageData>{};
    if (raw is! Map) {
      throw FormatException('field "imageData" must be an object: $raw');
    }
    final result = <String, ArImageData>{};
    for (final entry in raw.entries) {
      final key = entry.key;
      if (key is! String) {
        throw FormatException('field "imageData" must have string keys');
      }
      final value = entry.value;
      if (value == null) {
        result[key] = ArImageData();
      } else if (value is Map) {
        result[key] = ArImageData.fromJson(value.cast<String, Object?>());
      } else {
        throw FormatException('field "imageData" must contain objects: $value');
      }
    }
    return result;
  }

  /// The `attachmentData` map; same rules as
  /// [_imageDataFromJson].
  static Map<String, ArAttachmentData> _attachmentDataFromJson(Object? raw) {
    if (raw == null) return <String, ArAttachmentData>{};
    if (raw is! Map) {
      throw FormatException('field "attachmentData" must be an object: $raw');
    }
    final result = <String, ArAttachmentData>{};
    for (final entry in raw.entries) {
      final key = entry.key;
      if (key is! String) {
        throw FormatException('field "attachmentData" must have string keys');
      }
      final value = entry.value;
      if (value == null) {
        result[key] = ArAttachmentData();
      } else if (value is Map) {
        result[key] = ArAttachmentData.fromJson(value.cast<String, Object?>());
      } else {
        throw FormatException(
            'field "attachmentData" must contain objects: $value');
      }
    }
    return result;
  }

  /// Canonical JSON. Key order: instances, connections,
  /// comments, then images (only when there are placed
  /// images), buttons (only when there are buttons),
  /// imageData (only with images) and attachmentData (only
  /// with buttons) LAST, so the bulky base64 sits at the end
  /// of the file. With no images and no buttons none of the
  /// four keys is written and the output is byte-identical
  /// to the pre-image format. The written `imageData` /
  /// `attachmentData` are canonicalised alike: entries no
  /// placement/button references are dropped, and entries
  /// with identical mime+base64 are merged into the first
  /// such key (references to a merged key are rewritten to
  /// it in the output; the in-memory program is not
  /// mutated). A placement/button whose `data` key has no
  /// entry is kept as-is (it renders/opens as a placeholder),
  /// so a hand-edited file round-trips instead of losing it.
  JsonObject toJson() {
    final json = <String, Object?>{
      'instances': instances.map((i) => i.toJson()).toList(),
      'connections': connections.map((c) => c.toJson()).toList(),
      'comments': comments.map((c) => c.toJson()).toList(),
    };
    if (images.isEmpty && buttons.isEmpty) return json;
    final imageKeys = _canonicalDataKeys<ArImageData>(
      [for (final image in images) image.data],
      imageData,
      (a, b) => a.sameContentAs(b),
    );
    final attachmentKeys = _canonicalDataKeys<ArAttachmentData>(
      [for (final button in buttons) button.data],
      attachmentData,
      (a, b) => a.sameContentAs(b),
    );
    if (images.isNotEmpty) {
      json['images'] = <Object?>[
        for (final image in images)
          (ArPatchImage(
            id: image.id,
            x: image.x,
            y: image.y,
            w: image.w,
            h: image.h,
            z: image.z,
            data: imageKeys.canonicalKey[image.data] ?? image.data,
          )).toJson(),
      ];
    }
    if (buttons.isNotEmpty) {
      json['buttons'] = <Object?>[
        for (final button in buttons)
          (ArPatchButton(
            id: button.id,
            x: button.x,
            y: button.y,
            w: button.w,
            h: button.h,
            z: button.z,
            label: button.label,
            kind: button.kind,
            data: attachmentKeys.canonicalKey[button.data] ?? button.data,
            fileName: button.fileName,
          )).toJson(),
      ];
    }
    if (images.isNotEmpty) {
      json['imageData'] = <String, Object?>{
        for (final entry in imageKeys.kept.entries)
          entry.key: entry.value.toJson(),
      };
    }
    if (buttons.isNotEmpty) {
      json['attachmentData'] = <String, Object?>{
        for (final entry in attachmentKeys.kept.entries)
          entry.key: entry.value.toJson(),
      };
    }
    return json;
  }

  /// Canonicalisation shared by `imageData` and
  /// `attachmentData`: given the referenced keys in order and
  /// the stored entries, the kept entries (first key per
  /// distinct content, unreferenced dropped) and the
  /// old-key -> kept-key rewrite for merged duplicates.
  static ({Map<String, String> canonicalKey, Map<String, T> kept})
      _canonicalDataKeys<T>(
    List<String> referencedKeys,
    Map<String, T> entries,
    bool Function(T a, T b) sameContent,
  ) {
    final canonicalKey = <String, String>{};
    final kept = <String, T>{};
    for (final key in referencedKeys) {
      final data = entries[key];
      if (data == null || canonicalKey.containsKey(key)) continue;
      String? duplicateOf;
      for (final entry in kept.entries) {
        if (sameContent(entry.value, data)) {
          duplicateOf = entry.key;
          break;
        }
      }
      if (duplicateOf != null) {
        canonicalKey[key] = duplicateOf;
      } else {
        canonicalKey[key] = key;
        kept[key] = data;
      }
    }
    return (canonicalKey: canonicalKey, kept: kept);
  }

  /// Every drawable element in drawing order (back to front):
  /// effective z, then kind (wires, images, comments, object
  /// boxes, buttons), then index within its list. Hit-testing
  /// walks
  /// this list in reverse so the topmost element wins.
  List<ArLayerItem> layerOrder() {
    final items = <ArLayerItem>[
      for (var i = 0; i < connections.length; i++)
        ArLayerItem(
          kind: ArLayerKind.connection,
          index: i,
          effectiveZ: connections[i].effectiveZ,
          connection: connections[i],
        ),
      for (var i = 0; i < images.length; i++)
        ArLayerItem(
          kind: ArLayerKind.image,
          index: i,
          effectiveZ: images[i].effectiveZ,
          image: images[i],
        ),
      for (var i = 0; i < comments.length; i++)
        ArLayerItem(
          kind: ArLayerKind.comment,
          index: i,
          effectiveZ: comments[i].effectiveZ,
          comment: comments[i],
        ),
      for (var i = 0; i < instances.length; i++)
        ArLayerItem(
          kind: ArLayerKind.instance,
          index: i,
          effectiveZ: instances[i].effectiveZ,
          instance: instances[i],
        ),
      for (var i = 0; i < buttons.length; i++)
        ArLayerItem(
          kind: ArLayerKind.button,
          index: i,
          effectiveZ: buttons[i].effectiveZ,
          button: buttons[i],
        ),
    ];
    items.sort((a, b) {
      final byZ = a.effectiveZ.compareTo(b.effectiveZ);
      if (byZ != 0) return byZ;
      final byKind = a.kind.index.compareTo(b.kind.index);
      if (byKind != 0) return byKind;
      return a.index.compareTo(b.index);
    });
    return items;
  }

  double? _zOf(ArLayerRef ref) => switch (ref.kind) {
        ArLayerKind.connection => connections[ref.index].z,
        ArLayerKind.image => images[ref.index].z,
        ArLayerKind.comment => comments[ref.index].z,
        ArLayerKind.instance => instances[ref.index].z,
        ArLayerKind.button => buttons[ref.index].z,
      };

  void _setZ(ArLayerRef ref, double? z) {
    // Canonical form: a z equal to the kind default is stored
    // unset (null), so reordering back to the default layer
    // does not leave a redundant field in the file.
    final value = (z != null && z == ref.kind.defaultZ) ? null : z;
    switch (ref.kind) {
      case ArLayerKind.connection:
        connections[ref.index].z = value;
      case ArLayerKind.image:
        images[ref.index].z = value;
      case ArLayerKind.comment:
        comments[ref.index].z = value;
      case ArLayerKind.instance:
        instances[ref.index].z = value;
      case ArLayerKind.button:
        buttons[ref.index].z = value;
    }
  }

  bool _isValidRef(ArLayerRef ref) => switch (ref.kind) {
        ArLayerKind.connection =>
          ref.index >= 0 && ref.index < connections.length,
        ArLayerKind.image => ref.index >= 0 && ref.index < images.length,
        ArLayerKind.comment => ref.index >= 0 && ref.index < comments.length,
        ArLayerKind.instance => ref.index >= 0 && ref.index < instances.length,
        ArLayerKind.button => ref.index >= 0 && ref.index < buttons.length,
      };

  /// Apply a layer-order operation to [selected] elements
  /// (any mix of wires/images/comments/object boxes/buttons;
  /// the
  /// selection's internal relative order is preserved).
  /// Returns true when the order changed.
  ///
  /// Semantics: bring-to-front / send-to-back move the whole
  /// selection above/below everything else; bring-forward /
  /// send-backward move each selected element one step in the
  /// total [layerOrder] (a contiguous block swaps with the
  /// single element beyond it). Already-front/back selections
  /// are a no-op (no z churn).
  ///
  /// Only the selected elements' `z` values are rewritten
  /// when values exist that realise the new order (the usual
  /// case: front = max+1..., forward = between the neighbours
  /// it swapped past). When the neighbours share one effective
  /// z (e.g. stepping one default-z box past another), no
  /// single value fits between them, so every element is
  /// renumbered to spaced explicit values (10, 20, ...) in
  /// the new order. Element lists themselves never reorder,
  /// so indices (and selections) stay valid.
  bool applyZOrder(List<ArLayerRef> selected, ZOrderAction action) {
    final chosen = <ArLayerRef>{
      for (final ref in selected)
        if (_isValidRef(ref)) ref,
    };
    if (chosen.isEmpty) return false;
    final current = layerOrder();
    if (chosen.length >= current.length) return false;
    final isChosen = <ArLayerRef, bool>{
      for (final item in current) item.ref: chosen.contains(item.ref),
    };
    final desired = List<ArLayerItem>.of(current);
    switch (action) {
      case ZOrderAction.bringToFront:
        desired
          ..removeWhere((item) => isChosen[item.ref]!)
          ..addAll(current.where((item) => isChosen[item.ref]!));
      case ZOrderAction.sendToBack:
        desired
          ..removeWhere((item) => isChosen[item.ref]!)
          ..insertAll(0, current.where((item) => isChosen[item.ref]!));
      case ZOrderAction.bringForward:
        // Top-down, so a contiguous block swaps with the one
        // element above it and non-contiguous selections each
        // step once.
        for (var i = desired.length - 2; i >= 0; i--) {
          if (isChosen[desired[i].ref]! && !isChosen[desired[i + 1].ref]!) {
            final tmp = desired[i];
            desired[i] = desired[i + 1];
            desired[i + 1] = tmp;
          }
        }
      case ZOrderAction.sendBackward:
        for (var i = 1; i < desired.length; i++) {
          if (isChosen[desired[i].ref]! && !isChosen[desired[i - 1].ref]!) {
            final tmp = desired[i];
            desired[i] = desired[i - 1];
            desired[i - 1] = tmp;
          }
        }
    }
    var unchanged = true;
    for (var i = 0; i < current.length; i++) {
      if (current[i].ref != desired[i].ref) {
        unchanged = false;
        break;
      }
    }
    if (unchanged) return false;

    // Try to realise the desired order by rewriting only the
    // selected elements' z: each maximal run of selected
    // elements in the desired order must land strictly
    // between the effective z of the unselected neighbours
    // around it (open-ended at the front/back).
    final assignments = <ArLayerRef, double>{};
    var feasible = true;
    var i = 0;
    while (i < desired.length && feasible) {
      if (!isChosen[desired[i].ref]!) {
        i++;
        continue;
      }
      var j = i;
      while (j < desired.length && isChosen[desired[j].ref]!) {
        j++;
      }
      final run = desired.sublist(i, j);
      final lower = i > 0 ? desired[i - 1].effectiveZ : null;
      final upper = j < desired.length ? desired[j].effectiveZ : null;
      final values = _zValuesBetween(lower, upper, run.length);
      if (values == null) {
        feasible = false;
        break;
      }
      for (var k = 0; k < run.length; k++) {
        assignments[run[k].ref] = values[k];
      }
      i = j;
    }
    if (feasible) {
      // Verify with the real sort (kind/index tie-breaks and
      // float rounding could still spoil a tight interval).
      final saved = <ArLayerRef, double?>{
        for (final ref in assignments.keys) ref: _zOf(ref),
      };
      assignments.forEach(_setZ);
      final realised = layerOrder();
      var ok = realised.length == desired.length;
      for (var k = 0; ok && k < desired.length; k++) {
        if (realised[k].ref != desired[k].ref) ok = false;
      }
      if (ok) return true;
      saved.forEach(_setZ);
    }
    // Renumber everything to spaced explicit values in the
    // desired order. A value landing on a kind default is
    // stored unset by _setZ, which keeps the same effective
    // z and therefore the same order.
    for (var k = 0; k < desired.length; k++) {
      _setZ(desired[k].ref, (k + 1) * 10.0);
    }
    return true;
  }

  /// Set the whole layer order at once (the Layers tab's
  /// drag-and-drop): [frontToBack] must name every drawable
  /// element exactly once, frontmost first. Returns true when
  /// the order changed.
  ///
  /// A changed order normalizes every element's `z` to spaced
  /// values in the new order -- back to front 10, 20, 30, ... --
  /// so the list order and the effective-z order agree exactly,
  /// with no reliance on the kind/index tie-breaks. A value
  /// landing on a kind default is stored unset (see [_setZ]),
  /// which keeps the same effective z. Dropping an element
  /// back where it started is a no-op: no z churn, even when
  /// the current values are not normalized. An argument that
  /// is not a permutation of all elements (missing, duplicated
  /// or out-of-range refs -- e.g. the patch changed under a
  /// drag) is rejected whole and changes nothing. Element
  /// lists themselves never reorder, so indices (and
  /// selections) stay valid.
  bool reorderLayers(List<ArLayerRef> frontToBack) {
    final current = layerOrder();
    if (frontToBack.length != current.length) return false;
    final seen = <ArLayerRef>{};
    for (final ref in frontToBack) {
      if (!_isValidRef(ref) || !seen.add(ref)) return false;
    }
    var unchanged = true;
    for (var i = 0; i < current.length; i++) {
      if (frontToBack[i] != current[current.length - 1 - i].ref) {
        unchanged = false;
        break;
      }
    }
    if (unchanged) return false;
    // frontToBack reversed is back-to-front: assign 10, 20, ...
    for (var i = 0; i < frontToBack.length; i++) {
      _setZ(frontToBack[frontToBack.length - 1 - i], (i + 1) * 10.0);
    }
    return true;
  }

  /// [count] strictly increasing values strictly between
  /// [lower] and [upper] (either may be null for open-ended),
  /// or null when floating point cannot represent them
  /// (neighbours too close / magnitudes too large).
  static List<double>? _zValuesBetween(
      double? lower, double? upper, int count) {
    final values = <double>[];
    if (lower == null && upper == null) return null;
    if (upper == null) {
      for (var k = 0; k < count; k++) {
        values.add(lower! + 1 + k);
      }
    } else if (lower == null) {
      for (var k = 0; k < count; k++) {
        values.add(upper - count + k);
      }
    } else {
      if (!(upper > lower)) return null;
      for (var k = 0; k < count; k++) {
        values.add(lower + (upper - lower) * (k + 1) / (count + 1));
      }
    }
    var previous = lower ?? double.negativeInfinity;
    for (final v in values) {
      if (!v.isFinite || !(v > previous)) return null;
      if (upper != null && !(v < upper)) return null;
      previous = v;
    }
    return values;
  }

  /// A fresh placed-image id (`img_1`, `img_2`, ... smallest
  /// unused), for insert/copy/paste/duplicate.
  String generateImageId() {
    final used = images.map((image) => image.id).toSet();
    var n = 1;
    while (used.contains('img_$n')) {
      n++;
    }
    return 'img_$n';
  }

  /// Store [data] in [imageData], reusing the existing key
  /// when identical content (same mime + base64) is already
  /// stored, else under the smallest unused `image_NN` key.
  /// Returns the key a placement should reference.
  String addImageData(ArImageData data) {
    for (final entry in imageData.entries) {
      if (entry.value.sameContentAs(data)) return entry.key;
    }
    var n = 1;
    String key;
    do {
      key = 'image_${n.toString().padLeft(2, '0')}';
      n++;
    } while (imageData.containsKey(key));
    imageData[key] = data;
    return key;
  }

  /// A fresh button id (`btn_1`, `btn_2`, ... smallest
  /// unused), for insert/copy/paste/duplicate.
  String generateButtonId() {
    final used = buttons.map((button) => button.id).toSet();
    var n = 1;
    while (used.contains('btn_$n')) {
      n++;
    }
    return 'btn_$n';
  }

  /// Store [data] in [attachmentData], reusing the existing
  /// key when identical content (same mime + base64) is
  /// already stored, else under the smallest unused
  /// `attachment_NN` key. Returns the key a button should
  /// reference.
  String addAttachmentData(ArAttachmentData data) {
    for (final entry in attachmentData.entries) {
      if (entry.value.sameContentAs(data)) return entry.key;
    }
    var n = 1;
    String key;
    do {
      key = 'attachment_${n.toString().padLeft(2, '0')}';
      n++;
    } while (attachmentData.containsKey(key));
    attachmentData[key] = data;
    return key;
  }

  /// Compact JSON form (undo snapshots, dirty checks). Not the
  /// on-disk format; see [saveFile] for that.
  String toJsonString() => jsonEncode(toJson());

  /// Parses [toJsonString] output or `.ard`/`.arh` file content.
  /// Empty text (Gson: null program) yields an empty program.
  static ArProgram fromJsonString(String text) {
    text = stripUtf8Bom(text);
    if (text.trim().isEmpty) return ArProgram();
    final decoded = jsonDecode(text);
    if (decoded == null) return ArProgram();
    return ArProgram.fromJson(asJsonObject(decoded));
  }

  /// Loads a `.ard`/`.arh` file. An empty file (Gson: null program)
  /// yields an empty program. Failures are wrapped in an
  /// [ArdestanException] (missing/unreadable file: user error;
  /// malformed JSON: file-format error; see ERROR-HANDLING.md).
  static Future<ArProgram> loadFile(String path) async {
    try {
      return ArProgram.fromJsonString(await File(path).readAsString());
    } catch (e) {
      throw wrapFileError(e, what: 'patch file', path: path);
    }
  }

  /// Saves in the Java format: Gson pretty printing with a tab indent
  /// and Gson HTML escaping (see [encodeJsonLikeGson]).
  ///
  /// The write is atomic (temp sibling + rename, as Java's
  /// `AtomicFiles.writeUtf8` in JsonProgramWriter): a crash or
  /// failure mid-write keeps the previous patch file instead of
  /// leaving it truncated. The temp name is unique per call so
  /// concurrent saves of the same path cannot interleave.
  Future<void> saveFile(String path) =>
      writeFileAtomically(path, encodeJsonLikeGson(toJson()));

  ArInstance? instanceByName(String instanceName) {
    for (final i in instances) {
      if (i.instanceName == instanceName) return i;
    }
    return null;
  }
}

// ---------------------------------------------------------------------------
// ArgType: argument classification (org.ardestan.generator.ArgType)
// ---------------------------------------------------------------------------

bool _isDigit(String c) {
  final u = c.codeUnitAt(0);
  return u >= 0x30 && u <= 0x39;
}

bool _isIntArgument(String v) {
  var i = 0;
  if (v.isNotEmpty && v[0] == '-') i++;
  var numFound = false;
  for (; i < v.length; i++) {
    if (!_isDigit(v[i])) return false;
    numFound = true;
  }
  return numFound;
}

/// Decimal float, optionally with an exponent (`1e20`, `-1.5e-3`,
/// `.5e2`): the framework value union holds a `float`, and C++
/// accepts these literals as-is, so they are FLOAT, not symbols
/// (matching Java `ArgType.isFloatArgument`). A plain integer is
/// INT, handled before this check; a leading `+` is not accepted,
/// as in Java.
final _floatRe = RegExp(r'^-?(\d+\.\d*|\.\d+|\d+)([eE][+-]?\d+)?$');

bool _isFloatArgument(String v) =>
    _floatRe.hasMatch(v) &&
    (v.contains('.') || v.contains('e') || v.contains('E'));

final _symbolRe = RegExp(r'^[\p{L}\p{Nd}_]+$', unicode: true);

bool _isSymbolArgument(String v) => v.isNotEmpty && _symbolRe.hasMatch(v);

bool _isParameterArgument(String v) {
  if (v.length < 2 || v[0] != r'$') return false;
  for (var i = 1; i < v.length; i++) {
    if (!_isDigit(v[i])) return false;
  }
  return true;
}

/// Port of `ArgType.getArgumentTypeString`.
///
/// Returns `STRING` for anything starting with a double quote (even an
/// unterminated string literal; the stricter check lives in
/// `ArgType.getArgumentType`, which argument validation uses),
/// otherwise `INT`, `FLOAT`, `SYM_ID`, `Parameter` (for `$1`, `$2`,
/// ... subpatch parameters), or `INVALID`. Note the exact casing of
/// `Parameter`, as in Java. Exponent forms (`1e5`) are `FLOAT`.
/// Other digit-leading tokens that are not plain decimal numbers
/// (`0x10`, `123abc`, full-width digits) classify as `SYM_ID`
/// (audit L1, by design): in a numeric argument position the box
/// is invalid and `errorFor` explains why; in a symbol position
/// they are ordinary symbols (`ID_123ABC` is a valid C++
/// identifier thanks to the `ID_` prefix).
String argTypeOf(String value) {
  if (value.startsWith('"')) return 'STRING';
  if (value.isEmpty) return 'INVALID'; // Java throws here.
  if (_isIntArgument(value)) return 'INT';
  if (_isFloatArgument(value)) return 'FLOAT';
  if (_isSymbolArgument(value)) return 'SYM_ID';
  if (_isParameterArgument(value)) return 'Parameter';
  return 'INVALID';
}

/// Whether [value] is a well-formed string argument: a double quote,
/// any content (including further double quotes and backslashes,
/// which [parseBoxText] produces from `\"` / `\\` in the box text),
/// and a closing double quote.
///
/// This deliberately deviates from Java's `ArgType.isStringArgument`,
/// whose escape check `(c != '\\' || c != '"')` is always true, so
/// any backslash inside the quotes made the value invalid while an
/// unescaped inner quote (from `\"`) slipped through and generated
/// uncompilable C++. Here the check agrees with the tokeniser, and
/// sketch generation re-escapes the content for C++.
bool isStringArgument(String value) =>
    value.length >= 2 && value.startsWith('"') && value.endsWith('"');

/// Whether an INT argument token fits the framework's `int32_t`
/// value union member. Tokens with leading zeroes are decimal here
/// (generation normalises them; raw emission would make C++ read
/// them as octal).
bool isInt32Argument(String value) {
  final n = BigInt.tryParse(value);
  return n != null &&
      n >= BigInt.from(-2147483648) &&
      n <= BigInt.from(2147483647);
}

/// Whether a FLOAT argument token fits the framework's `float`
/// (32-bit) value union member: finite and no larger than FLT_MAX.
bool isFloat32Argument(String value) {
  final n = double.tryParse(value);
  return n != null && n.isFinite && n.abs() <= 3.4028234663852886e38;
}

// ---------------------------------------------------------------------------
// Object box text parsing (org.ardestan.gui.visual.ObjectBox)
// ---------------------------------------------------------------------------

/// Token separators. Besides ASCII whitespace, the full-width
/// space U+3000 (and no-break space) separate tokens: typing
/// `metro　1000` with a Japanese IME used to produce one unknown
/// class token with no hint why (audit L7). Inside a quoted
/// string token they are preserved, as before.
bool _isWhitespace(String c) =>
    c == ' ' ||
    c == '\t' ||
    c == '\n' ||
    c == '\r' ||
    c == '\f' ||
    c == '\v' ||
    c == '\u3000' ||
    c == '\u00A0';

/// Splits object box text into tokens: the first token is the class
/// name, the rest are arguments. Port of `ObjectBox.parseBoxText`'s
/// tokenising (`parseNextToken` / `parseString` / `skipSpace`):
///
///  * tokens are separated by whitespace;
///  * a token starting with `"` is a string token running to the next
///    unescaped `"` (it may contain whitespace) and keeps its quotes;
///    inside it, `\"` becomes `"` and `\\` becomes `\`, and a
///    backslash before any other character is dropped (Java
///    behaviour);
///  * an unterminated string token runs to the end of the text
///    (Java throws in some of these cases; here it just ends).
List<String> parseBoxText(String text) {
  final chars = text.split('');
  var pos = 0;

  void skipSpace() {
    while (pos < chars.length && _isWhitespace(chars[pos])) {
      pos++;
    }
  }

  String parseString() {
    final buf = StringBuffer();
    buf.write(chars[pos++]); // opening quote
    if (pos >= chars.length) return buf.toString();
    while (pos < chars.length && chars[pos] != '"') {
      final c = chars[pos++];
      if (c != r'\') {
        buf.write(c);
        continue;
      }
      if (pos >= chars.length) break; // Java throws; stop instead.
      final e = chars[pos++];
      // \" -> ", \\ -> \, \<other> -> <other> (backslash dropped).
      buf.write(e);
    }
    if (pos < chars.length && chars[pos] == '"') {
      buf.write(chars[pos++]); // closing quote
    }
    return buf.toString();
  }

  String parseNextToken() {
    if (chars[pos] == '"') return parseString();
    final buf = StringBuffer();
    while (pos < chars.length && !_isWhitespace(chars[pos])) {
      buf.write(chars[pos++]);
    }
    return buf.toString();
  }

  final tokens = <String>[];
  skipSpace();
  while (pos < chars.length) {
    tokens.add(parseNextToken());
    skipSpace();
  }
  return tokens;
}

/// Builds an [ArInstance] from object box text, the way
/// `ObjectBox.parseBoxText` + `updateNumOfInletsAndOutlets` do:
///
///  * first token = class name, remaining tokens = arguments (typed
///    with [argTypeOf]);
///  * [ArInstance.valid] is true only when the class exists in [db],
///    its arguments pass [ArClassInfo.checkArguments], and the
///    resulting inlet/outlet counts are within the Java maxima
///    (5 inlets / 8 outlets);
///  * inlet/outlet counts come from the class info and the arguments
///    (so `gate 3` gets 3 outlets, `trigger b i` 2 outlets, ...).
///
/// Differences from the Java GUI object, which keeps its previous
/// class/arguments when the new text is invalid: here [className] and
/// [ArInstance.args] always reflect the typed text (so an editor can
/// show and re-save it), an unknown class keeps the default 1 inlet /
/// 1 outlet instead of a fresh Java box's 0/0, and a known class with
/// bad arguments still gets its computed inlet/outlet counts.
///
/// [ArInstance.instanceName] defaults to `<className>_0` (or
/// `invalid_object_0` for empty text, as `JsonProgramWriter` names
/// invalid objects); callers adding the instance to a program should
/// rename it with [generateInstanceName]. Width follows the size the
/// Java GUI saves for these boxes: `max(64, boxText.length * 8 + 32)`,
/// height 16.
ArInstance instanceFromBoxText(
  String boxText,
  ArClassDatabase db, {
  int x = 0,
  int y = 0,
}) {
  final tokens = parseBoxText(boxText);
  final className = tokens.isEmpty ? '' : tokens.first;
  final argValues = tokens.length <= 1 ? <String>[] : tokens.sublist(1);
  final info = className.isEmpty ? null : db[className];

  var valid = false;
  var numOfInlets = 1;
  var numOfOutlets = 1;
  if (info != null) {
    numOfInlets = info.numInletsFor(argValues);
    numOfOutlets = info.numOutletsFor(argValues);
    valid = info.checkArguments(argValues) &&
        numOfInlets >= 0 &&
        numOfInlets <= ArClassInfo.maxNumOfInlets &&
        numOfOutlets >= 0 &&
        numOfOutlets <= ArClassInfo.maxNumOfOutlets;
  }

  final w = boxText.length * 8 + 32;
  return ArInstance(
    instanceName: '${className.isEmpty ? 'invalid_object' : className}_0',
    className: className,
    x: x,
    y: y,
    w: w < 64 ? 64 : w,
    h: 16,
    numOfInlets: numOfInlets,
    numOfOutlets: numOfOutlets,
    args: argValues.map((v) => ArArg(argTypeOf(v), v)).toList(),
    valid: valid,
    boxText: boxText,
  );
}

/// Generates an instance name of the form `<className>_<n>` that is
/// not used in [program] yet (smallest such `n`, starting at 0).
///
/// This matches Java's `InstanceNaming`: a box keeps its name for
/// its whole life (a class change does not rename it), new/pasted
/// boxes get the smallest free `<class>_<n>`, and saving preserves
/// existing names and numbering gaps, renaming only unnamed boxes
/// and later duplicates.
String generateInstanceName(ArProgram program, String className) {
  final used = program.instances.map((i) => i.instanceName).toSet();
  var n = 0;
  while (used.contains('${className}_$n')) {
    n++;
  }
  return '${className}_$n';
}
