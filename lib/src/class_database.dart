/// Class (object type) database for Ardestan.
///
/// Faithful Dart port of:
///  * `org.ardestan.arclass.ARClassInfo` (constants, behavior types),
///  * `org.ardestan.arclass.ARClassInfoNative` (the entries of
///    `DefaultClassDatabase.json` and of user-defined object `.aud`
///    definition files: inlet/outlet count rules and argument
///    validation),
///  * `org.ardestan.arclass.ARClassInfoSubpatch` and
///    `ARClassInfoUserDefined` (see [ArClassInfo.isSubpatch] /
///    [ArClassInfo.isUserDefined] and the factories below), and
///  * `org.ardestan.json.JsonClassInfoLoader` /
///    `org.ardestan.arclass.ARClassDatabase` (loading the database).
///
/// In Java these are three classes behind an abstract base. Here they
/// are one class with flags, because the rest of the port only needs
/// the common surface; the variant-specific behaviour (subpatch
/// argument checking always succeeds, inlet/outlet counts derived
/// from `inlet`/`outlet` objects inside the subpatch, user-defined
/// objects delegating to their `.aud` definition) is implemented in
/// the methods below.
library;

import 'dart:convert';
import 'dart:io';

import 'errors.dart';
import 'json_codec.dart';
import 'model.dart';

/// Rule forms of a [PortCountSpec]: the count is derived from the
/// instance's arguments instead of being fixed.
enum PortCountRule {
  firstArg('first_arg'),
  firstArgPlusOne('first_arg_plus_one'),
  numArgs('num_args'),
  numArgsPlusOne('num_args_plus_one');

  const PortCountRule(this.jsonValue);

  /// The string as written in `DefaultClassDatabase.json` / `.aud`.
  final String jsonValue;

  static PortCountRule? fromJsonValue(String value) {
    for (final rule in values) {
      if (rule.jsonValue == value) return rule;
    }
    return null;
  }
}

/// Inlet/outlet count specification of a class: a fixed count or a
/// [PortCountRule].
///
/// Canonical form (2026-12-30, audit C1): a fixed count is a JSON
/// number (`2`) and a rule is a string (`"first_arg"`, ...), in
/// `DefaultClassDatabase.json` key order with explicit nulls.
/// Old files with a numeric string (`"2"`, which Java's Gson
/// `String` fields used to write) still load and are migrated to
/// the numeric form on the next save; use [resolve] for the count
/// of a concrete instance.
class PortCountSpec {
  const PortCountSpec._(this._jsonValue);

  /// A fixed count, written as a JSON number.
  const PortCountSpec.fixed(int count) : _jsonValue = count;

  /// A count derived from the instance's arguments.
  factory PortCountSpec.rule(PortCountRule rule) =>
      PortCountSpec._(rule.jsonValue);

  /// Parses a decoded JSON value into canonical form: a numeric
  /// string (`"2"`, old Java `.aud`) becomes the number 2, a rule
  /// string stays a string, missing/null becomes a fixed 0.
  /// Anything else is kept only so [isValidFor] can reject it
  /// with the offending value in the message.
  factory PortCountSpec.parse(Object? value) {
    if (value == null) return const PortCountSpec.fixed(0);
    if (value is String) {
      final n = _parseJavaInt(value.trim());
      if (n != null) return PortCountSpec.fixed(n);
    }
    return PortCountSpec._(value);
  }

  final Object? _jsonValue;

  /// The canonical value as written back to JSON (int for a fixed
  /// count, rule string for a rule).
  Object? get jsonValue => _jsonValue;

  /// The specification as a string, as Java's
  /// `getNumOfInletsString()` / `getNumOfOutletsString()`.
  String get specString => '$_jsonValue'.trim();

  /// The rule, when this specification is rule-based.
  PortCountRule? get rule => PortCountRule.fromJsonValue(specString);

  /// The fixed count, when this specification is a fixed number
  /// (JSON number or numeric string); null for rules.
  int? get fixedCount {
    final v = _jsonValue;
    if (v is num) return v.toInt();
    return _parseJavaInt(specString);
  }

  /// Whether this specification is well-formed for a port count
  /// capped at [max]: a known rule, or a fixed count in `0..max`.
  /// A fractional JSON number, a negative count (`-3` used to emit
  /// `g_inlets[-2]`), an over-maximum count, or free text is not.
  bool isValidFor(int max) {
    if (rule != null) return true;
    final v = _jsonValue;
    if (v is num && v != v.truncateToDouble()) return false;
    final count = fixedCount;
    return count != null && count >= 0 && count <= max;
  }

  /// Resolves the count for an instance with argument values
  /// [args], clamped to [max] for rule-based specifications:
  /// port of `ARClassInfoNative.getNumOfInlets` /
  /// `getNumOfOutlets`. A fixed count is not clamped, as in Java.
  int resolve(List<String> args, int max) {
    final v = _jsonValue;
    if (v is num) return v.toInt();
    final s = '$v';
    switch (s.trim()) {
      case 'first_arg':
        if (args.isEmpty) return 0;
        final n = _parseJavaInt(args[0]);
        if (n == null || n < 0) return 0;
        return n > max ? max : n;
      case 'first_arg_plus_one':
        if (args.isEmpty) return 0;
        final parsed = _parseJavaInt(args[0]);
        if (parsed == null) return 0;
        final n = parsed + 1;
        if (n < 1) return 0;
        return n > max ? max : n;
      case 'num_args':
        final n = args.length;
        return n > max ? max : n;
      case 'num_args_plus_one':
        final n = args.length + 1;
        return n > max ? max : n;
      default:
        // Fixed count written as a string; Java does not clamp it.
        return _parseJavaInt(s) ?? 0;
    }
  }

  static final _intRe = RegExp(r'^[+-]?\d+$');

  /// Java `Integer.parseInt`: no surrounding whitespace allowed.
  static int? _parseJavaInt(String s) =>
      _intRe.hasMatch(s) ? int.tryParse(s) : null;

  @override
  bool operator ==(Object other) =>
      other is PortCountSpec && other._jsonValue == _jsonValue;

  @override
  int get hashCode => _jsonValue.hashCode;

  @override
  String toString() => specString;
}

/// Information about one object class.
class ArClassInfo {
  /// Java `ARClassInfo.MAX_NUM_OF_INLETS` (inlet numbers 0..4).
  static const int maxNumOfInlets = 5;

  /// Java `ARClassInfo.MAX_NUM_OF_OUTLETS` (outlet numbers 0..7).
  static const int maxNumOfOutlets = 8;

  String className;

  /// Header / C++ file names (null for the built-in binary operators
  /// and for subpatches). For user-defined objects these are the bare
  /// file names from the `.aud` file; join them with the directory of
  /// [sourceFilePath] to get the paths Java's `getHeaderFilename()` /
  /// `getCppFilename()` return.
  String? headerFilename;
  String? cppFilename;
  String? funcNameInit;
  String? funcNameTrigger;
  String? structName;

  /// Inlet count specification. Use [numInletsFor] to resolve it
  /// for a concrete instance.
  PortCountSpec numOfInlets;

  /// Outlet count specification; same forms as [numOfInlets].
  /// Use [numOutletsFor] to resolve it.
  PortCountSpec numOfOutlets;

  /// `normal`, `requirePolling`, `requireLoadBang` or
  /// `requireScheduling` (empty for subpatches, where Java leaves it
  /// null).
  String behaviorType;

  bool alwaysIncludeInBuild;
  int minArgNum;
  int maxArgNum;
  bool onlyLeftmostInletIsHot;

  /// Per-argument acceptable type letters: `i` int, `f` float,
  /// `s` symbol, `S` string; a position may list several, e.g. `if`.
  List<String> argTypes;

  List<String> requiredSymbolIDs;

  /// True for a subpatch class (Java `ARClassInfoSubpatch`): a `.ard`
  /// file in the project directory used as an object. Its inlet /
  /// outlet counts come from the `inlet n` / `outlet n` objects in
  /// [subpatchProgram], arguments are not checked (0..8 of anything,
  /// for `$n` parameters), and it has no header/cpp/init/trigger.
  bool isSubpatch;

  /// True for a user-defined object (Java `ARClassInfoUserDefined`):
  /// defined by a `.aud` JSON file in the project directory, with the
  /// same fields as a native class; all behaviour delegates to that
  /// definition, which is what the fields of this object hold.
  bool isUserDefined;

  /// For subpatches: the loaded patch. Null otherwise (or until
  /// loaded).
  ArProgram? subpatchProgram;

  /// For subpatches: names of subpatch classes used inside
  /// [subpatchProgram] (Java `containedSubpatchNames`, used for
  /// circular-reference checking). Filled by [updateSubpatchInfo]
  /// when a database is supplied.
  Set<String> containedSubpatchNames;

  /// For subpatches and user-defined objects: path of the `.ard` /
  /// `.aud` file this class was loaded from.
  String? sourceFilePath;

  ArClassInfo({
    required this.className,
    this.headerFilename,
    this.cppFilename,
    this.funcNameInit,
    this.funcNameTrigger,
    this.structName,
    this.numOfInlets = const PortCountSpec.fixed(1),
    this.numOfOutlets = const PortCountSpec.fixed(1),
    this.behaviorType = 'normal',
    this.alwaysIncludeInBuild = false,
    this.minArgNum = 0,
    this.maxArgNum = 0,
    this.onlyLeftmostInletIsHot = true,
    List<String>? argTypes,
    List<String>? requiredSymbolIDs,
    this.isSubpatch = false,
    this.isUserDefined = false,
    this.subpatchProgram,
    Set<String>? containedSubpatchNames,
    this.sourceFilePath,
  })  : argTypes = argTypes ?? <String>[],
        requiredSymbolIDs = requiredSymbolIDs ?? <String>[],
        containedSubpatchNames = containedSubpatchNames ?? <String>{};

  /// Creates a subpatch class from its [program], computing the
  /// inlet/outlet counts the way `ARClassInfoSubpatch` does.
  factory ArClassInfo.subpatch({
    required String className,
    required ArProgram program,
    String? sourceFilePath,
    ArClassDatabase? db,
  }) {
    final info = ArClassInfo(
      className: className,
      numOfInlets: const PortCountSpec.fixed(0),
      numOfOutlets: const PortCountSpec.fixed(0),
      behaviorType: '',
      minArgNum: 0,
      maxArgNum: 8, // Java MAX_MAX_ARG_NUM
      onlyLeftmostInletIsHot: false,
      isSubpatch: true,
      sourceFilePath: sourceFilePath,
    );
    info.updateSubpatchInfo(program, db: db);
    return info;
  }

  /// Loads a subpatch class from a `.ard` file; the class name is the
  /// file name without its extension, as in Java.
  static Future<ArClassInfo> loadSubpatchFile(
    String path, {
    ArClassDatabase? db,
  }) async {
    final program = await ArProgram.loadFile(path);
    final base = path.split(RegExp(r'[/\\]')).last;
    final dot = base.lastIndexOf('.');
    final className = dot == -1 ? base : base.substring(0, dot);
    return ArClassInfo.subpatch(
      className: className,
      program: program,
      sourceFilePath: path,
      db: db,
    );
  }

  /// Loads a user-defined object definition (`.aud`, a single JSON
  /// object in the native format), as
  /// `ARClassInfoUserDefined.loadUserObjectDefinitionFile` does.
  static Future<ArClassInfo> loadUserDefinedFile(String path) async {
    final ArClassInfo info;
    try {
      info = ArClassInfo.fromJsonString(await File(path).readAsString());
    } catch (e) {
      throw wrapFileError(
        e,
        what: 'user-defined object file',
        path: path,
      );
    }
    // A .aud file must at least name its class: an empty
    // className used to register under the empty key (audit M6).
    // Other missing fields keep loading with defaults (the UDO
    // wizard fills them in); completeness is enforced at
    // generation, where a missing init/trigger function would
    // otherwise emit broken C++.
    if (info.className.isEmpty) {
      throw wrapFileError(
        const FormatException(
            'field "className" must be a non-empty object name'),
        what: 'user-defined object file',
        path: path,
      );
    }
    info.isUserDefined = true;
    info.sourceFilePath = path;
    return info;
  }

  /// Parses one class-info JSON object (the `.aud` form).
  static ArClassInfo fromJsonString(String text) =>
      ArClassInfo.fromJson(asJsonObject(jsonDecode(stripUtf8Bom(text))));

  /// Binary-operator class names whose init/trigger functions are
  /// legitimately null in the database: generation rewrites them
  /// to the native `bop` class before emission.
  static const Set<String> operatorClassNames = {
    '==',
    '!=',
    '<',
    '<=',
    '>',
    '>=',
    '&&',
    '||',
    '+',
    '-',
    '*',
    '/',
    '%',
    // Bitwise operators (AI-generated addition, 2027-01-02).
    '&',
    '|',
    '^',
    '<<',
    '>>',
  };

  static const Set<String> behaviorTypes = {
    'normal',
    'requirePolling',
    'requireLoadBang',
    'requireScheduling',
  };

  static final RegExp _cIdentifierRe = RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$');
  static final RegExp _symbolRe = RegExp(r'^[\p{L}\p{Nd}_]+$', unicode: true);

  /// Whether [name] can be emitted as a C++ identifier (init /
  /// trigger function and struct names). Non-ASCII identifiers are
  /// rejected: Arduino toolchains are not guaranteed to accept
  /// them (audit S4).
  static bool isCIdentifier(String? name) =>
      name != null && _cIdentifierRe.hasMatch(name);

  /// Whether [symbol] can become a symbol ID: a symbol token, or
  /// one of the operator spellings `convertToSymID` maps
  /// (`==`, `&&`, ...). `invalid_symbol` (any case) is excluded:
  /// ID_INVALID_SYMBOL is the framework's -1 sentinel, already
  /// emitted in ArdestanIDs.h.
  static bool isValidSymbolId(String symbol) =>
      symbol.toLowerCase() != 'invalid_symbol' &&
      (_symbolRe.hasMatch(symbol) ||
          const {
            '==', '!=', '<', '<=', '>', '>=', '&&', '||',
            '&', '|', '^', '<<', '>>', // bitwise (2027-01-02)
          }
              .contains(symbol));

  factory ArClassInfo.fromJson(JsonObject json) {
    String? optional(String key) {
      final v = jsonStringOrNull(json, key)?.trim();
      return (v == null || v.isEmpty) ? null : v;
    }

    final info = ArClassInfo(
      className: jsonString(json, 'className'),
      headerFilename: optional('headerFilename'),
      cppFilename: optional('cppFilename'),
      funcNameInit: optional('funcNameInit'),
      funcNameTrigger: optional('funcNameTrigger'),
      structName: optional('structName'),
      // Dual-read: numeric string (old Java) or number (canonical).
      numOfInlets: PortCountSpec.parse(json['numOfInlets']),
      numOfOutlets: PortCountSpec.parse(json['numOfOutlets']),
      behaviorType: jsonString(json, 'behaviorType'),
      alwaysIncludeInBuild: jsonBool(json, 'alwaysIncludeInBuild'),
      minArgNum: jsonInt(json, 'minArgNum'),
      maxArgNum: jsonInt(json, 'maxArgNum'),
      // Old-key compatibility, centralized here in the model
      // layer: accept the pre-2026-12-30 misspelled key in
      // existing DefaultClassDatabase.json / .aud files; toJson
      // writes only the corrected key. The corrected key wins
      // when both are present.
      onlyLeftmostInletIsHot: jsonBool(
        json,
        'onlyLeftmostInletIsHot',
        jsonBool(json, 'onlyLeftMostInletIsHot'),
      ),
      argTypes: jsonStringList(json, 'argTypes'),
      requiredSymbolIDs: jsonStringList(json, 'requiredSymbolIDs'),
    );
    info.validateDefinition();
    return info;
  }

  /// Validates this class definition, throwing a [FormatException]
  /// naming the offending field. Called on load (`fromJson`, so a
  /// malformed `.aud` / class database is a file-format error
  /// instead of uncompilable C++ at build time: null init/trigger
  /// functions, negative port counts, free-text symbol IDs, an
  /// empty class name -- audit M6) and again at generation for
  /// programmatically constructed definitions.
  ///
  /// With [requireComplete] false (plain `fromJson`, where missing
  /// fields take defaults as they always have -- a partial `.aud`
  /// still loads so the UDO wizard can complete it) only fields
  /// that are present are checked for sanity. Generation requires
  /// a complete definition: a known [behaviorType] and, except
  /// for the binary operators (rewritten to `bop`), init/trigger
  /// function names.
  void validateDefinition({bool requireComplete = false}) {
    FormatException bad(String field, String problem) =>
        FormatException('class "$className": field "$field" $problem');
    if ((requireComplete && className.isEmpty) ||
        className.contains(RegExp(r'\s')) ||
        className.codeUnits.any((u) => u < 0x20 || u == 0x7f)) {
      throw FormatException('field "className" must be a non-empty object name '
          'without whitespace: "$className"');
    }
    // A subpatch has no native definition to validate: no
    // header/cpp/init/trigger, behaviour type empty, port counts
    // derived from its inlet/outlet objects.
    if (isSubpatch) return;
    if (behaviorType.isNotEmpty && !behaviorTypes.contains(behaviorType)) {
      throw bad('behaviorType',
          'must be one of ${behaviorTypes.join(', ')}: "$behaviorType"');
    }
    if (requireComplete && behaviorType.isEmpty) {
      throw bad('behaviorType',
          'must be one of ${behaviorTypes.join(', ')}: "$behaviorType"');
    }
    final isOperator = operatorClassNames.contains(className);
    if (!isOperator && requireComplete) {
      if (!isCIdentifier(funcNameInit)) {
        throw bad(
            'funcNameInit', 'must be a C++ function name: "$funcNameInit"');
      }
      if (!isCIdentifier(funcNameTrigger)) {
        throw bad('funcNameTrigger',
            'must be a C++ function name: "$funcNameTrigger"');
      }
    } else {
      // Present-but-malformed function names are always rejected;
      // missing ones only when a complete definition is required
      // (handled above).
      for (final (field, value) in [
        ('funcNameInit', funcNameInit),
        ('funcNameTrigger', funcNameTrigger),
      ]) {
        if (value != null && !isCIdentifier(value)) {
          throw bad(field, 'must be a C++ function name: "$value"');
        }
      }
    }
    if (structName != null && !isCIdentifier(structName)) {
      throw bad('structName', 'must be a C++ struct name: "$structName"');
    }
    for (final (field, value) in [
      ('headerFilename', headerFilename),
      ('cppFilename', cppFilename),
    ]) {
      if (value != null &&
          (value.trim().isEmpty ||
              value.codeUnits.any((u) => u < 0x20 || u == 0x7f))) {
        throw bad(field, 'must be a plain file name: "$value"');
      }
    }
    if (!numOfInlets.isValidFor(maxNumOfInlets)) {
      throw bad(
          'numOfInlets',
          'must be a count in 0..$maxNumOfInlets or a rule: '
              '"${numOfInlets.specString}"');
    }
    if (!numOfOutlets.isValidFor(maxNumOfOutlets)) {
      throw bad(
          'numOfOutlets',
          'must be a count in 0..$maxNumOfOutlets or a rule: '
              '"${numOfOutlets.specString}"');
    }
    if (minArgNum < 0 || maxArgNum < minArgNum || maxArgNum > 255) {
      throw bad('minArgNum/maxArgNum',
          'must satisfy 0 <= min <= max <= 255: $minArgNum/$maxArgNum');
    }
    for (var i = 0; i < argTypes.length; i++) {
      final letters = argTypes[i];
      if (letters.isEmpty ||
          !letters.split('').every((c) => 'ifsS'.contains(c))) {
        throw bad(
            'argTypes', 'entry #$i must use only i/f/s/S letters: "$letters"');
      }
    }
    for (final symbol in requiredSymbolIDs) {
      if (!isValidSymbolId(symbol.trim())) {
        throw bad(
            'requiredSymbolIDs', 'must contain symbol names only: "$symbol"');
      }
    }
  }

  /// Canonical key order (`DefaultClassDatabase.json` order,
  /// `className` first) with explicit nulls -- the same bytes the
  /// Java writer produces (audit C1/C2).
  JsonObject toJson() => <String, Object?>{
        'className': className,
        'headerFilename': headerFilename,
        'cppFilename': cppFilename,
        'funcNameInit': funcNameInit,
        'funcNameTrigger': funcNameTrigger,
        'structName': structName,
        'numOfInlets': numOfInlets.jsonValue,
        'numOfOutlets': numOfOutlets.jsonValue,
        'behaviorType': behaviorType,
        'alwaysIncludeInBuild': alwaysIncludeInBuild,
        'minArgNum': minArgNum,
        'maxArgNum': maxArgNum,
        'onlyLeftmostInletIsHot': onlyLeftmostInletIsHot,
        'argTypes': argTypes,
        'requiredSymbolIDs': requiredSymbolIDs,
      };

  bool get requirePolling => behaviorType == 'requirePolling';
  bool get requireLoadBang => behaviorType == 'requireLoadBang';
  bool get requireScheduling => behaviorType == 'requireScheduling';
  bool get isNormal => behaviorType == 'normal';

  /// `numOfInlets` as a string, as Java's `getNumOfInletsString()`.
  String get numOfInletsString => numOfInlets.specString;

  /// `numOfOutlets` as a string, as Java's `getNumOfOutletsString()`.
  String get numOfOutletsString => numOfOutlets.specString;

  String? get headerFilenameWithoutPath => _basename(headerFilename);
  String? get cppFilenameWithoutPath => _basename(cppFilename);

  static String? _basename(String? path) => path?.split(RegExp(r'[/\\]')).last;

  /// Resolves the inlet count for an instance with argument values
  /// [args]: port of `ARClassInfoNative.getNumOfInlets`.
  int numInletsFor(List<String> args) =>
      numOfInlets.resolve(args, maxNumOfInlets);

  /// Resolves the outlet count; port of
  /// `ARClassInfoNative.getNumOfOutlets`.
  int numOutletsFor(List<String> args) =>
      numOfOutlets.resolve(args, maxNumOfOutlets);

  /// The argument-type letters actually checked against.
  ///
  /// One bundled database entry declares fewer [argTypes] than
  /// [maxArgNum] (`trigger`: 7 entries for 8 arguments), so the
  /// last position used to be unchecked (audit M2). `trigger`
  /// accepts anything in every position, so its entry is
  /// completed with `ifsS`. For any other class a missing entry
  /// makes the argument invalid (see [checkArguments]) instead
  /// of "anything goes". (`pin_mode` declares both positions,
  /// `i` for the pin and `s` for the optional initial mode
  /// symbol -- `pin_mode 13 output` -- which
  /// init_func_pin_mode applies at startup.)
  List<String> get _effectiveArgTypes {
    if (!isUserDefined && !isSubpatch) {
      if (className == 'trigger' && argTypes.length == 7) {
        return [...argTypes, 'ifsS'];
      }
    }
    return argTypes;
  }

  /// Semantic range of the first argument for the native classes
  /// whose runtime field or meaning is narrower than int32
  /// (audit M2/M4), as `(min, max, what)`. Null for other
  /// classes, user-defined objects and subpatches (a UDO that
  /// happens to be named `gate` defines its own meaning), and
  /// for a `$n` parameter (checked after substitution).
  (int, int, String)? get _firstArgRange {
    if (isUserDefined || isSubpatch) return null;
    return switch (className) {
      // ARObjGate.num_outlets is int8_t and the box has at most
      // maxNumOfOutlets outlets; gate 99 used to clamp the
      // display to 8 while the init argument stayed 99 (and
      // gate 200 would truncate in the int8_t field). gate 0 is
      // representable and truthful -- a gate with no outlets,
      // which never routes -- so it is allowed.
      'gate' => (0, maxNumOfOutlets, 'number of outlets'),
      'inlet' => (0, maxNumOfInlets - 1, 'inlet number'),
      'outlet' => (0, maxNumOfOutlets - 1, 'outlet number'),
      // metro/delay deliberately have no range here:
      // init_func_metro treats a non-positive period as the
      // 1000 ms default and init_func_delay treats a negative
      // time as 0, both defined framework behaviour that Java
      // patches rely on -- in particular a missing subpatch
      // argument substitutes 0 (`metro $0` with no argument),
      // which must keep building as the default period.
      _ => null,
    };
  }

  /// Pin-argument positions of the native pin objects: a symbol
  /// there must be a pin name, D0-D69 or A0-A15 (case-insensitive,
  /// resolved in ArdestanPin.h), not an arbitrary symbol that
  /// would silently mean "no pin". Integers keep their historic
  /// behaviour (out-of-range values are inert at runtime), and a
  /// `$n` parameter is checked after substitution.
  static const Map<String, List<int>> _pinArgPositions = {
    'ain': [0],
    'din': [0],
    'din_change': [0],
    'dout': [0],
    'aout': [0],
    'pin_mode': [0],
    'servo': [0],
    'tone': [0],
    'uln2003': [0, 1, 2, 3],
    'shift595': [0, 1, 2],
  };

  static final RegExp _pinNameRe = RegExp(r'^([DA])(0|[1-9][0-9]*)$');

  static bool isPinName(String value) {
    final m = _pinNameRe.firstMatch(value.toUpperCase());
    if (m == null) return false;
    final n = int.parse(m.group(2)!);
    return m.group(1) == 'D' ? n <= 69 : n <= 15;
  }

  String? _semanticError(List<String> args) {
    if (!isUserDefined && !isSubpatch) {
      for (final i in _pinArgPositions[className] ?? const <int>[]) {
        if (i < args.length &&
            argTypeOf(args[i]) == 'SYM_ID' &&
            !isPinName(args[i])) {
          return 'Argument #$i (pin) must be a pin number or a '
              'pin name D0-D69 / A0-A15, not ${args[i]}.';
        }
      }
    }
    // pin_mode's optional second argument is the initial mode;
    // init_func_pin_mode only honours these three symbols, so
    // anything else (a typo such as `outpu`) is an error here
    // rather than a silent no-op at startup. Case variants map
    // to the same symbol ID (ID_OUTPUT etc.), so they pass.
    // A $n parameter is checked after substitution.
    if (!isUserDefined &&
        !isSubpatch &&
        className == 'pin_mode' &&
        args.length > 1 &&
        argTypeOf(args[1]) == 'SYM_ID' &&
        !const {'input', 'input_pullup', 'output'}
            .contains(args[1].toLowerCase())) {
      return 'Argument #1 (pin mode) must be input, '
          'input_pullup, or output, not ${args[1]}.';
    }
    final range = _firstArgRange;
    if (range == null || args.isEmpty) return null;
    if (argTypeOf(args.first) != 'INT') return null;
    final value = int.tryParse(args.first);
    if (value == null) return null; // range-checked elsewhere
    final (min, max, what) = range;
    if (value < min || value > max) {
      return 'Argument #0 ($what) must be between $min and $max, '
          'not $value.';
    }
    return null;
  }

  /// Port of `ARClassInfoNative.checkArguments`, plus the checks
  /// Java lacked (audit M2): every argument must classify and fit
  /// the framework's value union (`int32_t` / `float`), positions
  /// beyond [argTypes] are invalid rather than unchecked (the
  /// bundled `trigger` entry is completed by
  /// [_effectiveArgTypes]), a subpatch's argument count is capped
  /// at [maxArgNum] (8, for `$n` parameters) instead of accepting
  /// any count, and the semantic first-argument ranges of
  /// `gate`/`inlet`/`outlet` are enforced.
  bool checkArguments(List<String> args) {
    if (args.length < minArgNum || args.length > maxArgNum) return false;
    if (isSubpatch) {
      return args.every(_representable);
    }
    final types = _effectiveArgTypes;
    for (var i = 0; i < args.length; i++) {
      if (!_representable(args[i])) return false;
      if (i >= types.length || !_acceptable(args[i], types[i])) {
        return false;
      }
    }
    return _semanticError(args) == null;
  }

  /// Whether [value] can be emitted into the generated sketch at
  /// all: a well-formed string, an int32-range INT, a float32-range
  /// FLOAT, a symbol, or a `$n` parameter (checked after subpatch
  /// substitution, at generation time).
  static bool _representable(String value) {
    if (value.startsWith('"')) return isStringArgument(value);
    switch (argTypeOf(value)) {
      case 'INT':
        return isInt32Argument(value);
      case 'FLOAT':
        return isFloat32Argument(value);
      case 'SYM_ID':
      case 'Parameter':
        return true;
      default:
        return false;
    }
  }

  /// Port of `ARClassInfoNative.getErrorStrings`: a human-readable
  /// reason [args] are invalid, or null when they are acceptable.
  /// Argument numbers in the messages are 0-based, as in Java.
  String? errorFor(List<String> args) {
    if (args.length < minArgNum || args.length > maxArgNum) {
      if (minArgNum == maxArgNum) {
        return 'The number of arguments must be $minArgNum.';
      }
      return 'The number of arguments must be between '
          '$minArgNum and $maxArgNum.';
    }
    final types = _effectiveArgTypes;
    for (var i = 0; i < args.length; i++) {
      final v = args[i];
      if (v.startsWith('"') && !isStringArgument(v)) {
        return 'The type of argument #$i is not valid. '
            'An unterminated string literal was found.';
      }
      final type = argTypeOf(v);
      if (type == 'INVALID') {
        return 'The type of argument #$i is not valid. '
            'Use int, float, symbol, or string.';
      }
      if (type == 'INT' && !isInt32Argument(v)) {
        return 'Argument #$i is out of range. '
            'Use an integer between -2147483648 and 2147483647.';
      }
      if (type == 'FLOAT' && !isFloat32Argument(v)) {
        return 'Argument #$i is out of range for a float.';
      }
      if (isSubpatch) continue;
      if (i >= types.length) {
        return 'The class definition of "$className" gives no type '
            'for argument #$i.';
      }
      if (!_acceptable(v, types[i])) {
        // Digit-leading symbols (0x10, 123abc, full-width digits)
        // classify as SYM_ID as in Java; say so plainly instead
        // of a bare type mismatch (audit L1).
        if (type == 'SYM_ID' &&
            v.isNotEmpty &&
            RegExp(r'^[\p{Nd}]', unicode: true).hasMatch(v)) {
          return 'Argument #$i ("$v") looks like a number but is '
              'not a plain decimal int or float, so it is treated '
              'as a symbol. Use a decimal number such as 1000 or '
              '1.5.';
        }
        return '$type is not valid for argument #$i.';
      }
    }
    return _semanticError(args);
  }

  /// Whether one argument value is acceptable where [typeLetters]
  /// (e.g. `if`) is expected. An int is acceptable for a float
  /// position; `$n` parameters are always acceptable (type checking
  /// is postponed to compile time, as in Java).
  static bool _acceptable(String value, String typeLetters) {
    if (value.startsWith('"')) {
      return isStringArgument(value) && typeLetters.contains('S');
    }
    switch (argTypeOf(value)) {
      case 'INT':
        return typeLetters.contains('i') || typeLetters.contains('f');
      case 'FLOAT':
        return typeLetters.contains('f');
      case 'SYM_ID':
        return typeLetters.contains('s');
      case 'Parameter':
        return true;
      default:
        return false;
    }
  }

  /// Recomputes a subpatch's inlet/outlet counts and contained
  /// subpatch names from [program]: the count is `max(n) + 1`
  /// over the valid, in-range `inlet n` / `outlet n` objects
  /// inside (see [ioletNumberOf], shared with expansion so the
  /// counts always match what will be wired -- audit M4), or 0
  /// when there are none. [db] is needed to tell which contained
  /// classes are themselves subpatches; without it
  /// [containedSubpatchNames] is left unchanged.
  void updateSubpatchInfo(ArProgram program, {ArClassDatabase? db}) {
    subpatchProgram = program;
    var maxInletNo = -1;
    var maxOutletNo = -1;
    for (final i in program.instances) {
      final no = ioletNumberOf(i.className, i.valid, i.argValues);
      if (no == null) continue;
      if (i.className.trim() == 'inlet') {
        if (no > maxInletNo) maxInletNo = no;
      } else {
        if (no > maxOutletNo) maxOutletNo = no;
      }
    }
    numOfInlets = PortCountSpec.fixed(maxInletNo + 1);
    numOfOutlets = PortCountSpec.fixed(maxOutletNo + 1);

    if (db != null) {
      containedSubpatchNames = <String>{
        for (final i in program.instances)
          if (i.valid && (db[i.className]?.isSubpatch ?? false)) i.className,
      };
    }
  }

  @override
  String toString() => 'ArClassInfo($className)';
}

/// The inlet/outlet number of an `inlet n` / `outlet n` object,
/// or null when [className] is neither, the box is invalid, the
/// first argument is not an INT (recomputed from its value, not
/// the stored type string, which a hand-edited file can get
/// wrong), or the number is out of range (inlets 0..4, outlets
/// 0..7). This is the one extraction shared by subpatch
/// inlet/outlet counting (`updateSubpatchInfo`) and subpatch
/// expansion wiring, which used to disagree (audit M4): a
/// type-mismatched `inlet 0` counted as 0 inlets but was still
/// wired, an invalid `inlet 0` counted but was dropped later so
/// the parent cord vanished, and `outlet 99` yielded 100 outlets.
int? ioletNumberOf(String className, bool valid, List<String> argValues) {
  final name = className.trim();
  if (name != 'inlet' && name != 'outlet') return null;
  if (!valid || argValues.isEmpty) return null;
  if (argTypeOf(argValues.first) != 'INT') return null;
  final no = int.tryParse(argValues.first);
  if (no == null) return null;
  final max = name == 'inlet'
      ? ArClassInfo.maxNumOfInlets - 1
      : ArClassInfo.maxNumOfOutlets - 1;
  return (no >= 0 && no <= max) ? no : null;
}

/// The set of known object classes: `ARClassDatabase` without the
/// singleton / file-watching thread (callers own the instance and
/// reload subpatches / user-defined objects themselves, adding them
/// with [addClass]).
class ArClassDatabase {
  /// Classes by name, in load order.
  final Map<String, ArClassInfo> classes;

  ArClassDatabase([Map<String, ArClassInfo>? classes])
      : classes = classes ?? <String, ArClassInfo>{};

  ArClassInfo? operator [](String className) => classes[className];

  bool contains(String className) => classes.containsKey(className);

  int get length => classes.length;

  /// All class names, sorted (the Java database is a `TreeMap`).
  List<String> get classNames => classes.keys.toList()..sort();

  /// Registers [info], replacing any class of the same name.
  /// Replacement is deliberate here (audit M6): the caller owns
  /// the registry and re-registers project subpatches/UDOs on
  /// every refresh, and a project class may shadow a built-in
  /// name. Duplicate entries inside one database *file* are a
  /// different matter and are rejected by [fromJsonString].
  void addClass(ArClassInfo info) {
    classes[info.className] = info;
  }

  void removeClass(String className) {
    classes.remove(className);
  }

  /// Parses `DefaultClassDatabase.json` content: a JSON array of
  /// class info objects. A single JSON object is also accepted
  /// (the `.aud` form).
  static ArClassDatabase fromJsonString(String text) {
    final decoded = jsonDecode(stripUtf8Bom(text));
    final db = ArClassDatabase();
    if (decoded is List) {
      for (final e in decoded) {
        final info = ArClassInfo.fromJson(asJsonObject(e));
        if (db.contains(info.className)) {
          throw FormatException(
              'duplicate class "${info.className}" in class database');
        }
        db.addClass(info);
      }
    } else if (decoded is Map) {
      db.addClass(ArClassInfo.fromJson(asJsonObject(decoded)));
    } else {
      throw const FormatException(
          'class database JSON must be an array of class info objects');
    }
    return db;
  }

  static Future<ArClassDatabase> loadFile(String path) async {
    try {
      return fromJsonString(await File(path).readAsString());
    } catch (e) {
      throw wrapFileError(e, what: 'class database', path: path);
    }
  }

  /// Loads the bundled `DefaultClassDatabase.json`.
  ///
  /// Search order for `assets/classinfo/DefaultClassDatabase.json`:
  /// under [assetsDir] if given (both `<assetsDir>/classinfo/...`
  /// and `<assetsDir>/assets/classinfo/...`), then relative to
  /// the running script and the executable, and only lastly the
  /// current directory, walking up a few parent directories from
  /// each (so it works from the package root, from `bin/`, and
  /// from a compiled binary placed in or near the package). The
  /// current directory is last so running inside an unrelated
  /// project that happens to contain that path does not silently
  /// load a stranger's database (audit S6). Throws a
  /// [FileSystemException] listing the locations tried when the
  /// file is not found.
  static Future<ArClassDatabase> loadDefault({String? assetsDir}) async {
    const rel = 'assets/classinfo/DefaultClassDatabase.json';
    final candidates = <String>[];

    void add(String path) {
      final normalized = File(path).absolute.path;
      if (!candidates.contains(normalized)) candidates.add(normalized);
    }

    if (assetsDir != null) {
      add('$assetsDir/classinfo/DefaultClassDatabase.json');
      add('$assetsDir/$rel');
    }
    final roots = <String>[
      File.fromUri(Platform.script).parent.path,
      File(Platform.resolvedExecutable).parent.path,
      Directory.current.path,
    ];
    for (final root in roots) {
      var dir = Directory(root).absolute;
      for (var depth = 0; depth < 5; depth++) {
        add('${dir.path}/$rel');
        final parent = dir.parent;
        if (parent.path == dir.path) break;
        dir = parent;
      }
    }

    for (final path in candidates) {
      if (await File(path).exists()) return loadFile(path);
    }
    throw FileSystemException(
      'DefaultClassDatabase.json not found; tried:\n'
      '${candidates.join('\n')}',
      rel,
    );
  }
}

/// Validates [program] against [db] and returns one human-readable
/// problem per line (empty when the patch is clean). Used by the
/// CLI `validate` command, which used to report OK for duplicate
/// or out-of-range cords and ignore the stored `valid` flag
/// (audit L3).
///
/// Checks: duplicate instance names; unknown classes (note the
/// CLI only loads the default database, so project subpatch/UDO
/// classes report as unknown there); invalid boxes (stored
/// `valid` false, or arguments failing [ArClassInfo.checkArguments]);
/// connections referencing missing instances, duplicate cords,
/// cords to/from invalid or unknown objects, and port numbers
/// outside the endpoint's inlet/outlet counts; and the framework
/// size limits (1024 connections, 63 cords from one object).
List<String> validateProgram(ArProgram program, ArClassDatabase db) {
  final problems = <String>[];
  final byName = <String, ArInstance>{};
  for (final i in program.instances) {
    if (i.instanceName.isEmpty) {
      problems.add('${i.className}: empty instance name');
    }
    if (byName.containsKey(i.instanceName)) {
      problems.add('${i.instanceName}: duplicate instance name');
    } else {
      byName[i.instanceName] = i;
    }
    final info = db[i.className];
    if (info == null) {
      problems.add('${i.instanceName}: unknown class "${i.className}"');
    } else if (!info.checkArguments(i.argValues)) {
      problems.add('${i.instanceName}: invalid arguments for '
          '${i.className}: ${info.errorFor(i.argValues) ?? ''}');
    } else if (!i.valid) {
      problems.add('${i.instanceName}: marked invalid in the patch '
          '("${i.boxText}")');
    }
  }
  if (program.connections.length > 1024) {
    problems.add('too many connections: ${program.connections.length} '
        '(framework maximum 1024)');
  }
  final seen = <(String, int, String, int)>{};
  final cordsPerObject = <String, int>{};
  for (final c in program.connections) {
    final label = '${c.src}:${c.outletNo} -> ${c.dest}:${c.inletNo}';
    if (!seen.add((c.src, c.outletNo, c.dest, c.inletNo))) {
      problems.add('duplicate connection: $label');
      continue;
    }
    final src = byName[c.src];
    final dst = byName[c.dest];
    if (src == null || dst == null) {
      problems.add('connection references missing instance: $label');
      continue;
    }
    final cords = (cordsPerObject[c.src] ?? 0) + 1;
    cordsPerObject[c.src] = cords;
    if (cords == 64) {
      problems.add('${c.src}: more than 63 outgoing cords '
          '(framework maximum)');
    }
    for (final (instance, isSrc) in [(src, true), (dst, false)]) {
      final info = db[instance.className];
      if (!instance.valid || info == null) {
        problems.add('connection $label involves '
            '${instance.valid ? 'unknown' : 'invalid'} object '
            '"${instance.instanceName}" (${instance.className})');
        continue;
      }
      final count = isSrc
          ? info.numOutletsFor(instance.argValues)
          : info.numInletsFor(instance.argValues);
      final port = isSrc ? c.outletNo : c.inletNo;
      if (port < 0 || port >= count) {
        problems.add('connection out of range: $label, but '
            '"${instance.instanceName}" (${instance.className}) has '
            '$count ${isSrc ? 'outlet' : 'inlet'}(s)');
      }
    }
  }
  return problems;
}
