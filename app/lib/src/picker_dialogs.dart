import 'package:flutter/material.dart';

import 'common_dialogs.dart';

/// One row in a picker / manager list.
class PickerItem {
  const PickerItem({
    required this.id,
    required this.label,
    this.detail = '',
    this.versions = const <String>[],
  });
  final String id;
  final String label;
  final String detail;
  final List<String> versions;
}

/// Searchable single-choice list (boards, ports), Java style:
/// current value preselected, OK / Cancel buttons.
Future<PickerItem?> showListPickerDialog(
  BuildContext context, {
  required String title,
  required List<PickerItem> items,
  String emptyMessage = 'Nothing found.',
  String? initialSelectedId,
  String? frameLabel,
}) {
  return showDialog<PickerItem>(
    context: context,
    builder: (context) => _ListPickerDialog(
      title: title,
      items: items,
      emptyMessage: emptyMessage,
      initialSelectedId: initialSelectedId,
      frameLabel: frameLabel,
    ),
  );
}

class _ListPickerDialog extends StatefulWidget {
  const _ListPickerDialog({
    required this.title,
    required this.items,
    required this.emptyMessage,
    this.initialSelectedId,
    this.frameLabel,
  });
  final String title;
  final List<PickerItem> items;
  final String emptyMessage;
  final String? initialSelectedId;
  final String? frameLabel;

  @override
  State<_ListPickerDialog> createState() => _ListPickerDialogState();
}

class _ListPickerDialogState extends State<_ListPickerDialog> {
  String _filter = '';
  PickerItem? _selected;

  @override
  void initState() {
    super.initState();
    // First match wins; duplicate ids must not preselect the
    // last row (L4).
    for (final item in widget.items) {
      if (item.id == widget.initialSelectedId) {
        _selected = item;
        break;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final q = _filter.toLowerCase();
    final visible = widget.items
        .where(
          (i) =>
              q.isEmpty ||
              i.label.toLowerCase().contains(q) ||
              i.detail.toLowerCase().contains(q),
        )
        .toList();
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: dialogContentWidth(context, 560),
        height: dialogContentHeight(context, 440),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.frameLabel != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  widget.frameLabel!,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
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
              child: visible.isEmpty
                  ? Center(child: Text(widget.emptyMessage))
                  : ListView.builder(
                      itemCount: visible.length,
                      itemBuilder: (context, index) {
                        final item = visible[index];
                        return ListTile(
                          dense: true,
                          // Identity, not id: duplicate ids highlight
                          // only the chosen row (L4).
                          selected: identical(_selected, item),
                          title: Text(item.label),
                          subtitle: item.detail.isEmpty
                              ? null
                              : Text(item.detail),
                          onTap: () => setState(() => _selected = item),
                        );
                      },
                    ),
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
          onPressed: _selected == null
              ? null
              : () => Navigator.of(context).pop(_selected),
          child: const Text('OK'),
        ),
      ],
    );
  }
}
