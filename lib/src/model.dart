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
      };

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

  ArConnection(
    this.src,
    this.outletNo,
    this.dest,
    this.inletNo, {
    List<ArWirePoint>? points,
    this.jump = false,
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
      };

  @override
  String toString() => 'ArConnection($src:$outletNo -> $dest:$inletNo)';
}

/// A comment box: `JsonCommentBox`.
///
/// Defaults follow the Java GUI: `GUIFont.DefaultFontSize` is 14 and
/// the default font name on macOS (the platform the help files were
/// saved on) is `Courier`; new comment boxes are black.
class ArComment {
  int x;
  int y;
  String comment;
  String fontName;
  double fontSize;
  int r;
  int g;
  int b;

  ArComment({
    this.x = 0,
    this.y = 0,
    this.comment = '',
    this.fontName = 'Courier',
    this.fontSize = 14,
    this.r = 0,
    this.g = 0,
    this.b = 0,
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
      };

  @override
  String toString() => 'ArComment($x, $y, "$comment")';
}

/// A whole patch: `JsonARProgram`, the content of a `.ard` (patch) or
/// `.arh` (help) file.
class ArProgram {
  List<ArInstance> instances;
  List<ArConnection> connections;
  List<ArComment> comments;

  ArProgram({
    List<ArInstance>? instances,
    List<ArConnection>? connections,
    List<ArComment>? comments,
  })  : instances = instances ?? <ArInstance>[],
        connections = connections ?? <ArConnection>[],
        comments = comments ?? <ArComment>[];

  /// Missing/null lists become empty, as in
  /// `JsonProgramLoader.parseJsonARProgram`.
  factory ArProgram.fromJson(JsonObject json) => ArProgram(
        instances:
            jsonObjectList(json, 'instances').map(ArInstance.fromJson).toList(),
        connections: jsonObjectList(json, 'connections')
            .map(ArConnection.fromJson)
            .toList(),
        comments:
            jsonObjectList(json, 'comments').map(ArComment.fromJson).toList(),
      );

  JsonObject toJson() => <String, Object?>{
        'instances': instances.map((i) => i.toJson()).toList(),
        'connections': connections.map((c) => c.toJson()).toList(),
        'comments': comments.map((c) => c.toJson()).toList(),
      };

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
