import 'package:ardestan/ardestan.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'editor_state.dart';

/// The Layers tab in the left sidebar, next to the Project
/// Explorer: every drawable element of the current patch --
/// object boxes, images, comments, buttons and wires --
/// listed
/// top-to-bottom from frontmost to backmost (effective z,
/// then the kind/index tie-breaks of [ArProgram.layerOrder]).
///
/// Clicking a row selects the element on the canvas (the two
/// views share [EditorController]'s selection, so selecting
/// on the canvas highlights the row and vice versa);
/// Shift-click (or Ctrl/Cmd-click) toggles an element in the
/// selection. Dragging a row up or down restacks the patch:
/// the drop rewrites every element's z to normalized spaced
/// values (see [ArProgram.reorderLayers]), undoably. One row
/// moves at a time; a multi-selection keeps its highlight but
/// does not move as a block.
class LayersPane extends StatelessWidget {
  const LayersPane({
    super.key,
    required this.controller,
    this.onBeforeInteract,
  });

  final EditorController controller;

  /// Called on pointer-down on a row, before selection or a
  /// drag starts, so the window can commit any inline canvas
  /// editing first (the new/edited box then appears in the
  /// list with its final text, and row indices are settled
  /// before a drag begins).
  final VoidCallback? onBeforeInteract;

  static IconData _iconFor(ArLayerKind kind) => switch (kind) {
    ArLayerKind.instance => Icons.crop_landscape,
    ArLayerKind.image => Icons.image_outlined,
    ArLayerKind.comment => Icons.text_fields,
    ArLayerKind.button => Icons.smart_button_outlined,
    ArLayerKind.connection => Icons.cable,
  };

  static String _kindName(ArLayerKind kind) => switch (kind) {
    ArLayerKind.instance => 'object',
    ArLayerKind.image => 'image',
    ArLayerKind.comment => 'comment',
    ArLayerKind.button => 'button',
    ArLayerKind.connection => 'wire',
  };

  /// Effective z for the row's trailing label: `200`, `100.5`,
  /// never `200.0`.
  static String _formatZ(double z) {
    if (z == z.roundToDouble() && z.abs() < 1e15) {
      return z.toInt().toString();
    }
    return z.toString();
  }

  bool get _toggleModifier =>
      HardwareKeyboard.instance.isShiftPressed ||
      HardwareKeyboard.instance.isControlPressed ||
      HardwareKeyboard.instance.isMetaPressed;

  void _onReorderStart(int index) {
    // Dragging an unselected row selects it first, as grabbing
    // an element on the canvas does; dragging a row that is
    // already in a (multi-)selection leaves the selection
    // alone.
    final items = controller.layerItemsFrontToBack;
    if (index < 0 || index >= items.length) return;
    if (!controller.isLayerSelected(items[index].ref)) {
      controller.selectLayer(items[index].ref);
    }
  }

  void _onReorder(int oldIndex, int newIndex) {
    final refs = <ArLayerRef>[
      for (final item in controller.layerItemsFrontToBack) item.ref,
    ];
    if (oldIndex < 0 || oldIndex >= refs.length) return;
    // ReorderableListView reports newIndex as the insertion
    // point in the list still containing the dragged row.
    if (newIndex > oldIndex) newIndex--;
    final moved = refs.removeAt(oldIndex);
    refs.insert(newIndex.clamp(0, refs.length), moved);
    controller.reorderLayers(refs);
  }

  Widget _emptyMessage(String text) {
    return Container(
      color: Colors.white,
      alignment: Alignment.center,
      padding: const EdgeInsets.all(12),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: const TextStyle(color: Color(0xFF808080), fontSize: 12),
      ),
    );
  }

  Widget _row(ArLayerItem item, int index) {
    final selected = controller.isLayerSelected(item.ref);
    final label = controller.layerLabel(item);
    return ReorderableDragStartListener(
      key: ValueKey<ArLayerRef>(item.ref),
      index: index,
      child: Semantics(
        button: true,
        selected: selected,
        label: '${_kindName(item.kind)}: $label',
        child: InkWell(
          onTapDown: (_) => onBeforeInteract?.call(),
          onTap: () =>
              controller.selectLayer(item.ref, toggle: _toggleModifier),
          child: Container(
            key: ValueKey<String>('layer-row-${item.kind.name}-${item.index}'),
            decoration: BoxDecoration(
              color: selected ? const Color(0xFFD6DEFF) : Colors.white,
              border: Border(
                left: BorderSide(
                  color: selected
                      ? const Color(0xFF2046F0)
                      : Colors.transparent,
                  width: 3,
                ),
                bottom: const BorderSide(color: Color(0xFFEEF1F1)),
              ),
            ),
            padding: const EdgeInsets.only(
              left: 5,
              right: 2,
              top: 5,
              bottom: 5,
            ),
            child: Row(
              children: [
                Icon(
                  _iconFor(item.kind),
                  size: 16,
                  color: selected
                      ? const Color(0xFF2046F0)
                      : const Color(0xFF616161),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Tooltip(
                    message: label,
                    waitDuration: const Duration(milliseconds: 600),
                    child: Text(
                      label,
                      overflow: TextOverflow.ellipsis,
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: selected
                            ? FontWeight.bold
                            : FontWeight.normal,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                Text(
                  'z ${_formatZ(item.effectiveZ)}',
                  style: const TextStyle(
                    fontSize: 10,
                    color: Color(0xFF808080),
                  ),
                ),
                const Tooltip(
                  message: 'Drag to reorder',
                  child: Icon(
                    Icons.drag_handle,
                    size: 18,
                    color: Color(0xFF9E9E9E),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final Widget body;
        if (!controller.hasDocuments) {
          body = _emptyMessage('no patch open.');
        } else if (controller.active.isAttachment) {
          body = _emptyMessage('an attachment has no layers.');
        } else if (controller.active.isText) {
          body = _emptyMessage('a text file has no layers.');
        } else {
          final items = controller.layerItemsFrontToBack;
          body = items.isEmpty
              ? _emptyMessage('no objects yet.')
              : ReorderableListView.builder(
                  buildDefaultDragHandles: false,
                  onReorderStart: _onReorderStart,
                  onReorder: _onReorder,
                  proxyDecorator: (child, index, animation) =>
                      Material(elevation: 4, color: Colors.white, child: child),
                  itemCount: items.length,
                  itemBuilder: (context, index) => _row(items[index], index),
                );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              color: const Color(0xFFE8ECEC),
              child: Text(
                controller.hasDocuments
                    ? controller.patchName
                    : 'no patch open.',
                style: const TextStyle(fontWeight: FontWeight.bold),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const Divider(height: 1),
            Expanded(child: body),
            const Divider(height: 1),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Text(
                'front at top · drag to reorder · shift-click to add',
                style: TextStyle(fontSize: 10, color: Color(0xFF808080)),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        );
      },
    );
  }
}
