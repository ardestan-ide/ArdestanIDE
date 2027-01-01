import 'package:ardestan/ardestan.dart';
import 'package:flutter/material.dart';

import 'common_dialogs.dart';

/// Compile Options dialog (Java): PROGMEM flags only.
Future<ProjectSettings?> showProjectSettingsDialog(
  BuildContext context, {
  required ProjectSettings initial,
}) {
  return showDialog<ProjectSettings>(
    context: context,
    builder: (context) => _ProjectSettingsDialog(initial: initial),
  );
}

class _ProjectSettingsDialog extends StatefulWidget {
  const _ProjectSettingsDialog({required this.initial});
  final ProjectSettings initial;

  @override
  State<_ProjectSettingsDialog> createState() => _ProjectSettingsDialogState();
}

class _ProjectSettingsDialogState extends State<_ProjectSettingsDialog> {
  late bool _progmemConnections = widget.initial.usePROGMEMforConnections;
  late bool _progmemOutlets = widget.initial.usePROGMEMforOutlets;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Compile Options'),
      content: SizedBox(
        width: dialogContentWidth(context, 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'PROGMEM',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Use PROGMEM for outlets'),
              value: _progmemOutlets,
              onChanged: (v) => setState(() => _progmemOutlets = v ?? false),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Use PROGMEM for connections'),
              value: _progmemConnections,
              onChanged: (v) =>
                  setState(() => _progmemConnections = v ?? false),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(
            ProjectSettings(
              boardName: widget.initial.boardName,
              fqbn: widget.initial.fqbn,
              portName: widget.initial.portName,
              usePROGMEMforConnections: _progmemConnections,
              usePROGMEMforOutlets: _progmemOutlets,
            ),
          ),
          child: const Text('OK'),
        ),
      ],
    );
  }
}
