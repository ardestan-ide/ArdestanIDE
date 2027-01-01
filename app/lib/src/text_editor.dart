/// Text editor tab widget: Dart/Flutter port of the Java
/// `org.ardestan.gui.text.TextProgramEditorPanel`, which used
/// RSyntaxTextArea with the C++ syntax style, line numbers enabled
/// and a tab size of 4.
///
/// This file is self-contained (no file I/O): the integrator owns
/// loading/saving and feeds the text in through
/// [TextEditorView.initialText] / [TextEditorView.onChanged].
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Default editor font size, in logical pixels.
const double kTextEditorFontSize = 13;

/// Tab width, in columns (Java `textArea.setTabSize(4)`).
const int kTextEditorTabWidth = 4;

const TextStyle _baseStyle = TextStyle(
  fontFamily: 'Courier New',
  fontFamilyFallback: ['Courier', 'monospace'],
  fontSize: kTextEditorFontSize,
  height: 1.45,
);

// ---------------------------------------------------------------------------
// C++ syntax highlighting
// ---------------------------------------------------------------------------

class _Palette {
  final Color keyword;
  final Color type;
  final Color comment;
  final Color string;
  final Color number;
  final Color preprocessor;
  final Color function;
  final Color constant;

  const _Palette({
    required this.keyword,
    required this.type,
    required this.comment,
    required this.string,
    required this.number,
    required this.preprocessor,
    required this.function,
    required this.constant,
  });

  static const light = _Palette(
    keyword: Color(0xFF0000FF),
    type: Color(0xFF267F99),
    comment: Color(0xFF008000),
    string: Color(0xFFA31515),
    number: Color(0xFF098658),
    preprocessor: Color(0xFFAF00DB),
    function: Color(0xFF795E26),
    constant: Color(0xFF0000FF),
  );

  static const dark = _Palette(
    keyword: Color(0xFFC586C0),
    type: Color(0xFF4EC9B0),
    comment: Color(0xFF6A9955),
    string: Color(0xFFCE9178),
    number: Color(0xFFB5CEA8),
    preprocessor: Color(0xFFC586C0),
    function: Color(0xFFDCDCAA),
    constant: Color(0xFF569CD6),
  );
}

const Set<String> _keywords = {
  'alignas',
  'alignof',
  'asm',
  'auto',
  'break',
  'case',
  'catch',
  'class',
  'concept',
  'const',
  'consteval',
  'constexpr',
  'constinit',
  'continue',
  'co_await',
  'co_return',
  'co_yield',
  'default',
  'delete',
  'do',
  'else',
  'enum',
  'explicit',
  'export',
  'extern',
  'final',
  'for',
  'friend',
  'goto',
  'if',
  'inline',
  'mutable',
  'namespace',
  'new',
  'noexcept',
  'operator',
  'override',
  'private',
  'protected',
  'public',
  'register',
  'requires',
  'return',
  'sizeof',
  'static',
  'static_assert',
  'static_cast',
  'dynamic_cast',
  'reinterpret_cast',
  'const_cast',
  'struct',
  'switch',
  'template',
  'throw',
  'try',
  'typedef',
  'typeid',
  'typename',
  'union',
  'using',
  'virtual',
  'volatile',
  'while',
};

const Set<String> _types = {
  'void', 'bool', 'char', 'wchar_t', 'char8_t', 'char16_t', 'char32_t',
  'short', 'int', 'long', 'float', 'double', 'signed', 'unsigned',
  'size_t', 'ssize_t', 'ptrdiff_t', 'intptr_t', 'uintptr_t',
  'int8_t', 'int16_t', 'int32_t', 'int64_t',
  'uint8_t', 'uint16_t', 'uint32_t', 'uint64_t',
  'int_fast8_t', 'int_fast16_t', 'int_fast32_t', 'int_fast64_t',
  'uint_fast8_t', 'uint_fast16_t', 'uint_fast32_t', 'uint_fast64_t',
  'int_least8_t', 'int_least16_t', 'int_least32_t', 'int_least64_t',
  'uint_least8_t', 'uint_least16_t', 'uint_least32_t', 'uint_least64_t',
  'string',
  // Ardestan framework types, so user-defined object code reads well.
  'ARObject', 'ARValue', 'ARMessageType',
};

const Set<String> _constants = {'true', 'false', 'nullptr', 'NULL', 'this'};

final RegExp _numberRe = RegExp(
  r"0[xX][0-9a-fA-F']+[uUlL]*"
  r"|0[bB][01']+[uUlL]*"
  r"|(?:\d[\d']*)?\.\d[\d']*(?:[eE][+-]?[\d']+)?[fFlL]?"
  r"|\d[\d']*(?:[eE][+-]?[\d']+)?[fFuUlL]*",
);
final RegExp _identRe = RegExp(r'[A-Za-z_][A-Za-z0-9_]*');
final RegExp _rawStringRe = RegExp(r'R"([^()\s\\]{0,16})\(');

/// Highlights C++ [source] as a flat list of child [TextSpan]s whose
/// concatenated text is exactly [source].
///
/// Recognised: preprocessor lines, `//` and `/* */` comments,
/// string/char/raw-string literals, numbers, keywords, built-in and
/// Ardestan types, `true`/`false`/`nullptr`/`NULL`/`this`, and
/// function-call names (an identifier immediately followed by `(`).
/// Everything else inherits [baseStyle].
TextSpan highlightCpp(
  String source, {
  TextStyle? baseStyle,
  Brightness brightness = Brightness.light,
}) {
  final palette = brightness == Brightness.dark
      ? _Palette.dark
      : _Palette.light;
  TextStyle styled(Color color, {bool italic = false}) =>
      TextStyle(color: color, fontStyle: italic ? FontStyle.italic : null);

  final spans = <TextSpan>[];
  var plainStart = 0;
  var i = 0;
  // True while only whitespace has been seen since the last newline,
  // which is where a preprocessor directive may start.
  var atLineStart = true;

  void flushPlain(int end) {
    if (end > plainStart) {
      spans.add(TextSpan(text: source.substring(plainStart, end)));
    }
  }

  void emit(int start, int end, TextStyle style) {
    flushPlain(start);
    spans.add(TextSpan(text: source.substring(start, end), style: style));
    plainStart = end;
  }

  while (i < source.length) {
    final ch = source[i];

    if (ch == '\n') {
      atLineStart = true;
      i++;
      continue;
    }

    // Preprocessor directive: whole line.
    if (ch == '#' && atLineStart) {
      var end = source.indexOf('\n', i);
      if (end == -1) end = source.length;
      emit(i, end, styled(palette.preprocessor));
      i = end;
      continue;
    }

    // Comments.
    if (ch == '/' && i + 1 < source.length && source[i + 1] == '/') {
      var end = source.indexOf('\n', i);
      if (end == -1) end = source.length;
      emit(i, end, styled(palette.comment, italic: true));
      i = end;
      continue;
    }
    if (ch == '/' && i + 1 < source.length && source[i + 1] == '*') {
      final close = source.indexOf('*/', i + 2);
      final end = close == -1 ? source.length : close + 2;
      emit(i, end, styled(palette.comment, italic: true));
      atLineStart = source.substring(i, end).contains('\n')
          ? _onlyWhitespaceSinceNewline(source, end)
          : false;
      i = end;
      continue;
    }

    // Prefixed literals (L8): u8"...", U'...', L"...", uR"..." etc.
    final prefixMatch = RegExp(
      r"""(?:u8|u|U|L)(R?"|')""",
    ).matchAsPrefix(source, i);
    if (prefixMatch != null && (i == 0 || !_isIdentChar(source[i - 1]))) {
      final quoteAt = prefixMatch.end - 1;
      if (source[quoteAt] == '"' && prefixMatch.group(1)!.startsWith('R')) {
        final m = _rawStringRe.matchAsPrefix(source, quoteAt - 1);
        if (m != null) {
          final terminator = ')${m.group(1)}"';
          final close = source.indexOf(terminator, m.end);
          final end = close == -1 ? source.length : close + terminator.length;
          emit(i, end, styled(palette.string));
          atLineStart = false;
          i = end;
          continue;
        }
      }
      final quote = source[quoteAt];
      var end = quoteAt + 1;
      while (end < source.length) {
        final c = source[end];
        if (c == '\\') {
          end += 2;
          continue;
        }
        if (c == quote) {
          end++;
          break;
        }
        if (c == '\n') break;
        end++;
      }
      if (end > source.length) end = source.length;
      if (end > quoteAt + 1 && source[end - 1] == quote) {
        emit(i, end, styled(palette.string));
        atLineStart = false;
        i = end;
        continue;
      }
    }

    // Raw string literal: R"delim( ... )delim"
    if (ch == 'R' && i + 1 < source.length && source[i + 1] == '"') {
      final m = _rawStringRe.matchAsPrefix(source, i);
      if (m != null) {
        final terminator = ')${m.group(1)}"';
        final close = source.indexOf(terminator, m.end);
        final end = close == -1 ? source.length : close + terminator.length;
        emit(i, end, styled(palette.string));
        atLineStart = false;
        i = end;
        continue;
      }
    }

    // String / char literals (single line; an unterminated literal
    // ends at the newline so highlighting recovers on the next line).
    if (ch == '"' || ch == "'") {
      var end = i + 1;
      while (end < source.length) {
        final c = source[end];
        if (c == '\\') {
          end += 2;
          continue;
        }
        if (c == ch) {
          end++;
          break;
        }
        if (c == '\n') break;
        end++;
      }
      if (end > source.length) end = source.length;
      // A lone apostrophe (e.g. in a digit separator handled below, or
      // stray text) is not a char literal unless it closes on the
      // same line; long escapes ('\u1234', '\U0001F600') count (L8).
      if (ch == "'" && (end == i + 1 || source[end - 1] != "'")) {
        atLineStart = false;
        i++;
        continue;
      }
      emit(i, end, styled(palette.string));
      atLineStart = false;
      i = end;
      continue;
    }

    // Numbers. A leading '.' only starts a number before a digit, so
    // member access (a.b) is unaffected.
    if (_isDigit(ch) ||
        (ch == '.' && i + 1 < source.length && _isDigit(source[i + 1]))) {
      final m = _numberRe.matchAsPrefix(source, i);
      if (m != null && m.end > i) {
        emit(i, m.end, styled(palette.number));
        atLineStart = false;
        i = m.end;
        continue;
      }
    }

    // Identifiers: keyword / type / constant / function call.
    if (_isIdentStart(ch)) {
      final m = _identRe.matchAsPrefix(source, i)!;
      final word = m.group(0)!;
      TextStyle? style;
      if (_keywords.contains(word)) {
        style = styled(palette.keyword);
      } else if (_types.contains(word)) {
        style = styled(palette.type);
      } else if (_constants.contains(word)) {
        style = styled(palette.constant);
      } else if (m.end < source.length && source[m.end] == '(') {
        style = styled(palette.function);
      }
      if (style != null) emit(i, m.end, style);
      atLineStart = false;
      i = m.end;
      continue;
    }

    if (ch != ' ' && ch != '\t' && ch != '\r') atLineStart = false;
    i++;
  }
  flushPlain(source.length);

  return TextSpan(style: baseStyle, children: spans);
}

bool _isDigit(String ch) {
  final c = ch.codeUnitAt(0);
  return c >= 0x30 && c <= 0x39;
}

bool _isIdentChar(String ch) {
  final c = ch.codeUnitAt(0);
  return (c >= 0x41 && c <= 0x5A) ||
      (c >= 0x61 && c <= 0x7A) ||
      (c >= 0x30 && c <= 0x39) ||
      c == 0x5F;
}

bool _isIdentStart(String ch) {
  final c = ch.codeUnitAt(0);
  return (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || c == 0x5F;
}

bool _onlyWhitespaceSinceNewline(String source, int end) {
  for (var j = end - 1; j >= 0; j--) {
    final c = source[j];
    if (c == '\n') return true;
    if (c != ' ' && c != '\t' && c != '\r') return false;
  }
  return true;
}

/// [TextEditingController] that renders its text with [highlightCpp].
class _CppHighlightController extends TextEditingController {
  _CppHighlightController({super.text});

  Brightness brightness = Brightness.light;

  // Highlight cache (M18): selection-only rebuilds must not
  // re-highlight the whole file.
  String? _cachedText;
  Brightness? _cachedBrightness;
  TextSpan? _cachedSpan;

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final TextSpan highlighted;
    if (_cachedText == text &&
        _cachedBrightness == brightness &&
        _cachedSpan != null) {
      highlighted = TextSpan(style: style, children: _cachedSpan!.children);
    } else {
      highlighted = highlightCpp(
        text,
        baseStyle: style,
        brightness: brightness,
      );
      _cachedText = text;
      _cachedBrightness = brightness;
      _cachedSpan = highlighted;
    }
    if (!withComposing ||
        !value.composing.isValid ||
        value.composing.isCollapsed) {
      return highlighted;
    }
    // Underline the IME composing range, as the default controller
    // does, by splitting the flat child spans at its boundaries.
    final range = value.composing;
    final children = <TextSpan>[];
    var offset = 0;
    for (final child in highlighted.children ?? const <InlineSpan>[]) {
      if (child is! TextSpan || child.text == null) continue;
      final childText = child.text!;
      final childEnd = offset + childText.length;
      var pos = 0;
      while (pos < childText.length) {
        final abs = offset + pos;
        final inComposing = abs >= range.start && abs < range.end;
        final boundary = inComposing ? range.end : range.start;
        var take = boundary - abs;
        if (take <= 0 || take > childText.length - pos) {
          take = childText.length - pos;
        }
        final piece = childText.substring(pos, pos + take);
        children.add(
          TextSpan(
            text: piece,
            style: inComposing
                ? (child.style ?? const TextStyle()).copyWith(
                    decoration: TextDecoration.underline,
                  )
                : child.style,
          ),
        );
        pos += take;
      }
      offset = childEnd;
    }
    return TextSpan(style: style, children: children);
  }
}

// ---------------------------------------------------------------------------
// Editor widget
// ---------------------------------------------------------------------------

/// A C++ text editor with a line-number gutter, monospace font,
/// tab width [kTextEditorTabWidth] and syntax highlighting.
///
/// The widget is uncontrolled after construction: [initialText] seeds
/// the buffer, edits are reported through [onChanged], and a later
/// change of [initialText] to a value different from the current
/// buffer replaces the buffer (so the parent can load another file
/// into the same tab). Echoing [onChanged]'s value back as
/// [initialText] is a no-op and does not disturb the cursor.
///
/// Tab inserts a real tab character (Java RSyntaxTextArea with
/// tab size 4; UDO source diffs depend on it), Tab with a
/// multi-line selection indents those lines with a tab, and
/// Shift+Tab dedents the selected lines (one tab, or up to 4
/// spaces), instead of moving focus. Existing tab characters in
/// the text are kept as-is (their rendered width is the platform
/// font's, not exactly 4 columns). Code folding (Java
/// setCodeFoldingEnabled) is not implemented; it is a documented
/// divergence only.
class TextEditorView extends StatefulWidget {
  const TextEditorView({
    super.key,
    required this.initialText,
    required this.onChanged,
    this.readOnly = false,
    this.fontSize = kTextEditorFontSize,
  });

  final String initialText;
  final ValueChanged<String> onChanged;
  final bool readOnly;
  final double fontSize;

  @override
  State<TextEditorView> createState() => _TextEditorViewState();
}

class _TextEditorViewState extends State<TextEditorView> {
  late final _CppHighlightController _controller;
  final ScrollController _editorScroll = ScrollController();
  final ScrollController _gutterScroll = ScrollController();
  final ScrollController _horizontalScroll = ScrollController();

  /// CRLF/CR files are normalised to LF on load (L8), so line
  /// measurement and later edits do not mix endings; saving
  /// writes LF.
  static String normalizeNewlines(String text) =>
      text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  bool _syncingScroll = false;

  // Cache for the O(n) scans done in build, keyed by the text itself.
  String? _cachedText;
  int _cachedLineCount = 1;
  int _cachedLongestLine = 0;

  @override
  void initState() {
    super.initState();
    _controller = _CppHighlightController(
      text: normalizeNewlines(widget.initialText),
    );
    _controller.addListener(_onControllerChanged);
    _editorScroll.addListener(() => _syncScroll(_editorScroll, _gutterScroll));
    _gutterScroll.addListener(() => _syncScroll(_gutterScroll, _editorScroll));
  }

  @override
  void didUpdateWidget(TextEditorView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final normalized = normalizeNewlines(widget.initialText);
    if (normalized != normalizeNewlines(oldWidget.initialText) &&
        normalized != _controller.text) {
      _controller.value = TextEditingValue(
        text: normalized,
        selection: const TextSelection.collapsed(offset: 0),
      );
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_onControllerChanged);
    _controller.dispose();
    _editorScroll.dispose();
    _gutterScroll.dispose();
    _horizontalScroll.dispose();
    super.dispose();
  }

  double _lastCharWidth = 8;

  void _onControllerChanged() {
    // Rebuild for the gutter (line count / current line) and the
    // horizontal extent. Selection-only changes also land here.
    if (mounted) setState(() {});
    // Keep the cursor horizontally visible (L8).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_horizontalScroll.hasClients) return;
      final selection = _controller.selection;
      if (!selection.isValid) return;
      final text = _controller.text;
      final offset = selection.extentOffset.clamp(0, text.length);
      final lineStart = _lineStart(text, offset);
      var column = 0;
      for (var i = lineStart; i < offset; i++) {
        column += text[i] == '\t'
            ? kTextEditorTabWidth - (column % kTextEditorTabWidth)
            : 1;
      }
      final cursorX = 8 + column * _lastCharWidth;
      final position = _horizontalScroll.position;
      final viewport = position.viewportDimension;
      if (cursorX < position.pixels + 16) {
        _horizontalScroll.jumpTo(
          (cursorX - 16).clamp(
            position.minScrollExtent,
            position.maxScrollExtent,
          ),
        );
      } else if (cursorX > position.pixels + viewport - 16) {
        _horizontalScroll.jumpTo(
          (cursorX - viewport + 32).clamp(
            position.minScrollExtent,
            position.maxScrollExtent,
          ),
        );
      }
    });
  }

  void _syncScroll(ScrollController from, ScrollController to) {
    if (_syncingScroll || !from.hasClients || !to.hasClients) return;
    final target = from.offset.clamp(
      to.position.minScrollExtent,
      to.position.maxScrollExtent,
    );
    if ((to.offset - target).abs() < 0.5) return;
    _syncingScroll = true;
    to.jumpTo(target);
    _syncingScroll = false;
  }

  ({int lineCount, int longestLine}) _measure(String text) {
    if (_cachedText == text) {
      return (lineCount: _cachedLineCount, longestLine: _cachedLongestLine);
    }
    var lines = 1;
    var longest = 0;
    var current = 0;
    for (var i = 0; i < text.length; i++) {
      final ch = text[i];
      if (ch == '\n') {
        lines++;
        if (current > longest) longest = current;
        current = 0;
      } else if (ch == '\t') {
        current += kTextEditorTabWidth - (current % kTextEditorTabWidth);
      } else if (ch == '\r') {
        // Not a column (L8).
      } else {
        current++;
      }
    }
    if (current > longest) longest = current;
    _cachedText = text;
    _cachedLineCount = lines;
    _cachedLongestLine = longest;
    return (lineCount: lines, longestLine: longest);
  }

  int get _currentLine {
    final selection = _controller.selection;
    if (!selection.isValid) return 0;
    final offset = selection.baseOffset.clamp(0, _controller.text.length);
    return '\n'.allMatches(_controller.text.substring(0, offset)).length;
  }

  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    if (widget.readOnly) return KeyEventResult.ignored;
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey != LogicalKeyboardKey.tab) {
      return KeyEventResult.ignored;
    }
    final shift = HardwareKeyboard.instance.isShiftPressed;
    if (shift) {
      _dedent();
    } else {
      _insertTab();
    }
    return KeyEventResult.handled;
  }

  static int _lineStart(String text, int offset) =>
      offset <= 0 ? 0 : text.lastIndexOf('\n', offset - 1) + 1;

  void _applyEdit(TextEditingValue value) {
    _controller.value = value;
    widget.onChanged(value.text);
  }

  void _insertTab() {
    final text = _controller.text;
    final selection = _controller.selection;
    final start = selection.isValid ? selection.start : text.length;
    final end = selection.isValid ? selection.end : text.length;
    // Tab with a multi-line selection indents those lines
    // instead of replacing the selection (L8).
    if (selection.isValid &&
        !selection.isCollapsed &&
        text.substring(start, end).contains('\n')) {
      _indent();
      return;
    }
    final newText = text.replaceRange(start, end, '\t');
    _applyEdit(
      TextEditingValue(
        text: newText,
        selection: TextSelection.collapsed(offset: start + 1),
      ),
    );
  }

  void _indent() {
    final text = _controller.text;
    final selection = _controller.selection;
    if (!selection.isValid) return;
    final firstLineStart = _lineStart(text, selection.start);
    var selEnd = selection.end;
    if (selEnd > selection.start && selEnd > 0 && text[selEnd - 1] == '\n') {
      selEnd--;
    }
    const indent = '\t';
    final buffer = StringBuffer(text.substring(0, firstLineStart));
    var addedBeforeStart = 0;
    var addedTotal = 0;
    var pos = firstLineStart;
    var first = true;
    while (pos <= selEnd && pos <= text.length) {
      buffer.write(indent);
      if (first) addedBeforeStart = indent.length;
      first = false;
      addedTotal += indent.length;
      final newline = text.indexOf('\n', pos);
      if (newline == -1) {
        buffer.write(text.substring(pos));
        pos = text.length + 1;
        break;
      }
      buffer.write(text.substring(pos, newline + 1));
      pos = newline + 1;
      if (pos > selEnd) break;
    }
    if (pos <= text.length) buffer.write(text.substring(pos));
    final newText = buffer.toString();
    _applyEdit(
      TextEditingValue(
        text: newText,
        selection: TextSelection(
          baseOffset: selection.start + addedBeforeStart,
          extentOffset: selection.end + addedTotal,
        ),
      ),
    );
  }

  void _dedent() {
    final text = _controller.text;
    final selection = _controller.selection;
    if (!selection.isValid) return;
    final firstLineStart = _lineStart(text, selection.start);
    // Lines touched by the selection; a selection ending exactly at a
    // line start does not touch that last line.
    var selEnd = selection.end;
    if (selEnd > selection.start && selEnd > 0 && text[selEnd - 1] == '\n') {
      selEnd--;
    }
    final buffer = StringBuffer(text.substring(0, firstLineStart));
    var removedBeforeStart = 0;
    var removedTotal = 0;
    var pos = firstLineStart;
    var first = true;
    while (pos <= selEnd && pos <= text.length) {
      var remove = 0;
      if (pos < text.length && text[pos] == '\t') {
        remove = 1;
      } else {
        while (remove < kTextEditorTabWidth &&
            pos + remove < text.length &&
            text[pos + remove] == ' ') {
          remove++;
        }
      }
      if (first) removedBeforeStart = remove;
      first = false;
      removedTotal += remove;
      final newline = text.indexOf('\n', pos);
      if (newline == -1) {
        buffer.write(text.substring(pos + remove));
        pos = text.length + 1;
        break;
      }
      buffer.write(text.substring(pos + remove, newline + 1));
      pos = newline + 1;
      if (pos > selEnd) break;
    }
    if (pos <= text.length) buffer.write(text.substring(pos));
    if (removedTotal == 0) return;
    final newText = buffer.toString();
    final newStart = (selection.start - removedBeforeStart).clamp(
      firstLineStart,
      newText.length,
    );
    final newEnd = (selection.end - removedTotal).clamp(
      newStart,
      newText.length,
    );
    _applyEdit(
      TextEditingValue(
        text: newText,
        selection: TextSelection(baseOffset: newStart, extentOffset: newEnd),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    _controller.brightness = theme.brightness;
    final style = _baseStyle.copyWith(
      fontSize: widget.fontSize,
      color: theme.colorScheme.onSurface,
    );
    final lineHeight = widget.fontSize * (style.height ?? 1.45);
    final measured = _measure(_controller.text);
    final digits = measured.lineCount.toString().length;
    // Monospace advance width, measured from the actual font.
    final charWidth = _charWidth(style);
    _lastCharWidth = charWidth;
    final gutterWidth = digits * charWidth + 16;
    final currentLine = _currentLine;

    return LayoutBuilder(
      builder: (context, constraints) {
        final height = constraints.hasBoundedHeight
            ? constraints.maxHeight
            : 320.0;
        final width = constraints.hasBoundedWidth
            ? constraints.maxWidth
            : 640.0;
        final editorViewportWidth = width - gutterWidth - 1;
        final contentWidth = (measured.longestLine + 2) * charWidth + 16;
        final editorWidth = contentWidth > editorViewportWidth
            ? contentWidth
            : editorViewportWidth;

        final gutterStyle = style.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        );
        final gutter = SizedBox(
          width: gutterWidth,
          height: height,
          // Virtualized gutter (M18): one Text per line in a
          // Column janked on thousand-line files.
          child: ListView.builder(
            controller: _gutterScroll,
            padding: const EdgeInsets.only(top: 8, bottom: 8),
            itemCount: measured.lineCount,
            itemExtent: lineHeight,
            itemBuilder: (context, line) => Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Text(
                '${line + 1}',
                textAlign: TextAlign.right,
                style: line == currentLine
                    ? gutterStyle.copyWith(
                        color: theme.colorScheme.onSurface,
                        fontWeight: FontWeight.bold,
                      )
                    : gutterStyle,
                strutStyle: StrutStyle(
                  fontSize: widget.fontSize,
                  height: style.height,
                  forceStrutHeight: true,
                ),
              ),
            ),
          ),
        );

        final editor = SizedBox(
          width: editorViewportWidth,
          height: height,
          child: SingleChildScrollView(
            controller: _horizontalScroll,
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: editorWidth,
              height: height,
              child: Focus(
                onKeyEvent: _onKeyEvent,
                child: TextField(
                  controller: _controller,
                  scrollController: _editorScroll,
                  readOnly: widget.readOnly,
                  expands: true,
                  maxLines: null,
                  minLines: null,
                  style: style,
                  strutStyle: StrutStyle(
                    fontSize: widget.fontSize,
                    height: style.height,
                    forceStrutHeight: true,
                  ),
                  cursorColor: theme.colorScheme.primary,
                  decoration: const InputDecoration(
                    border: InputBorder.none,
                    isDense: true,
                    contentPadding: EdgeInsets.all(8),
                  ),
                  onChanged: widget.onChanged,
                ),
              ),
            ),
          ),
        );

        return Container(
          width: width,
          height: height,
          color: theme.colorScheme.surface,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              gutter,
              VerticalDivider(
                width: 1,
                thickness: 1,
                color: theme.dividerColor,
              ),
              editor,
            ],
          ),
        );
      },
    );
  }

  double _charWidth(TextStyle style) {
    final painter = TextPainter(
      text: TextSpan(text: '0000000000', style: style),
      textDirection: TextDirection.ltr,
    )..layout();
    final width = painter.width / 10;
    painter.dispose();
    return width > 0 ? width : widget.fontSize * 0.6;
  }
}
