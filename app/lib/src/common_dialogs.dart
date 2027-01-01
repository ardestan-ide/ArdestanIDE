import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Dialog content width capped to the window (L2: fixed-size
/// dialogs overflowed small windows).
double dialogContentWidth(BuildContext context, double desired) =>
    math.min(desired, math.max(240.0, MediaQuery.sizeOf(context).width - 140));

/// Dialog content height capped to the window (L2).
double dialogContentHeight(BuildContext context, double desired) =>
    math.min(desired, math.max(200.0, MediaQuery.sizeOf(context).height - 220));

/// Text entry for object box / comment editing.
Future<String?> showTextDialog(
  BuildContext context, {
  required String title,
  required String label,
  String initial = '',
  String? hint,
  String confirmLabel = 'OK',
  bool multiline = false,
  bool trimInput = true,
}) {
  return showDialog<String>(
    context: context,
    builder: (context) => _TextEntryDialog(
      title: title,
      label: label,
      initial: initial,
      hint: hint,
      confirmLabel: confirmLabel,
      multiline: multiline,
      trimInput: trimInput,
    ),
  );
}

class _TextEntryDialog extends StatefulWidget {
  const _TextEntryDialog({
    required this.title,
    required this.label,
    required this.initial,
    required this.confirmLabel,
    this.hint,
    this.multiline = false,
    this.trimInput = true,
  });

  final String title;
  final String label;
  final String initial;
  final String? hint;
  final String confirmLabel;
  final bool multiline;
  final bool trimInput;

  @override
  State<_TextEntryDialog> createState() => _TextEntryDialogState();
}

class _TextEntryDialogState extends State<_TextEntryDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() => Navigator.of(
    context,
  ).pop(widget.trimInput ? _controller.text.trim() : _controller.text);

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        // Responsive width (L2): never wider than the window.
        width: dialogContentWidth(context, 520),
        child: TextField(
          controller: _controller,
          autofocus: true,
          maxLines: widget.multiline ? 5 : 1,
          decoration: InputDecoration(
            labelText: widget.label,
            hintText: widget.hint,
            border: const OutlineInputBorder(),
          ),
          onSubmitted: widget.multiline ? null : (_) => _submit(),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: Text(widget.confirmLabel)),
      ],
    );
  }
}

Future<bool> showConfirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = 'OK',
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: dialogContentWidth(context, 520),
          maxHeight: dialogContentHeight(context, 400),
        ),
        child: SingleChildScrollView(child: Text(message)),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return result ?? false;
}

enum SaveChangesChoice { save, dontSave, cancel }

/// Save / Don't Save / Cancel prompt for unsaved changes.
Future<SaveChangesChoice> showSaveChangesDialog(
  BuildContext context, {
  required List<String> fileNames,
}) async {
  final result = await showDialog<SaveChangesChoice>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Unsaved changes'),
      content: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: dialogContentWidth(context, 520),
          maxHeight: dialogContentHeight(context, 400),
        ),
        child: SingleChildScrollView(
          child: Text(
            'The following file(s) have unsaved changes:\n'
            '${fileNames.join('\n')}\n\nSave them?',
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(SaveChangesChoice.cancel),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () =>
              Navigator.of(context).pop(SaveChangesChoice.dontSave),
          child: const Text("Don't Save"),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(SaveChangesChoice.save),
          child: const Text('Save'),
        ),
      ],
    ),
  );
  return result ?? SaveChangesChoice.cancel;
}
