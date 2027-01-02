/// User-defined object (UDO) wizard dialog and stub-file template
/// generators.
///
/// Dart/Flutter port of the Java
/// `org.ardestan.gui.dialog.udowiz.UserDefinedObjectInfoPanel` plus
/// the creation/update wizard dialogs around it, and of the stub
/// header/cpp/help files that panel generates
/// (`createHeaderStabFile` / `createCppStabFile` /
/// `createHelpStabFile`).
///
/// This file only collects/edits an [ArClassInfo] and renders stub
/// file contents as strings; writing the `.aud`/`.hpp`/`.cpp`/`.arh`
/// files (and renaming on update) is the integrator's job.
library;

import 'package:ardestan/ardestan.dart';
import 'package:flutter/material.dart';

import 'common_dialogs.dart';

// ---------------------------------------------------------------------------
// Constants (Java ARClassInfo / ARFileConst)
// ---------------------------------------------------------------------------

/// Behavior type values stored in [ArClassInfo.behaviorType]
/// (Java `NORMAL_OBJECTS`, `BANG_ON_LOAD`, `REQUIRE_POLLING`,
/// `REQUIRE_SCHEDULING`), in the Java dropdown order.
const List<String> udoBehaviorTypes = [
  'normal',
  'requireLoadBang',
  'requirePolling',
  'requireScheduling',
];

/// Dropdown labels for [udoBehaviorTypes] (Java `BEHAVIOR_STRING`).
const List<String> udoBehaviorLabels = [
  'normal',
  'require loadBang',
  'require polling',
  'require scheduling',
];

/// Inlet-count specifications (Java `NUM_INLETS_STRINGS_CLASSINFO`):
/// a fixed count 0..5, or a rule depending on the arguments.
const List<String> udoInletSpecs = [
  '0',
  '1',
  '2',
  '3',
  '4',
  '5',
  'first_arg',
  'num_args',
  'first_arg_plus_one',
  'num_args_plus_one',
];

/// Outlet-count specifications (Java `NUM_OUTLETS_STRINGS_CLASSINFO`):
/// a fixed count 0..8, or a rule depending on the arguments.
const List<String> udoOutletSpecs = [
  '0',
  '1',
  '2',
  '3',
  '4',
  '5',
  '6',
  '7',
  '8',
  'first_arg',
  'num_args',
  'first_arg_plus_one',
  'num_args_plus_one',
];

String _specLabel(String spec, int max) => switch (spec) {
  'first_arg' => 'first_arg (max:$max)',
  'num_args' => 'num_args (max:$max)',
  'first_arg_plus_one' => 'first_arg plus one (max:$max)',
  'num_args_plus_one' => 'num_args plus one (max:$max)',
  _ => spec,
};

// ---------------------------------------------------------------------------
// Derived names (Java ARClassInfo.getDefault* / getDefName)
// ---------------------------------------------------------------------------

/// Java `getDefaultHeaderFilename`: `arobj_<className>.hpp`.
String udoDefaultHeaderFilename(String className) => 'arobj_$className.hpp';

/// Java `getDefaultCppFilename`: `arobj_<className>.cpp`.
String udoDefaultCppFilename(String className) => 'arobj_$className.cpp';

/// Java `getDefaultInitFuncName`: `init_func_<className>`.
String udoDefaultInitFuncName(String className) => 'init_func_$className';

/// Java `getDefaultTriggerFuncName`: `trigger_func_<className>`.
String udoDefaultTriggerFuncName(String className) => 'trigger_func_$className';

/// Java `getDefaultStructName`: `ARObj` + CamelCase(class name),
/// where underscores are dropped and the following letter upper-cased
/// (`my_obj` -> `ARObjMyObj`).
String udoDefaultStructName(String className) {
  final name = className.trim();
  if (name.isEmpty) return 'ARObj';
  final buf = StringBuffer('ARObj')..write(name[0].toUpperCase());
  for (var i = 1; i < name.length; i++) {
    if (name[i] != '_') {
      buf.write(name[i]);
    } else if (i + 1 < name.length) {
      buf.write(name[++i].toUpperCase());
    }
  }
  return buf.toString();
}

/// Java `getDefName`: the header include guard.
String udoDefName(String className) => '__arobj_${className}_h__';

// ---------------------------------------------------------------------------
// Validation (Java ARNameVerifier)
// ---------------------------------------------------------------------------

/// C/C++ keywords that cannot name a struct or function (M15).
const Set<String> udoCKeywords = {
  'alignas',
  'alignof',
  'asm',
  'auto',
  'bool',
  'break',
  'case',
  'catch',
  'char',
  'class',
  'concept',
  'const',
  'constexpr',
  'continue',
  'default',
  'delete',
  'do',
  'double',
  'else',
  'enum',
  'explicit',
  'export',
  'extern',
  'false',
  'float',
  'for',
  'friend',
  'goto',
  'if',
  'inline',
  'int',
  'long',
  'mutable',
  'namespace',
  'new',
  'noexcept',
  'nullptr',
  'operator',
  'private',
  'protected',
  'public',
  'register',
  'return',
  'short',
  'signed',
  'sizeof',
  'static',
  'struct',
  'switch',
  'template',
  'this',
  'throw',
  'true',
  'try',
  'typedef',
  'typename',
  'union',
  'unsigned',
  'using',
  'virtual',
  'void',
  'volatile',
  'while',
};

/// Windows reserved device names (M15).
const Set<String> udoWindowsReservedNames = {
  'con',
  'prn',
  'aux',
  'nul',
  'com1',
  'com2',
  'com3',
  'com4',
  'com5',
  'com6',
  'com7',
  'com8',
  'com9',
  'lpt1',
  'lpt2',
  'lpt3',
  'lpt4',
  'lpt5',
  'lpt6',
  'lpt7',
  'lpt8',
  'lpt9',
};

/// Why [filename] is not a usable UDO header/cpp filename, or
/// null when it is (M15: quotes break the generated #include,
/// reserved/long names fail mid-create).
String? udoFilenameError(String filename, List<String> extensions) {
  final value = filename.trim();
  if (value.isEmpty) return 'Enter a filename.';
  if (value.length > 255) return 'The filename is too long (max 255).';
  if (value.contains(RegExp(r'[\s"<>|?*]'))) {
    return 'The filename must not contain spaces or " < > | ? *.';
  }
  if (value.contains('/') || value.contains(r'\') || value.contains(':')) {
    return 'Use a bare filename, without a directory.';
  }
  if (!extensions.any(value.toLowerCase().endsWith)) {
    return 'The filename must end with ${extensions.join(' or ')}.';
  }
  final stem = value.substring(0, value.lastIndexOf('.')).toLowerCase();
  if (udoWindowsReservedNames.contains(stem)) {
    return '"$stem" is a reserved Windows device name.';
  }
  return null;
}

final RegExp _objectNameRe = RegExp(r'^[a-z][a-z0-9_]*$');
final RegExp _symbolRe = RegExp(r'^[a-z_][a-z0-9_]*$');
final RegExp _cIdentRe = RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$');

/// Java `ARNameVerifier.isValidObjectName`: starts with a lowercase
/// letter, then lowercase letters/digits/underscores, and must not
/// contain `arobj`.
bool isValidUdoClassName(String name) =>
    _objectNameRe.hasMatch(name) && !name.contains('arobj');

/// Java `ARNameVerifier.isValidSymbol`.
bool isValidUdoSymbol(String symbol) => _symbolRe.hasMatch(symbol);

/// Parses the symbols field: a comma-separated list such as
/// `bang, done`. Empty text means no symbols. Throws
/// [FormatException] with a user-facing message on an empty or
/// invalid entry.
List<String> parseUdoSymbols(String text) {
  if (text.trim().isEmpty) return const [];
  final symbols = <String>[];
  for (final part in text.split(',')) {
    final symbol = part.trim();
    if (symbol.isEmpty) {
      throw const ArdestanUserInputException(
        'Symbols must not contain an empty entry (check the commas).',
      );
    }
    if (!isValidUdoSymbol(symbol)) {
      throw ArdestanUserInputException(
        '"$symbol" is not a valid symbol: use lowercase letters, '
        'digits and underscores, starting with a letter or underscore.',
      );
    }
    symbols.add(symbol);
  }
  return symbols;
}

const Map<String, String> _argTypeLetters = {
  'int': 'i',
  'float': 'f',
  'symbol': 's',
  'string': 'S',
  'i': 'i',
  'f': 'f',
  's': 's',
  'S': 'S',
};

/// Parses the argument-types field into [ArClassInfo.argTypes]
/// entries (`i`/`f`/`s`/`S` letters, Java checkbox order).
///
/// Arguments are comma-separated; the types acceptable for one
/// argument are separated by `|`, `/`, `+` or spaces, and may be
/// written as words or letters, e.g. `int|float, symbol` or
/// `if, s` both give `['if', 's']`. Empty text gives an empty list.
/// Throws [FormatException] with a user-facing message on an empty
/// entry or an unknown type name.
List<String> parseUdoArgTypes(String text) {
  if (text.trim().isEmpty) return const [];
  final result = <String>[];
  final entries = text.split(',');
  for (var i = 0; i < entries.length; i++) {
    final entry = entries[i].trim();
    if (entry.isEmpty) {
      throw ArdestanUserInputException(
        'Argument #$i has no type (check the commas).',
      );
    }
    final letters = <String>{};
    for (final token in entry.split(RegExp(r'[|/+ ]+'))) {
      if (token.isEmpty) continue;
      // A bare run of type letters such as "ifS" is one token.
      if (token.length > 1 &&
          token.split('').every(_argTypeLetters.containsKey)) {
        letters.addAll(token.split('').map((c) => _argTypeLetters[c]!));
        continue;
      }
      final letter = _argTypeLetters[token];
      if (letter == null) {
        throw ArdestanUserInputException(
          '"$token" is not an argument type: use int, float, '
          'symbol or string.',
        );
      }
      letters.add(letter);
    }
    if (letters.isEmpty) {
      throw ArdestanUserInputException('Argument #$i has no type.');
    }
    result.add('ifsS'.split('').where(letters.contains).join());
  }
  return result;
}

/// Formats [ArClassInfo.argTypes] for the argument-types field,
/// e.g. `['if', 's']` -> `int|float, symbol`.
String formatUdoArgTypes(List<String> argTypes) {
  const names = {'i': 'int', 'f': 'float', 's': 'symbol', 'S': 'string'};
  return argTypes
      .map((entry) => entry.split('').map((c) => names[c] ?? c).join('|'))
      .join(', ');
}

// ---------------------------------------------------------------------------
// Stub file templates (Java createHeaderStabFile / createCppStabFile /
// createHelpStabFile)
// ---------------------------------------------------------------------------

String _headerFilenameOf(ArClassInfo info) =>
    info.headerFilenameWithoutPath ?? udoDefaultHeaderFilename(info.className);

String _cppFilenameOf(ArClassInfo info) =>
    info.cppFilenameWithoutPath ?? udoDefaultCppFilename(info.className);

String _initFuncOf(ArClassInfo info) =>
    info.funcNameInit ?? udoDefaultInitFuncName(info.className);

String _triggerFuncOf(ArClassInfo info) =>
    info.funcNameTrigger ?? udoDefaultTriggerFuncName(info.className);

String _structNameOf(ArClassInfo info) =>
    info.structName ?? udoDefaultStructName(info.className);

/// Java `java.util.Date.toString()`: `EEE MMM dd HH:mm:ss zzz yyyy`.
String _javaDateString(DateTime date) {
  const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  String two(int n) => n.toString().padLeft(2, '0');
  return '${weekdays[date.weekday - 1]} ${months[date.month - 1]} '
      '${two(date.day)} ${two(date.hour)}:${two(date.minute)}:'
      '${two(date.second)} ${date.timeZoneName} ${date.year}';
}

const String _separator =
    '//----------------------------------------------------------------------------';

/// The stub header file the Java wizard generates for a new
/// user-defined object. [generatedAt] defaults to now and only
/// affects the comment line.
String udoHeaderTemplate(ArClassInfo info, {DateTime? generatedAt}) {
  final header = _headerFilenameOf(info);
  final defName = udoDefName(info.className);
  final date = _javaDateString(generatedAt ?? DateTime.now());
  return '''
//
// $header
//
// generated by the Ardestan programming language : $date
//

#ifndef $defName
#define $defName
$_separator
// type
$_separator

typedef struct {
    //write your code here.
} ${_structNameOf(info)};

$_separator
// declaration
$_separator

void ${_initFuncOf(info)}(
    ARObject*        self      ,
    void*            __fields__,
    uint_fast8_t     argc      ,
    ARMessageType*   argt      ,
    ARValue*         argv
);

void ${_triggerFuncOf(info)}(
    ARObject*        self      ,
    int32_t          inlet_no  ,
    void*            __fields__
);
#endif
''';
}

/// The stub C++ file the Java wizard generates for a new
/// user-defined object. [generatedAt] defaults to now and only
/// affects the comment line.
String udoCppTemplate(ArClassInfo info, {DateTime? generatedAt}) {
  final cpp = _cppFilenameOf(info);
  final date = _javaDateString(generatedAt ?? DateTime.now());
  final structName = _structNameOf(info);
  return '''
//
// $cpp
//
// generated by the Ardestan programming language : $date
//

#include <stdio.h>
#include <stdint.h>
#include "ArdestanIDs.h"
#include "Ardestan.h"

#include "${_headerFilenameOf(info)}"

$_separator
// implementation
$_separator

void ${_initFuncOf(info)}(
    ARObject*        self      ,
    void*            __fields__,
    uint_fast8_t     argc      ,
    ARMessageType*   argt      ,
    ARValue*         argv
)
{
    $structName* fields = ($structName*)__fields__;

    //write your code here.
}

void ${_triggerFuncOf(info)}(
    ARObject*        self      ,
    int32_t          inlet_no  ,
    void*            __fields__
)
{
    $structName* fields = ($structName*)__fields__;

    //write your code here.
}
''';
}

/// The stub help patch (`.arh` JSON) the Java wizard generates:
/// a title comment and an abstract comment, no objects. Tab-indented
/// like Gson's writer in Java, with no trailing newline. The saved
/// font name is explicitly `Courier`, matching Java's stub
/// generator (`UserDefinedObjectFileWriter.createHelpStabFile`
/// sets `GUIFont.getDefaultFontName()` -- the Courier platform
/// default, canonicalised to `Courier` on save -- on both
/// comments). This is deliberately not the Arial default for new
/// comment boxes ([ArComment.fontName] / Java
/// `getDefaultCommentFontName()`), so the stub must name the font
/// itself rather than inherit that default.
String udoHelpPatchJson(ArClassInfo info) {
  final program = ArProgram(
    comments: [
      ArComment(
        x: 1,
        y: 1,
        comment: info.className,
        fontName: 'Courier',
        fontSize: 30,
      ),
      ArComment(
        x: 3,
        y: 40,
        comment:
            'This is a stab help file for the user-defined '
            'object: ${info.className}',
        fontName: 'Courier',
        fontSize: 12,
      ),
    ],
  );
  return encodeJsonLikeGson(program.toJson());
}

// ---------------------------------------------------------------------------
// Wizard dialog
// ---------------------------------------------------------------------------

/// Shows the user-defined object wizard (Java title:
/// "User-defined Object Wizard") and returns the edited
/// [ArClassInfo], or null when cancelled.
///
/// With [isUpdate] false this is the creation wizard: [initial] may
/// seed the fields (e.g. a class name from a chosen `.aud` path) and
/// the derived names (header/cpp filenames, init/trigger function
/// names, struct name) auto-fill from the class name until the user
/// edits one of them by hand. With [isUpdate] true the fields start
/// from [initial] (which should be the existing definition); derived
/// names still follow a class-name change while they hold the old
/// derived value.
///
/// The returned info has `isUserDefined` true and carries over
/// [ArClassInfo.sourceFilePath] from [initial]. Inlet/outlet counts
/// are returned as strings (`'2'`, `'first_arg'`, ...), matching the
/// Java `.aud` format. Nothing is written to disk here.
Future<ArClassInfo?> showUdoWizardDialog(
  BuildContext context, {
  ArClassInfo? initial,
  required bool isUpdate,
}) {
  return showDialog<ArClassInfo>(
    context: context,
    builder: (context) =>
        _UdoWizardDialog(initial: initial, isUpdate: isUpdate),
  );
}

class _UdoWizardDialog extends StatefulWidget {
  const _UdoWizardDialog({required this.initial, required this.isUpdate});

  final ArClassInfo? initial;
  final bool isUpdate;

  @override
  State<_UdoWizardDialog> createState() => _UdoWizardDialogState();
}

class _UdoWizardDialogState extends State<_UdoWizardDialog> {
  final _className = TextEditingController();
  final _headerFilename = TextEditingController();
  final _cppFilename = TextEditingController();
  final _initFunc = TextEditingController();
  final _triggerFunc = TextEditingController();
  final _structName = TextEditingController();
  final _argTypes = TextEditingController();
  final _symbols = TextEditingController();

  bool _alwaysIncludeInBuild = false;
  bool _onlyLeftmostInletIsHot = true;
  String _behaviorType = 'normal';
  // Java UserDefinedObjectInfoPanel defaults: 0 inlets, 0 outlets.
  String _inletSpec = '0';
  String _outletSpec = '0';
  int _minArgNum = 0;
  int _maxArgNum = 0;

  bool _classNameTouched = false;

  /// Stored values the wizard cannot represent (unknown
  /// behaviorType / port spec, arg counts outside 0..8). OK is
  /// blocked until the user explicitly picks a replacement, so
  /// opening the wizard and pressing OK never silently rewrites
  /// them (M15).
  final Set<String> _unresolvedInitial = <String>{};

  List<TextEditingController> get _controllers => [
    _className,
    _headerFilename,
    _cppFilename,
    _initFunc,
    _triggerFunc,
    _structName,
    _argTypes,
    _symbols,
  ];

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    if (initial != null) {
      _className.text = initial.className;
      _headerFilename.text =
          initial.headerFilenameWithoutPath ??
          udoDefaultHeaderFilename(initial.className);
      _cppFilename.text =
          initial.cppFilenameWithoutPath ??
          udoDefaultCppFilename(initial.className);
      _initFunc.text =
          initial.funcNameInit ?? udoDefaultInitFuncName(initial.className);
      _triggerFunc.text =
          initial.funcNameTrigger ??
          udoDefaultTriggerFuncName(initial.className);
      _structName.text =
          initial.structName ?? udoDefaultStructName(initial.className);
      _alwaysIncludeInBuild = initial.alwaysIncludeInBuild;
      _onlyLeftmostInletIsHot = initial.onlyLeftmostInletIsHot;
      if (udoBehaviorTypes.contains(initial.behaviorType)) {
        _behaviorType = initial.behaviorType;
      } else {
        _unresolvedInitial.add(
          'behavior type "${initial.behaviorType}" is not recognised',
        );
      }
      _inletSpec = _coerceSpec(initial.numOfInletsString, udoInletSpecs);
      if (!udoInletSpecs.contains(initial.numOfInletsString)) {
        _unresolvedInitial.add(
          'inlet count "${initial.numOfInletsString}" is not recognised',
        );
      }
      _outletSpec = _coerceSpec(initial.numOfOutletsString, udoOutletSpecs);
      if (!udoOutletSpecs.contains(initial.numOfOutletsString)) {
        _unresolvedInitial.add(
          'outlet count "${initial.numOfOutletsString}" is not recognised',
        );
      }
      _minArgNum = initial.minArgNum.clamp(0, 8);
      _maxArgNum = initial.maxArgNum.clamp(0, 8);
      if (initial.minArgNum != _minArgNum || initial.maxArgNum != _maxArgNum) {
        _unresolvedInitial.add(
          'arg counts ${initial.minArgNum}..${initial.maxArgNum} '
          'are outside 0..8',
        );
      }
      _argTypes.text = formatUdoArgTypes(initial.argTypes);
      _symbols.text = initial.requiredSymbolIDs.join(', ');
    }
    _previousClassName = initial?.className.trim() ?? '';
    for (final controller in _controllers) {
      controller.addListener(_onFieldChanged);
    }
  }

  /// Java `setNumOfInlets`/`setNumOfOutlets`: an unrecognised spec
  /// falls back to the first entry (`'0'`).
  static String _coerceSpec(String spec, List<String> options) =>
      options.contains(spec) ? spec : options.first;

  @override
  void dispose() {
    for (final controller in _controllers) {
      controller.removeListener(_onFieldChanged);
      controller.dispose();
    }
    super.dispose();
  }

  String _previousClassName = '';
  bool _updatingDerived = false;

  void _onFieldChanged() {
    if (_updatingDerived) return;
    // Derived names follow the class name while they still hold the
    // value derived from the previous class name (so a hand-edited
    // derived name is left alone). In Java they are read-only and
    // always derived; here they stay editable.
    final name = _className.text.trim();
    if (name != _previousClassName) {
      final previous = _previousClassName;
      _previousClassName = name;
      _updatingDerived = true;
      void follow(
        TextEditingController controller,
        String Function(String) derive,
      ) {
        if (controller.text == derive(previous) || controller.text.isEmpty) {
          controller.text = derive(name);
        }
      }

      follow(_headerFilename, udoDefaultHeaderFilename);
      follow(_cppFilename, udoDefaultCppFilename);
      follow(_initFunc, udoDefaultInitFuncName);
      follow(_triggerFunc, udoDefaultTriggerFuncName);
      follow(_structName, udoDefaultStructName);
      _updatingDerived = false;
    }
    if (mounted) setState(() {});
  }

  // -- validation -----------------------------------------------------------

  String? get _classNameError {
    final name = _className.text.trim();
    if (name.isEmpty) {
      return _classNameTouched ? 'Enter a class name.' : null;
    }
    if (name.contains('arobj')) {
      return 'The class name must not contain "arobj".';
    }
    if (!isValidUdoClassName(name)) {
      return 'Use a lowercase letter, then lowercase letters, '
          'digits or underscores.';
    }
    return null;
  }

  bool get _classNameValid => isValidUdoClassName(_className.text.trim());

  String? _filenameError(
    TextEditingController controller,
    List<String> extensions,
    String what,
  ) {
    final error = udoFilenameError(controller.text, extensions);
    if (error != null) return error.replaceFirst('filename', '$what filename');
    if (_headerFilename.text.trim() == _cppFilename.text.trim()) {
      return 'Header and cpp filenames must differ.';
    }
    return null;
  }

  String? _identError(TextEditingController controller, String what) {
    final value = controller.text.trim();
    if (value.isEmpty) return 'Enter a $what name.';
    if (!_cIdentRe.hasMatch(value)) {
      return 'Use a C identifier: letters, digits and underscores, '
          'not starting with a digit.';
    }
    if (udoCKeywords.contains(value)) {
      return '"$value" is a C/C++ keyword and cannot be used here.';
    }
    if (_initFunc.text.trim() == _triggerFunc.text.trim() &&
        _initFunc.text.trim().isNotEmpty) {
      return 'Init and trigger function names must differ.';
    }
    return null;
  }

  String? get _argNumError => _maxArgNum < _minArgNum
      ? 'Max arg num must not be smaller than min arg num.'
      : null;

  ({List<String> types, String? error}) get _parsedArgTypes {
    try {
      final types = parseUdoArgTypes(_argTypes.text);
      if (types.length != _maxArgNum) {
        return (
          types: types,
          error: _maxArgNum == 0
              ? 'Max arg num is 0, so leave argument types empty.'
              : 'Give a type for each of the $_maxArgNum argument(s), '
                    'comma-separated (e.g. int|float, symbol).',
        );
      }
      return (types: types, error: null);
    } on FormatException catch (e) {
      return (types: const [], error: e.message);
    }
  }

  ({List<String> symbols, String? error}) get _parsedSymbols {
    try {
      return (symbols: parseUdoSymbols(_symbols.text), error: null);
    } on FormatException catch (e) {
      return (symbols: const [], error: e.message);
    }
  }

  bool get _valid =>
      _unresolvedInitial.isEmpty &&
      _classNameValid &&
      _filenameError(_headerFilename, const ['.hpp', '.h'], 'header') == null &&
      _filenameError(_cppFilename, const ['.cpp'], 'cpp') == null &&
      _identError(_initFunc, 'init func') == null &&
      _identError(_triggerFunc, 'trigger func') == null &&
      _identError(_structName, 'struct') == null &&
      _argNumError == null &&
      _parsedArgTypes.error == null &&
      _parsedSymbols.error == null;

  ArClassInfo _result() {
    return ArClassInfo(
      className: _className.text.trim(),
      headerFilename: _headerFilename.text.trim(),
      cppFilename: _cppFilename.text.trim(),
      funcNameInit: _initFunc.text.trim(),
      funcNameTrigger: _triggerFunc.text.trim(),
      structName: _structName.text.trim(),
      // Strings, as in the Java .aud format.
      numOfInlets: PortCountSpec.parse(_inletSpec),
      numOfOutlets: PortCountSpec.parse(_outletSpec),
      behaviorType: _behaviorType,
      alwaysIncludeInBuild: _alwaysIncludeInBuild,
      minArgNum: _minArgNum,
      maxArgNum: _maxArgNum,
      onlyLeftmostInletIsHot: _onlyLeftmostInletIsHot,
      argTypes: _parsedArgTypes.types,
      requiredSymbolIDs: _parsedSymbols.symbols,
      isUserDefined: true,
      sourceFilePath: widget.initial?.sourceFilePath,
    );
  }

  // -- build ----------------------------------------------------------------

  Widget _textField(
    TextEditingController controller,
    String label, {
    String? errorText,
    String? helperText,
    ValueChanged<String>? onChanged,
  }) {
    return TextField(
      controller: controller,
      decoration: InputDecoration(
        labelText: label,
        errorText: errorText,
        helperText: helperText,
        isDense: true,
      ),
      onChanged: onChanged,
    );
  }

  Widget _row(Widget left, Widget right) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: left),
        const SizedBox(width: 16),
        Expanded(child: right),
      ],
    );
  }

  Widget _section(String title) {
    return Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 4),
      child: Text(title, style: Theme.of(context).textTheme.titleSmall),
    );
  }

  @override
  Widget build(BuildContext context) {
    final argTypes = _parsedArgTypes;
    final symbols = _parsedSymbols;
    return AlertDialog(
      title: const Text('User-defined Object Wizard'),
      content: SizedBox(
        width: dialogContentWidth(context, 560),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_unresolvedInitial.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    'Stored value(s) need your decision before OK: '
                    '${_unresolvedInitial.join('; ')}. '
                    'Pick a replacement below; nothing is rewritten '
                    'silently.',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              _section('Object Info'),
              _textField(
                _className,
                'class name',
                errorText: _classNameError,
                helperText: _classNameError == null
                    ? 'lowercase letters, digits, underscores'
                    : null,
                onChanged: (_) => _classNameTouched = true,
              ),
              const SizedBox(height: 8),
              _row(
                _textField(
                  _headerFilename,
                  'header filename',
                  errorText: _filenameError(_headerFilename, const [
                    '.hpp',
                    '.h',
                  ], 'header'),
                ),
                _textField(
                  _cppFilename,
                  'cpp filename',
                  errorText: _filenameError(_cppFilename, const [
                    '.cpp',
                  ], 'cpp'),
                ),
              ),
              const SizedBox(height: 8),
              _row(
                _textField(
                  _initFunc,
                  'init func name',
                  errorText: _identError(_initFunc, 'init func'),
                ),
                _textField(
                  _triggerFunc,
                  'trigger func name',
                  errorText: _identError(_triggerFunc, 'trigger func'),
                ),
              ),
              const SizedBox(height: 8),
              _row(
                _textField(
                  _structName,
                  'struct name',
                  errorText: _identError(_structName, 'struct'),
                ),
                DropdownButtonFormField<String>(
                  isExpanded: true,
                  initialValue: _behaviorType,
                  decoration: const InputDecoration(
                    labelText: 'behavior type',
                    isDense: true,
                  ),
                  items: [
                    for (var i = 0; i < udoBehaviorTypes.length; i++)
                      DropdownMenuItem(
                        value: udoBehaviorTypes[i],
                        child: Text(udoBehaviorLabels[i]),
                      ),
                  ],
                  onChanged: (value) => setState(() {
                    _behaviorType = value ?? 'normal';
                    _unresolvedInitial.removeWhere(
                      (e) => e.startsWith('behavior type'),
                    );
                  }),
                ),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text('always include in build'),
                value: _alwaysIncludeInBuild,
                onChanged: (value) =>
                    setState(() => _alwaysIncludeInBuild = value ?? false),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text('only the inlet #0 triggers'),
                value: _onlyLeftmostInletIsHot,
                onChanged: (value) =>
                    setState(() => _onlyLeftmostInletIsHot = value ?? false),
              ),
              _row(
                DropdownButtonFormField<String>(
                  isExpanded: true,
                  initialValue: _inletSpec,
                  decoration: const InputDecoration(
                    labelText: 'inlet(s)',
                    isDense: true,
                  ),
                  items: [
                    for (final spec in udoInletSpecs)
                      DropdownMenuItem(
                        value: spec,
                        child: Text(_specLabel(spec, 5)),
                      ),
                  ],
                  onChanged: (value) => setState(() {
                    _inletSpec = value ?? '0';
                    _unresolvedInitial.removeWhere(
                      (e) => e.startsWith('inlet count'),
                    );
                  }),
                ),
                DropdownButtonFormField<String>(
                  isExpanded: true,
                  initialValue: _outletSpec,
                  decoration: const InputDecoration(
                    labelText: 'outlet(s)',
                    isDense: true,
                  ),
                  items: [
                    for (final spec in udoOutletSpecs)
                      DropdownMenuItem(
                        value: spec,
                        child: Text(_specLabel(spec, 8)),
                      ),
                  ],
                  onChanged: (value) => setState(() {
                    _outletSpec = value ?? '0';
                    _unresolvedInitial.removeWhere(
                      (e) => e.startsWith('outlet count'),
                    );
                  }),
                ),
              ),
              const SizedBox(height: 8),
              _row(
                DropdownButtonFormField<int>(
                  isExpanded: true,
                  initialValue: _minArgNum,
                  decoration: InputDecoration(
                    labelText: 'min arg num',
                    isDense: true,
                    errorText: _argNumError,
                  ),
                  items: [
                    for (var i = 0; i <= 8; i++)
                      DropdownMenuItem(value: i, child: Text('$i')),
                  ],
                  onChanged: (value) => setState(() {
                    _minArgNum = value ?? 0;
                    _unresolvedInitial.removeWhere(
                      (e) => e.startsWith('arg counts'),
                    );
                  }),
                ),
                DropdownButtonFormField<int>(
                  isExpanded: true,
                  initialValue: _maxArgNum,
                  decoration: InputDecoration(
                    labelText: 'max arg num',
                    isDense: true,
                    errorText: _argNumError,
                  ),
                  items: [
                    for (var i = 0; i <= 8; i++)
                      DropdownMenuItem(value: i, child: Text('$i')),
                  ],
                  onChanged: (value) => setState(() {
                    _maxArgNum = value ?? 0;
                    _unresolvedInitial.removeWhere(
                      (e) => e.startsWith('arg counts'),
                    );
                  }),
                ),
              ),
              _section('Argument Types'),
              _textField(
                _argTypes,
                'argument types',
                errorText: argTypes.error,
                helperText: argTypes.error == null
                    ? 'comma-separated, one per argument: '
                          'int, float, symbol, string (combine with |)'
                    : null,
              ),
              _section('Symbols'),
              _textField(
                _symbols,
                'symbols',
                errorText: symbols.error,
                helperText: symbols.error == null
                    ? 'comma-separated symbol names'
                    : null,
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        TextButton(
          // Java disables OK until the panel is valid.
          onPressed: _valid ? () => Navigator.of(context).pop(_result()) : null,
          child: const Text('OK'),
        ),
      ],
    );
  }
}
