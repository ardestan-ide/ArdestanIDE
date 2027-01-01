/// Typed JSON access for the model layer.
///
/// Every persisted format (`.ard`/`.arh` patches, `.arp` projects,
/// `.aud` user-defined objects, `DefaultClassDatabase.json`) is
/// read and written through model classes (`ArProgram`,
/// `ProjectSettings`, `ArClassInfo`, ...); this file is the one
/// place that knows how decoded JSON values are cast and coerced,
/// so no other code handles `Map<String, dynamic>` directly.
///
/// Compatibility rules live with the models, not here: e.g. the
/// pre-2026-12-30 `onlyLeftMostInletIsHot` key is dual-read in
/// `ArClassInfo.fromJson` and only the corrected key is written.
///
/// Canonical format (2026-12-30, FORMAT-COMPAT in
/// BUG-AUDIT-20261230.md): strict JSON syntax and strict field
/// types in both implementations -- a numeric string is not an
/// int (`x:"5"` is a file-format error), a fractional number is
/// not an int, and non-finite doubles are rejected. The only
/// dual-read exceptions are old `.aud` string port counts, the
/// old `onlyLeftMostInletIsHot` key, a UTF-8 BOM, and
/// missing/null fields taking the documented defaults. Unknown
/// fields are dropped on the next save (the models write exactly
/// the fields they know, in canonical key order), and duplicate
/// JSON keys keep the last value (`jsonDecode` / Gson semantics).
/// Extending a format therefore means adding the field to its
/// model class.
library;

/// Strips a leading UTF-8 byte-order mark (U+FEFF) from JSON
/// [text]. Windows editors (some Notepad versions) write one, and
/// `jsonDecode` rejects it, which used to make an otherwise valid
/// `.ard`/`.arp`/`.aud` file unloadable (audit M13).
String stripUtf8Bom(String text) =>
    text.startsWith('\uFEFF') ? text.substring(1) : text;

/// A decoded JSON object. Values are `Object?` (null, bool, num,
/// String, List, or JsonObject), never `dynamic`.
typedef JsonObject = Map<String, Object?>;

/// Casts a decoded JSON value to [JsonObject]; throws a
/// [TypeError] when it is not a JSON object, as the previous
/// inline casts did.
JsonObject asJsonObject(Object? value) =>
    (value as Map).cast<String, Object?>();

/// Like [asJsonObject], but null/non-object values become null.
/// For tolerant parsers (arduino-cli output).
JsonObject? tryJsonObject(Object? value) =>
    value is Map ? value.cast<String, Object?>() : null;

/// The list of JSON objects under [key]; missing/null becomes an
/// empty list (documented default). A non-list value, or a
/// non-object element, is a file-format error; a null element
/// becomes an empty object (all-default element), matching the
/// Java loader's null-element handling.
List<JsonObject> jsonObjectList(JsonObject json, String key) {
  final raw = json[key];
  if (raw == null) return const <JsonObject>[];
  if (raw is! List) {
    throw FormatException('field "$key" must be an array: $raw');
  }
  return raw.map((e) {
    if (e == null) return <String, Object?>{};
    if (e is Map) return e.cast<String, Object?>();
    throw FormatException('field "$key" must contain objects: $e');
  }).toList();
}

/// String field, or null when missing/null. A non-string value is
/// a file-format error (strict field types, C6).
String? jsonStringOrNull(JsonObject json, String key) {
  final v = json[key];
  if (v == null) return null;
  if (v is String) return v;
  throw FormatException('field "$key" must be a string: $v');
}

/// String field with a [fallback] for missing/null.
String jsonString(JsonObject json, String key, [String fallback = '']) =>
    jsonStringOrNull(json, key) ?? fallback;

/// Bool field with a [fallback] for missing/null. A non-bool
/// value (e.g. `"true"`) is a file-format error.
bool jsonBool(JsonObject json, String key, [bool fallback = false]) {
  final v = json[key];
  if (v == null) return fallback;
  if (v is bool) return v;
  throw FormatException('field "$key" must be a boolean: $v');
}

/// Int field: an integral JSON number in int32 range, or
/// [fallback] for missing/null. A numeric string (`"5"`), a
/// fractional value (`3.9`, which used to truncate), a non-finite
/// value (`1e999` decodes to Infinity), or an out-of-int32 value
/// (`1e100` used to saturate to int64 max) is a file-format
/// error -- the same verdict the Java loader gives (C5/C6).
int jsonInt(JsonObject json, String key, [int fallback = 0]) {
  final v = json[key];
  if (v == null) return fallback;
  if (v is! num) {
    throw FormatException('field "$key" must be an integer: $v');
  }
  if (!v.isFinite || v != v.truncateToDouble()) {
    throw FormatException('field "$key" is not an integer: $v');
  }
  if (v < -2147483648 || v > 2147483647) {
    throw FormatException(
        'field "$key" is out of the 32-bit integer range: $v');
  }
  return v.toInt();
}

/// Double field: a finite JSON number (ints widen), or [fallback]
/// for missing/null. A numeric string, or a non-finite value
/// (JSON `1e999`; the strings `"NaN"` / `"Infinity"` are not
/// numbers at all under strict typing), is a file-format error:
/// a non-finite comment `fontSize` used to reach PDF export and
/// emit invalid PDF operators (audit M10).
double jsonDouble(JsonObject json, String key, [double fallback = 0]) {
  final v = json[key];
  if (v == null) return fallback;
  if (v is! num) {
    throw FormatException('field "$key" must be a number: $v');
  }
  final n = v.toDouble();
  if (!n.isFinite) {
    throw FormatException('field "$key" is not a finite number: $v');
  }
  return n;
}

/// Nullable double field: a finite JSON number (ints widen),
/// or null when missing/null. Used for the optional `z`
/// layer-order field, where null means "use the kind default"
/// and the key is omitted on save. A numeric string or a
/// non-finite value is a file-format error, as in [jsonDouble].
double? jsonDoubleOrNull(JsonObject json, String key) {
  final v = json[key];
  if (v == null) return null;
  if (v is! num) {
    throw FormatException('field "$key" must be a number: $v');
  }
  final n = v.toDouble();
  if (!n.isFinite) {
    throw FormatException('field "$key" is not a finite number: $v');
  }
  return n;
}

/// String list field; missing/null becomes an empty list
/// (class-database `argTypes` etc.). A non-list value or a
/// non-string element is a file-format error; a null element
/// becomes the empty string.
List<String> jsonStringList(JsonObject json, String key) {
  final raw = json[key];
  if (raw == null) return const <String>[];
  if (raw is! List) {
    throw FormatException('field "$key" must be an array: $raw');
  }
  return raw.map((e) {
    if (e == null) return '';
    if (e is String) return e;
    throw FormatException('field "$key" must contain strings: $e');
  }).toList();
}
