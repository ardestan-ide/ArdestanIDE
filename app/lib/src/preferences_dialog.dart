import 'package:flutter/material.dart';

import 'dialogs.dart';

/// Parses the Preferences additional-URLs field: one URL per row,
/// split on newline only (Java PreferencesDialog), so a URL
/// containing a comma stays a single entry. Blank rows dropped,
/// surrounding whitespace trimmed.
List<String> parseAdditionalUrls(String text) =>
    text.split('\n').map((u) => u.trim()).where((u) => u.isNotEmpty).toList();

/// File > Preferences dialog: arduino-cli executable path and
/// additional board-manager URLs (one per row). Pops with a
/// `(cli, urls)` record, or null on Cancel.
class PreferencesDialog extends StatefulWidget {
  const PreferencesDialog({
    super.key,
    required this.cliPath,
    required this.additionalUrls,
  });
  final String cliPath;
  final String additionalUrls;

  @override
  State<PreferencesDialog> createState() => _PreferencesDialogState();
}

class _PreferencesDialogState extends State<PreferencesDialog> {
  late final TextEditingController _cli = TextEditingController(
    text: widget.cliPath,
  );
  late final TextEditingController _urls = TextEditingController(
    text: widget.additionalUrls,
  );

  @override
  void dispose() {
    _cli.dispose();
    _urls.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Preferences'),
      content: SizedBox(
        width: dialogContentWidth(context, 520),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _cli,
                      autofocus: true,
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 13,
                      ),
                      decoration: const InputDecoration(
                        labelText:
                            'arduino-cli executable (name on PATH or full path)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.tonal(
                    onPressed: () async {
                      final path = await showPathDialog(
                        context,
                        title: 'Select arduino-cli',
                        label: 'arduino-cli executable',
                        initial: _cli.text,
                        confirmLabel: 'Select',
                        extensions: const ['exe'],
                      );
                      if (path != null) _cli.text = path;
                    },
                    child: const Text('Browse...'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _urls,
                maxLines: 5,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
                decoration: const InputDecoration(
                  labelText: 'Enter Additional URLs (one for each row).',
                  border: OutlineInputBorder(),
                ),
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
        FilledButton(
          onPressed: () =>
              Navigator.of(context).pop((cli: _cli.text, urls: _urls.text)),
          child: const Text('OK'),
        ),
      ],
    );
  }
}
