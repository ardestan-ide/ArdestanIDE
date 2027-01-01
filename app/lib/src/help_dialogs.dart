import 'package:flutter/material.dart';

import 'common_dialogs.dart';

enum ObjectListAction { openHelp, insert }

/// Help > Search Objects... Returns the chosen class, action and
/// the dialog size (persisted via dialogSizes, L5).
Future<({String className, ObjectListAction action, Size size})?>
showListAllObjectsDialog(
  BuildContext context, {
  required List<String> classNames,
  Size? initialSize,
}) {
  return showDialog<({String className, ObjectListAction action, Size size})>(
    context: context,
    builder: (context) =>
        _ListAllObjectsDialog(classNames: classNames, initialSize: initialSize),
  );
}

class _ListAllObjectsDialog extends StatefulWidget {
  const _ListAllObjectsDialog({required this.classNames, this.initialSize});
  final List<String> classNames;
  final Size? initialSize;

  @override
  State<_ListAllObjectsDialog> createState() => _ListAllObjectsDialogState();
}

class _ListAllObjectsDialogState extends State<_ListAllObjectsDialog> {
  String _filter = '';
  late Size _size = widget.initialSize ?? const Size(520, 460);

  void _pop(String name, ObjectListAction action) =>
      Navigator.of(context).pop((className: name, action: action, size: _size));

  @override
  Widget build(BuildContext context) {
    final q = _filter.toLowerCase();
    final visible = widget.classNames
        .where((n) => q.isEmpty || n.toLowerCase().contains(q))
        .toList();
    return AlertDialog(
      title: const Text('Search Objects'),
      content: SizedBox(
        width: dialogContentWidth(context, _size.width),
        height: dialogContentHeight(context, _size.height),
        child: Column(
          children: [
            TextField(
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Filter',
                prefixIcon: Icon(Icons.search),
                border: OutlineInputBorder(),
              ),
              onChanged: (v) => setState(() => _filter = v),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: ListView.builder(
                itemCount: visible.length,
                itemBuilder: (context, index) {
                  final name = visible[index];
                  return ListTile(
                    dense: true,
                    title: Text(
                      name,
                      style: const TextStyle(fontFamily: 'monospace'),
                    ),
                    subtitle: const Text('Tap: open help patch'),
                    trailing: IconButton(
                      icon: const Icon(Icons.add_box_outlined),
                      tooltip: 'Insert object box',
                      onPressed: () => _pop(name, ObjectListAction.insert),
                    ),
                    onTap: () => _pop(name, ObjectListAction.openHelp),
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actions: [
        // Drag to resize; the size is persisted on close (L5).
        GestureDetector(
          key: const ValueKey('listAllObjectsResize'),
          onPanUpdate: (details) => setState(() {
            _size = Size(
              (_size.width + details.delta.dx).clamp(320.0, 1600.0),
              (_size.height + details.delta.dy).clamp(280.0, 1200.0),
            );
          }),
          child: const Padding(
            padding: EdgeInsets.all(8),
            child: Icon(Icons.open_in_full, size: 16),
          ),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

Future<void> showArdestanAboutDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('About Ardestan IDE'),
      content: const SingleChildScrollView(
        child: Text(
          'Ardestan IDE\n'
          'Version 1.0.0\n'
          'Copyright (c) 2020-2027 Hiroki Nishino. '
          'All Rights Reserved.\n\n'
          'A Pd/Max-style visual patching IDE for Arduino/ESP32.\n\n'
          'Third-party components (see THIRD-PARTY-NOTICES.md):\n'
          '- arduino-cli (Arduino SA, GPL-3.0; invoked as a '
          'separate program)\n'
          '- Flutter / Dart (Google, BSD-3-Clause)\n'
          '- ffi package (Dart project, BSD-3-Clause)\n'
          '- pdfrx_engine / pdfium_dart (Takashi Kawasaki, MIT) '
          'and PDFium (Chromium project, BSD-3-Clause), for '
          'in-tab PDF rendering\n\n'
          'The legacy Java version additionally uses Gson '
          '(Apache-2.0), jSerialComm (LGPL), RSyntaxTextArea '
          '(BSD-3-Clause), Apache Commons Lang (Apache-2.0), '
          'and DnDTabbedPane (MIT).',
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    ),
  );
}
