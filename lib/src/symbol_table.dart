/// Symbol/argument encoding and ID assignment for sketch generation.
///
/// [ArgType], [ArBinOpID] and [InstanceNameGenerator] are the Java
/// `org.ardestan.generator` helpers. [SymbolTableBuilder] is the
/// `ArduinoSourceCodeGenerator.buildModel` stage of the pipeline
/// documented in `generator.dart`: operator rewrite, required-symbol
/// collection, and object-id assignment grouped by behaviour (the
/// generated `setup()`/`loop()` trigger those id ranges by index).
/// The model types ([LiveInstance], [LiveConnection], [LiveModel],
/// [GeneratorModel]) and the path helpers at the bottom are internal
/// to `lib/src`; `generator.dart` re-exports only the three helper
/// classes above.
library;

import 'dart:io';

import 'class_database.dart';
import 'errors.dart';
import 'model.dart' as model;

/// Port of `ArgType` (argument classification and C encoding helpers).
class ArgType {
  ArgType._();

  static const String inletObjectClassName = 'inlet';
  static const String outletObjectClassName = 'outlet';
  static const String binaryOperatorObjectClassName = 'bop';

  static const String strInvalid = 'INVALID';
  static const String strUnterminatedStringLiteral =
      'UNTERMINATED_STRING_LITERAL';
  static const String strInt = 'INT';
  static const String strFloat = 'FLOAT';
  static const String strSymId = 'SYM_ID';
  static const String strString = 'STRING';
  static const String strParameter = 'Parameter';

  static const int invalidUnterminatedStringLiteral = -2;
  static const int invalid = -1;
  static const int intType = 0;
  static const int floatType = 1;
  static const int symIdType = 2;
  static const int stringType = 3;
  static const int parameterType = 4;

  /// Port of `ArgType.getArgumentType`.
  static int getArgumentType(String argumentValue) {
    // Empty is INVALID (as in Java and [getArgumentTypeString]);
    // it used to fall through to isSymbolArgument, whose loop is
    // vacuously true for '', and classify as SYM_ID.
    if (argumentValue.isEmpty) return invalid;
    if (argumentValue.startsWith('"')) {
      if (isStringArgument(argumentValue)) {
        return stringType;
      }
      return invalidUnterminatedStringLiteral;
    }
    if (isIntArgument(argumentValue)) return intType;
    if (isFloatArgument(argumentValue)) return floatType;
    if (isSymbolArgument(argumentValue)) return symIdType;
    if (isParameterArgument(argumentValue)) return parameterType;
    return invalid;
  }

  /// Whether [argumentValue] is a well-formed string argument.
  /// Delegates to `model.dart`'s `isStringArgument`, which agrees
  /// with the box-text tokeniser; Java's version rejected every
  /// backslash yet let an unescaped inner quote through to code
  /// generation (see the model function for details).
  static bool isStringArgument(String argumentValue) =>
      model.isStringArgument(argumentValue);

  /// Port of `ArgType.isParameterArgument` (`$` followed by digits).
  static bool isParameterArgument(String argumentValue) {
    if (argumentValue.isEmpty || argumentValue[0] != r'$') return false;
    if (argumentValue.length < 2) return false;
    for (var i = 1; i < argumentValue.length; i++) {
      if (!_isDigit(argumentValue[i])) return false;
    }
    return true;
  }

  /// Port of `ArgType.isIntArgument`.
  static bool isIntArgument(String argumentValue) {
    if (argumentValue.isEmpty) return false;
    var i = 0;
    if (argumentValue[0] == '-') i++;
    var numFound = false;
    for (; i < argumentValue.length; i++) {
      if (!_isDigit(argumentValue[i])) return false;
      numFound = true;
    }
    return numFound;
  }

  /// Port of `ArgType.isFloatArgument`: decimal float, optionally
  /// with an exponent (`1e20`); a plain integer is INT, checked
  /// first by callers, as in Java.
  static final _floatRe = RegExp(r'^-?(\d+\.\d*|\.\d+|\d+)([eE][+-]?\d+)?$');

  static bool isFloatArgument(String argumentValue) =>
      _floatRe.hasMatch(argumentValue) &&
      (argumentValue.contains('.') ||
          argumentValue.contains('e') ||
          argumentValue.contains('E'));

  /// Port of `ArgType.isSymbolArgument` (letters, digits, underscore;
  /// Java `Character.isAlphabetic` also admits non-ASCII letters).
  static bool isSymbolArgument(String argumentValue) {
    if (argumentValue.isEmpty) return false;
    for (var i = 0; i < argumentValue.length; i++) {
      final c = argumentValue[i];
      if (!_isAlphabetic(c) && !_isDigit(c) && c != '_') return false;
    }
    return true;
  }

  /// Port of `ArgType.getArgumentTypeString`.
  static String getArgumentTypeString(String argumentValue) {
    // Java throws StringIndexOutOfBoundsException on an empty argument;
    // model.dart's argTypeOf returns INVALID, and so does this port.
    if (argumentValue.isEmpty) return strInvalid;
    if (argumentValue.startsWith('"')) return strString;
    if (isIntArgument(argumentValue)) return strInt;
    if (isFloatArgument(argumentValue)) return strFloat;
    if (isSymbolArgument(argumentValue)) return strSymId;
    if (isParameterArgument(argumentValue)) return strParameter;
    return strInvalid;
  }

  /// Port of `ArgType.convertToSymID`: `start` -> `ID_START`, `==` ->
  /// `ID_EQ`, etc.
  ///
  /// Symbols are case-insensitive (Java upper-cases them; the
  /// bundled classes rely on it, e.g. `ain A1` must match the
  /// required symbol `a1`). Two different spellings of one symbol
  /// in a single patch (`Foo` and `foo`) are therefore a build
  /// error rather than silently one symbol (audit M1, checked in
  /// [SymbolTableBuilder]).
  ///
  /// A symbol containing non-ASCII characters (Japanese, full-width
  /// digits) is encoded as plain ASCII (`日本語` ->
  /// `ID__u65e5__u672c__u8a9e_`): host g++ accepts Unicode
  /// identifiers, but avr-gcc / ESP32 gcc acceptance is not
  /// guaranteed (audit S4). The encoding cannot collide with a
  /// plain symbol's ID (it contains a lower-case `u`, plain IDs
  /// are upper-case) and is injective apart from the documented
  /// case-insensitivity. ASCII symbols are emitted exactly as
  /// before.
  static String convertToSymID(String s) {
    s = s.trim();
    switch (s) {
      case '==':
        return 'ID_EQ';
      case '!=':
        return 'ID_NEQ';
      case '<':
        return 'ID_LT';
      case '<=':
        return 'ID_LTEQ';
      case '>':
        return 'ID_GT';
      case '>=':
        return 'ID_GTEQ';
      case '&&':
        return 'ID_LAND';
      case '||':
        return 'ID_LOR';
      // Bitwise operators (AI-generated addition, 2027-01-02).
      case '&':
        return 'ID_BAND';
      case '|':
        return 'ID_BOR';
      case '^':
        return 'ID_BXOR';
      case '<<':
        return 'ID_SHL';
      case '>>':
        return 'ID_SHR';
    }
    if (RegExp(r'^[A-Za-z0-9_]+$').hasMatch(s)) {
      return 'ID_${s.toUpperCase()}';
    }
    final out = StringBuffer('ID_');
    for (final rune in s.runes) {
      if ((rune >= 0x41 && rune <= 0x5A) ||
          (rune >= 0x61 && rune <= 0x7A) ||
          (rune >= 0x30 && rune <= 0x39)) {
        out.write(String.fromCharCode(rune).toUpperCase());
      } else if (rune == 0x5F) {
        out.write('__');
      } else {
        out.write('_u${rune.toRadixString(16)}_');
      }
    }
    return out.toString();
  }

  /// Port of `ArgType.convertToARValueAssignment`, except that
  /// numeric literals are no longer interpolated raw: an INT is
  /// normalised through its decimal value (raw `010` would be C++
  /// octal for 8, `08` a compile error) and range-checked against
  /// `int32_t`, and a FLOAT is range-checked against `float`.
  /// Out-of-range values throw [ArdestanPatchException] instead of
  /// emitting a literal that overflows the value union. Canonical
  /// literals are emitted byte-identically to before.
  static String convertToARValueAssignment(
      int index, String argType, String argValue) {
    var ret = 'argValues[$index].';
    switch (stringToEnum(argType)) {
      case intType:
        if (!model.isInt32Argument(argValue)) {
          throw ArdestanPatchException(
              'Invalid patch: integer argument "$argValue" is out of '
              'range. The build process was aborted.',
              nextAction: 'Use an integer between -2147483648 and '
                  '2147483647, then build again.');
        }
        ret += 'i = ${BigInt.parse(argValue)}';
        break;
      case floatType:
        if (!model.isFloat32Argument(argValue)) {
          throw ArdestanPatchException(
              'Invalid patch: float argument "$argValue" is out of '
              'range. The build process was aborted.',
              nextAction: 'Use a float within the 32-bit float range, '
                  'then build again.');
        }
        ret += 'f = $argValue';
        break;
      case symIdType:
        ret += 'sym_id = ${convertToSymID(argValue)}';
        break;
      case stringType:
        ret += 'str = p_arstr';
        break;
    }
    ret += ';';
    return ret;
  }

  /// The C++ string literal for a string argument token: the token's
  /// content (between its quotes) with `"`, `\` and control
  /// characters escaped. The tokeniser has already unescaped `\"`
  /// and `\\` from the box text, so emitting the token raw (as Java
  /// did) produced `"a"b"` for `string "a\"b"` -- a syntax error.
  /// A token without escapes or control characters is returned
  /// unchanged. Throws [ArdestanPatchException] for a token that is
  /// not a well-formed string argument.
  static String convertToCStringLiteral(String argValue) {
    if (!isStringArgument(argValue)) {
      throw ArdestanPatchException(
          'Invalid patch: an unterminated string literal was found '
          '("$argValue"). The build process was aborted.',
          nextAction: 'Close the string literal, then build again.');
    }
    final content = argValue.substring(1, argValue.length - 1);
    final out = StringBuffer('"');
    for (final unit in content.codeUnits) {
      switch (unit) {
        case 0x22: // "
          out.write(r'\"');
        case 0x5C: // backslash
          out.write(r'\\');
        case 0x0A:
          out.write(r'\n');
        case 0x0D:
          out.write(r'\r');
        case 0x09:
          out.write(r'\t');
        default:
          if (unit < 0x20 || unit == 0x7F) {
            // Three-digit octal: unambiguous before a digit character.
            out.write('\\${unit.toRadixString(8).padLeft(3, '0')}');
          } else {
            out.writeCharCode(unit);
          }
      }
    }
    out.write('"');
    return out.toString();
  }

  /// Port of `ArgType.stringToEnum`. Anything unrecognised is treated as
  /// a string, as in Java.
  static int stringToEnum(String s) {
    if (s == strInt) return intType;
    if (s == strFloat) return floatType;
    if (s == strSymId) return symIdType;
    return stringType;
  }

  static bool _isDigit(String c) {
    final u = c.codeUnitAt(0);
    return u >= 0x30 && u <= 0x39;
  }

  static bool _isAlphabetic(String c) {
    final u = c.codeUnitAt(0);
    return (u >= 0x41 && u <= 0x5A) ||
        (u >= 0x61 && u <= 0x7A) ||
        u >= 0x80; // approximation of Character.isAlphabetic
  }
}

/// Port of `ArBinOpID`.
class ArBinOpID {
  ArBinOpID._();

  static const int eq = 0;
  static const int neq = 1;
  static const int lt = 2;
  static const int lteq = 3;
  static const int gt = 4;
  static const int gteq = 5;
  static const int land = 6;
  static const int lor = 7;
  static const int add = 8;
  static const int sub = 9;
  static const int mul = 10;
  static const int div = 11;
  static const int mod = 12;
  // Bitwise operators (AI-generated addition, 2027-01-02).
  static const int band = 13;
  static const int bor = 14;
  static const int bxor = 15;
  static const int shl = 16;
  static const int shr = 17;

  /// Operator class name -> binary operator id (Java
  /// `modifyIfOperatorObject`).
  static const Map<String, int> byClassName = {
    '==': eq,
    '!=': neq,
    '<': lt,
    '<=': lteq,
    '>': gt,
    '>=': gteq,
    '&&': land,
    '||': lor,
    '+': add,
    '-': sub,
    '*': mul,
    '/': div,
    '%': mod,
    '&': band,
    '|': bor,
    '^': bxor,
    '<<': shl,
    '>>': shr,
  };
}

/// Port of `InstanceNameGenerator`: `metro` -> `metro_0`, `metro_1`, ...
class InstanceNameGenerator {
  final Map<String, int> _instanceSeqIDs = {};

  void reset() => _instanceSeqIDs.clear();

  String generateInstanceName(String className) {
    final seqID = (_instanceSeqIDs[className] ?? -1) + 1;
    _instanceSeqIDs[className] = seqID;
    return '${className}_$seqID';
  }
}

/// A live instance after filtering/renaming (Java ARInstanceInfo).
class LiveInstance {
  LiveInstance({
    required this.instanceName,
    required this.classInfo,
    required this.argValues,
    required this.numOfInletsStored,
    required this.valid,
  });

  final String instanceName;
  ArClassInfo classInfo;
  List<String> argValues;
  final int numOfInletsStored;
  final bool valid;

  /// Java `ARInstanceInfo.getNumOfInlets`: from the class (arguments may
  /// change the count) when valid, else the stored count.
  int get numOfInlets =>
      valid ? classInfo.numInletsFor(argValues) : numOfInletsStored;
}

/// A connection between live instances, by instance name.
class LiveConnection {
  LiveConnection(this.src, this.outletNo, this.dest, this.inletNo);
  final String src;
  final int outletNo;
  final String dest;
  final int inletNo;
}

/// Live instances and their connections, after filtering/renaming.
class LiveModel {
  LiveModel(this.instances, this.connections);
  final List<LiveInstance> instances;
  final List<LiveConnection> connections;
}

/// The object model sketch emission works from: objects in id order
/// plus every table/count the emitted files need.
class GeneratorModel {
  GeneratorModel({
    required this.objects,
    required this.instanceNameToID,
    required this.structNameToCount,
    required this.libHeaderFilenames,
    required this.libCppFilenames,
    required this.libFileSources,
    required this.idToConnectionID,
    required this.idToConnections,
    required this.seqConnectionID,
    required this.totalNumOfInlets,
    required this.maxArgCount,
    required this.symIDs,
    required this.numOfLoadBangObjects,
    required this.numOfPollingObjects,
    required this.numOfEventSchedulingObjects,
    required this.serialInObjectFound,
  });

  /// Objects in id order (scheduling, polling, loadbang, normal).
  final List<LiveInstance> objects;
  final Map<String, int> instanceNameToID;
  final Map<String, int> structNameToCount;
  final List<String> libHeaderFilenames;
  final List<String> libCppFilenames;

  /// Header/cpp filename -> full source path, for user-defined objects.
  final Map<String, String> libFileSources;
  final List<int> idToConnectionID;
  final List<List<LiveConnection>> idToConnections;
  final int seqConnectionID;
  final int totalNumOfInlets;
  final int maxArgCount;
  final Set<String> symIDs;
  final int numOfLoadBangObjects;
  final int numOfPollingObjects;
  final int numOfEventSchedulingObjects;
  final bool serialInObjectFound;
}

/// Assigns object/symbol ids and builds the [GeneratorModel] from a
/// [LiveModel] (Java `ArduinoSourceCodeGenerator.buildModel`).
class SymbolTableBuilder {
  SymbolTableBuilder(this.classDb);

  final ArClassDatabase classDb;

  static const String serialInClassName = 'serial_in';

  /// Operator rewrite, symbol collection, behaviour-group ordering,
  /// struct/library-file collection and connection binding.
  GeneratorModel build(LiveModel live) {
    final objects = live.instances;

    // Backstop validation for programmatically constructed class
    // definitions (load-time validation lives in
    // ArClassInfo.validateDefinition): a live object whose class
    // has no init/trigger function, a negative port count, a
    // free-text required symbol, ... must not emit broken C++
    // (audit M6).
    final validatedClasses = <String>{};
    for (final o in objects) {
      if (!validatedClasses.add(o.classInfo.className)) continue;
      if (o.classInfo.isSubpatch) {
        throw ArdestanPatchException(
            'Subpatch "${o.classInfo.className}" could not be '
            'expanded (its patch is not loaded). The build process '
            'was aborted.',
            path: o.classInfo.className,
            nextAction: 'Open the project so the subpatch is '
                'loaded, then build again.');
      }
      try {
        o.classInfo.validateDefinition(requireComplete: true);
      } on FormatException catch (e) {
        throw ArdestanPatchException(
            'Invalid class definition: ${e.message}. The build '
            'process was aborted.',
            category: ArdestanErrorCategory.fileFormat,
            path: o.classInfo.className,
            nextAction: 'Fix the class definition (.aud file or '
                'class database), then build again.');
      }
    }

    // Symbol spelling collisions and forged framework symbols
    // (audit M1). Symbols are case-insensitive, so `Foo` and
    // `foo` as arguments in one patch would silently be one
    // symbol; that is an error naming both spellings. (A user
    // spelling matching a class's required symbol in another
    // case, like `ain A1` vs required `a1`, is the intended
    // mechanism and stays allowed.) `bang` is likewise an
    // intended idiom (`symbol bang` in the help patches sends a
    // bang), but the internal loadbang/poll/timer-callback
    // symbols must not be forged by a user symbol, and
    // `invalid_symbol` is the framework's -1 sentinel
    // (ID_INVALID_SYMBOL is already emitted in ArdestanIDs.h, so
    // a user symbol of that name would duplicate the enumerator).
    // `trigger` type specifiers are not user symbols at all --
    // init_func_trigger maps `s`/`S` (and `i`/`I`, ...) to the
    // same outlet type -- so `trigger s S` is two symbol outlets,
    // not a spelling collision; specifier arguments are exempt
    // from the collision check (a non-specifier trigger argument
    // is a constant symbol and is still checked).
    const triggerSpecifiers = {
      'a',
      'i',
      'f',
      'b',
      's',
      'anything',
      'int',
      'float',
      'bang',
      'symbol',
      'string',
    };
    final symbolSpellings = <String, String>{};
    for (final o in objects) {
      for (final value in o.argValues) {
        if (model.argTypeOf(value) != 'SYM_ID') continue;
        final id = ArgType.convertToSymID(value);
        if (id == 'ID_INVALID_SYMBOL' ||
            id == 'ID_LOADBANG' ||
            id == 'ID_POLL' ||
            id == 'ID_TIMER_CALLBACK') {
          throw ArdestanPatchException(
              'Symbol "$value" of object "${o.instanceName}" '
              '(${o.classInfo.className}) is a reserved framework '
              'symbol and must not be used as a user symbol. The '
              'build process was aborted.',
              path: o.instanceName,
              nextAction: 'Rename the symbol, then build again.');
        }
        if (o.classInfo.className == 'trigger' &&
            !o.classInfo.isUserDefined &&
            triggerSpecifiers.contains(value.toLowerCase())) {
          continue;
        }
        final previous = symbolSpellings[id];
        if (previous != null && previous != value) {
          throw ArdestanPatchException(
              'Symbols "$previous" and "$value" are the same '
              'symbol ($id): symbols are case-insensitive. The '
              'build process was aborted.',
              path: o.instanceName,
              nextAction: 'Use one spelling, or rename one '
                  'symbol, then build again.');
        }
        symbolSpellings[id] = value;
      }
    }

    // Replace the operator objects with `bop` + prepended operator id.
    for (final o in objects) {
      final binOpId = ArBinOpID.byClassName[o.classInfo.className];
      if (binOpId != null) {
        final bop = classDb[ArgType.binaryOperatorObjectClassName];
        if (bop == null) {
          throw ArdestanPatchException(
              'Class database has no "${ArgType.binaryOperatorObjectClassName}" '
              'class needed for operator "${o.classInfo.className}".',
              category: ArdestanErrorCategory.fileFormat,
              path: o.classInfo.className);
        }
        o.argValues = ['$binOpId', ...o.argValues];
        o.classInfo = bop;
      }
    }

    // Cache the required symbol IDs for all live objects (per distinct
    // class, after the operator rewrite -- as in Java).
    final symIDs = <String>{
      'ID_BANG',
      'ID_LOADBANG',
      'ID_POLL',
      'ID_TIMER_CALLBACK',
    };
    final classesFound = <String>{};
    for (final o in objects) {
      if (!classesFound.add(o.classInfo.className)) continue;
      for (final sym in o.classInfo.requiredSymbolIDs) {
        symIDs.add(ArgType.convertToSymID(sym.trim()));
      }
    }

    final serialInObjectFound =
        objects.any((o) => o.classInfo.className == serialInClassName);

    // Assign object ids grouped by behaviour: event-scheduling, polling,
    // loadbang, normal. setup()/loop() trigger the first three ranges.
    final ordered = <LiveInstance>[];
    var numScheduling = 0, numPolling = 0, numLoadBang = 0;
    void addGroup(String behaviorType, void Function() count) {
      for (final o in objects) {
        if (o.classInfo.behaviorType == behaviorType) {
          ordered.add(o);
          count();
        }
      }
    }

    addGroup('requireScheduling', () => numScheduling++);
    addGroup('requirePolling', () => numPolling++);
    addGroup('requireLoadBang', () => numLoadBang++);
    addGroup('normal', () {});
    if (ordered.length != objects.length) {
      final unknown = objects
          .where((o) => !ordered.contains(o))
          .map((o) => '${o.classInfo.className} (${o.classInfo.behaviorType})')
          .join(', ');
      throw ArdestanPatchException(
          'Unknown behaviorType for object class(es): $unknown. '
          'Java silently omitted such objects from the sketch.',
          category: ArdestanErrorCategory.fileFormat);
    }

    final instanceNameToID = <String, int>{};
    final structNameToCount = <String, int>{};
    final libHeaderFilenames = <String>{};
    final libCppFilenames = <String>{};
    // User-defined objects: header/cpp live next to the .aud file
    // (Java getHeaderFilename() returns that joined path).
    final libFileSources = <String, String>{};
    // Sketch-folder output name (lower-cased: the folder may live on
    // a case-insensitive filesystem) -> where that file comes from.
    // Two different sources emitting the same output name used to
    // silently replace each other (the filename sets above and
    // [libFileSources] are keyed by bare filename), so one object's
    // header/cpp could end up serving another object. The same
    // source shared by several classes (inlet/outlet share
    // arobj_iolet.*) is fine. Collisions with the generated sketch
    // and framework files are caught when the files are emitted
    // (sketch_writer.dart).
    final libOutputSources = <String, String>{};
    void claimLibOutput(String outputName, String source, String className) {
      final key = outputName.toLowerCase();
      final existing = libOutputSources[key];
      if (existing != null && existing != source) {
        throw ArdestanPatchException(
            'Library file name collision: "$outputName" would be '
            'emitted from both "$existing" and "$source" '
            '(object class "$className"); one would silently replace '
            'the other in the sketch folder.',
            path: outputName,
            nextAction: 'Rename one of the files (and its '
                'headerFilename/cppFilename), then build again.');
      }
      libOutputSources[key] = source;
    }

    var totalNumOfInlets = 0;
    var maxArgCount = 0;
    for (var i = 0; i < ordered.length; i++) {
      final o = ordered[i];
      instanceNameToID[o.instanceName] = i;
      totalNumOfInlets += o.numOfInlets;
      final structName = o.classInfo.structName;
      if (structName != null) {
        structNameToCount[structName] =
            (structNameToCount[structName] ?? 0) + 1;
      }
      final header = o.classInfo.headerFilename;
      final cpp = o.classInfo.cppFilename;
      final sourceFilePath = o.classInfo.sourceFilePath;
      final isUserDefined = o.classInfo.isUserDefined;
      // A relative header/cpp name must be a bare filename. Anything
      // with a path separator (e.g. "../secret.h" in a .aud file)
      // would read outside the user-defined object's directory --
      // or outside the assets tree for a native class -- and emit
      // that file into the sketch folder. An absolute path stays
      // allowed: it is explicit, and documented behaviour.
      for (final filename in [header, cpp]) {
        if (filename == null || isAbsolutePath(filename)) continue;
        if (filename.isEmpty ||
            filename == '.' ||
            filename == '..' ||
            filename.contains('/') ||
            filename.contains(r'\')) {
          throw ArdestanPatchException(
              'Invalid library filename "$filename" for object class '
              '"${o.classInfo.className}": a relative header/cpp '
              'filename must be a plain file name without path '
              'separators.',
              category: isUserDefined
                  ? ArdestanErrorCategory.userError
                  : ArdestanErrorCategory.fileFormat,
              path: filename,
              nextAction: 'Put the file next to the .aud file and '
                  'refer to it by its plain file name, then build '
                  'again.');
        }
      }
      String libSource(String filename, String assetSubdir) {
        if (isAbsolutePath(filename)) return filename;
        if (isUserDefined && sourceFilePath != null) {
          return '${pathDirname(sourceFilePath)}'
              '${Platform.pathSeparator}$filename';
        }
        return 'assets/object/$assetSubdir/$filename';
      }

      if (header != null) {
        libHeaderFilenames.add(header);
        claimLibOutput(pathBasename(header), libSource(header, 'header'),
            o.classInfo.className);
      }
      if (cpp != null) {
        libCppFilenames.add(cpp);
        claimLibOutput(inoFilenameFor(pathBasename(cpp)), libSource(cpp, 'cpp'),
            o.classInfo.className);
      }
      if (isUserDefined && sourceFilePath != null) {
        final dir = pathDirname(sourceFilePath);
        if (header != null && !isAbsolutePath(header)) {
          libFileSources[header] = '$dir${Platform.pathSeparator}$header';
        }
        if (cpp != null && !isAbsolutePath(cpp)) {
          libFileSources[cpp] = '$dir${Platform.pathSeparator}$cpp';
        }
      }
      if (o.argValues.length > maxArgCount) maxArgCount = o.argValues.length;
    }

    // Bind connections to object ids, grouped by source object.
    final idToConnectionID = <int>[];
    final idToConnections = <List<LiveConnection>>[];
    var seqConnectionID = 0;
    for (var i = 0; i < ordered.length; i++) {
      final conns = <LiveConnection>[];
      for (final c in live.connections) {
        if (c.src != ordered[i].instanceName) continue;
        conns.add(c);
      }
      // connection_id is a 10-bit field. With exactly 1024
      // connections an object with no outgoing cords, ordered after
      // every cord, would start at 1024 and truncate (or fail to
      // compile); its connection_id is never used (the framework
      // iterates connection_id .. connection_id+num_of_connections),
      // so clamp it into range. Corded objects always start at
      // most at 1023 when the total is within the validated limit.
      idToConnectionID.add(
          conns.isEmpty && seqConnectionID > 1023 ? 1023 : seqConnectionID);
      seqConnectionID += conns.length;
      idToConnections.add(conns);
    }

    return GeneratorModel(
      objects: ordered,
      instanceNameToID: instanceNameToID,
      structNameToCount: structNameToCount,
      libHeaderFilenames: libHeaderFilenames.toList()..sort(),
      libCppFilenames: libCppFilenames.toList()..sort(),
      libFileSources: libFileSources,
      idToConnectionID: idToConnectionID,
      idToConnections: idToConnections,
      seqConnectionID: seqConnectionID,
      totalNumOfInlets: totalNumOfInlets,
      maxArgCount: maxArgCount,
      symIDs: symIDs,
      numOfLoadBangObjects: numLoadBang,
      numOfPollingObjects: numPolling,
      numOfEventSchedulingObjects: numScheduling,
      serialInObjectFound: serialInObjectFound,
    );
  }
}

// ----------------------------------------------------------------------
// Path helpers shared with sketch_writer.dart (internal to lib/src)
// ----------------------------------------------------------------------

bool isAbsolutePath(String path) =>
    path.startsWith('/') ||
    path.startsWith(r'\') ||
    RegExp(r'^[A-Za-z]:[\\/]').hasMatch(path);

String pathBasename(String path) => path.split(RegExp(r'[/\\]')).last;

String pathDirname(String path) {
  final idx = path.lastIndexOf(RegExp(r'[/\\]'));
  return idx <= 0 ? '.' : path.substring(0, idx);
}

/// The sketch-folder name for a library cpp file: renamed to `.ino`
/// so the Arduino builder compiles it with the sketch.
String inoFilenameFor(String filename) {
  if (filename.toLowerCase().endsWith('.ino')) return filename;
  final dot = filename.lastIndexOf('.');
  final base = dot > 0 ? filename.substring(0, dot) : filename;
  return '$base.ino';
}
