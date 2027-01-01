import 'package:ardestan/ardestan.dart';
import 'package:flutter/material.dart';

import 'common_dialogs.dart';
import 'system_fonts.dart';

/// Comment box dialog (Java CommentBoxDialog): text, font name,
/// font size, color preset + RGB. The font list is every system
/// font family (Java `getAllFonts()`; see system_fonts.dart),
/// loaded asynchronously: the logical fallback names show first
/// and are replaced by the enumerated list when it arrives, so
/// the dialog never blocks on a font-directory scan.
/// [fontNamesLoader] is injectable for tests.
Future<ArComment?> showCommentBoxDialog(
  BuildContext context, {
  required ArComment initial,
  Future<List<String>> Function()? fontNamesLoader,
}) {
  return showDialog<ArComment>(
    context: context,
    builder: (context) =>
        _CommentBoxDialog(initial: initial, fontNamesLoader: fontNamesLoader),
  );
}

class _CommentBoxDialog extends StatefulWidget {
  const _CommentBoxDialog({required this.initial, this.fontNamesLoader});
  final ArComment initial;
  final Future<List<String>> Function()? fontNamesLoader;

  @override
  State<_CommentBoxDialog> createState() => _CommentBoxDialogState();
}

class _CommentBoxDialogState extends State<_CommentBoxDialog> {
  late final TextEditingController _text = TextEditingController(
    text: widget.initial.comment,
  );
  late String _fontName = widget.initial.fontName;
  // Preserve a fractional size exactly (M16: 14.6 used to be
  // rounded to 15 even without edits).
  late final TextEditingController _fontSize = TextEditingController(
    text: _formatSize(widget.initial.fontSize),
  );

  static String _formatSize(double size) {
    if (!size.isFinite) return '14';
    final text = size.toString();
    return text.endsWith('.0') ? text.substring(0, text.length - 2) : text;
  }

  String? _error;
  late final TextEditingController _r = TextEditingController(
    text: '${widget.initial.r}',
  );
  late final TextEditingController _g = TextEditingController(
    text: '${widget.initial.g}',
  );
  late final TextEditingController _b = TextEditingController(
    text: '${widget.initial.b}',
  );

  List<String> _fonts = fallbackCommentFonts;

  @override
  void initState() {
    super.initState();
    final loader = widget.fontNamesLoader ?? enumerateSystemFontFamilies;
    loader().then((names) {
      if (!mounted || names.isEmpty) return;
      setState(() => _fonts = names);
    }, onError: (_) {});
  }

  /// Java CommentBoxDialog colour list, in order, with the AWT
  /// `Color` values. 'user defined' has no preset value: in Java
  /// selecting it leaves the RGB fields untouched (it is the name
  /// shown when the RGB value matches no preset), so its chip is
  /// a no-op here. There is no 'red' preset in Java; an existing
  /// red comment still displays and round-trips through the RGB
  /// fields.
  static const _presets = <String, (int, int, int)?>{
    'user defined': null,
    'black': (0, 0, 0),
    'blue': (0, 0, 255),
    'cyan': (0, 255, 255),
    'dark gray': (64, 64, 64),
    'gray': (128, 128, 128),
    'green': (0, 255, 0),
    'light gray': (192, 192, 192),
    'magenta': (255, 0, 255),
    'orange': (255, 200, 0),
    'pink': (255, 175, 175),
    'white': (255, 255, 255),
    'yellow': (255, 255, 0),
  };

  @override
  void dispose() {
    _text.dispose();
    _fontSize.dispose();
    _r.dispose();
    _g.dispose();
    _b.dispose();
    super.dispose();
  }

  int? _parse255(TextEditingController c) {
    final value = int.tryParse(c.text.trim());
    if (value == null || value < 0 || value > 255) return null;
    return value;
  }

  void _submit() {
    final size = double.tryParse(_fontSize.text.trim());
    final r = _parse255(_r);
    final g = _parse255(_g);
    final b = _parse255(_b);
    // Java: any positive double is accepted, <= 0 becomes the
    // default 14; only a non-number (incl. NaN/Infinity) is an
    // inline error. Invalid RGB likewise (M16).
    if (size == null || !size.isFinite) {
      setState(() => _error = 'Font size must be a number.');
      return;
    }
    if (r == null || g == null || b == null) {
      setState(() => _error = 'R, G and B must be integers from 0 to 255.');
      return;
    }
    final text = _text.text.trim().isEmpty
        ? 'Enter your text here.'
        : _text.text;
    Navigator.of(context).pop(
      ArComment(
        x: widget.initial.x,
        y: widget.initial.y,
        comment: text,
        fontName: _fontName,
        fontSize: size <= 0 ? 14 : size,
        r: r,
        g: g,
        b: b,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Comment Box'),
      content: SizedBox(
        width: dialogContentWidth(context, 520),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _text,
                autofocus: true,
                maxLines: 5,
                decoration: const InputDecoration(
                  labelText: 'Comment',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Headings: start a line with "# " (title), '
                '"## " or "### ". Headings draw bold and larger; '
                'the marker itself is not drawn.',
                style: TextStyle(fontSize: 12),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      isExpanded: true,
                      // An unknown stored font stays selectable and
                      // shown as itself (M16 UI/result agreement).
                      initialValue: _fontName,
                      decoration: const InputDecoration(
                        labelText: 'Font',
                        border: OutlineInputBorder(),
                      ),
                      items: [
                        // An unknown stored font stays selectable
                        // and shown as itself (M16 UI/result
                        // agreement), ahead of the system list.
                        if (!_fonts.contains(_fontName))
                          DropdownMenuItem(
                            value: _fontName,
                            child: Text(_fontName),
                          ),
                        for (final f in _fonts)
                          DropdownMenuItem(value: f, child: Text(f)),
                      ],
                      onChanged: (v) =>
                          setState(() => _fontName = v ?? 'Courier'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 110,
                    child: TextField(
                      controller: _fontSize,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Font size',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 6,
                children: [
                  for (final entry in _presets.entries)
                    ActionChip(
                      label: Text(entry.key),
                      onPressed: () => setState(() {
                        final preset = entry.value;
                        if (preset == null) return; // user defined
                        _r.text = '${preset.$1}';
                        _g.text = '${preset.$2}';
                        _b.text = '${preset.$3}';
                      }),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  for (final (label, controller) in [
                    ('R', _r),
                    ('G', _g),
                    ('B', _b),
                  ]) ...[
                    Expanded(
                      child: TextField(
                        controller: controller,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          labelText: label,
                          border: const OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                ],
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: const Text('OK')),
      ],
    );
  }
}
