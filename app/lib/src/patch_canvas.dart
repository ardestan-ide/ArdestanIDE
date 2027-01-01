import 'package:ardestan/ardestan.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'editor_state.dart';
import 'geometry.dart';
import 'patch_painter.dart';

export 'patch_painter.dart' show boxBackground, invalidColor, selectedColor;

part 'patch_canvas_inline_editor.dart';
part 'patch_canvas_mouse.dart';

enum _DragMode { none, moveSelection, connect, pan, rubberBand, bendPoint }

/// Platform menu-shortcut modifier only (Java
/// getMenuShortcutKeyMaskEx): Cmd on macOS, Ctrl elsewhere.
/// Used for wheel zoom and the inline editor's commit chord.
bool _platformModifierPressed() => defaultTargetPlatform == TargetPlatform.macOS
    ? HardwareKeyboard.instance.isMetaPressed
    : HardwareKeyboard.instance.isControlPressed;

/// The patch canvas: object boxes, comments, connections, with
/// click/shift selection, drag move, outlet->inlet connection drag,
/// pan (drag empty space / right-drag), rubber-band (shift+drag
/// empty space), wheel pan and Ctrl+wheel zoom, double-click edit,
/// right-click context menu (put object/comment here, edit, cut/
/// copy/paste, delete, select all, undo/redo).
class PatchCanvas extends StatefulWidget {
  const PatchCanvas({
    super.key,
    required this.controller,
    this.onOpenHelp,
    this.onEditCommentDialog,
    this.focusNode,
  });

  final EditorController controller;

  /// Open the help patch for a class name (context menu on a box).
  final void Function(String className)? onOpenHelp;

  /// Open the comment dialog (Java CommentBoxDialog) for a comment.
  final void Function(int index, ArComment comment)? onEditCommentDialog;
  final FocusNode? focusNode;

  @override
  State<PatchCanvas> createState() => PatchCanvasState();
}

enum _EditKind { newObject, editObject, newComment, editComment }

class PatchCanvasState extends State<PatchCanvas> {
  _DragMode _mode = _DragMode.none;
  Offset _lastScreen = Offset.zero;
  Offset _dragStartPatch = Offset.zero;
  Offset _currentPatch = Offset.zero;
  bool _transactionBegun = false;
  bool _moved = false;
  bool _downShift = false;
  Offset _downScreen = Offset.zero;

  /// A connection drag is in progress: editing shortcuts must
  /// not delete/undo its source underneath it (M7).
  bool get isConnectionDragActive => _mode == _DragMode.connect;

  // Pending connection drag.
  String? _connectSrc;
  int _connectOutlet = 0;

  // Bend-point drag: the connection/point being dragged, held
  // by identity so a mid-drag prune cannot retarget the drag.
  ArConnection? _bendConnection;
  ArWirePoint? _bendPoint;

  DateTime? _lastTapTime;
  Offset _lastTapScreen = Offset.zero;

  // Right-button press: drag pans, click (no move) opens the menu.
  bool _rightDown = false;
  Offset _rightDownScreen = Offset.zero;
  Offset _rightDownGlobal = Offset.zero;

  // Inline text editing on the canvas (Java style, no dialog).
  _EditKind? _editKind;
  String? _editInstanceName;
  int? _editCommentIndex;

  /// Document the edit session belongs to, and the comment object
  /// being edited. A commit that finds a different active
  /// document (tab switch/reorder underneath the editor) or a
  /// vanished comment discards the text instead of applying it
  /// to the wrong patch/comment (bug audit H1/H3).
  int? _editDocumentId;
  ArComment? _editCommentRef;
  Offset _editPatchPos = Offset.zero;
  final TextEditingController _editText = TextEditingController();
  final FocusNode _editFocus = FocusNode();

  // Object-name completion dropdown under the inline editor:
  // shown while typing the first word of an object box (never
  // for comments, never once arguments have started).
  bool _completionActive = false;
  int _completionIndex = 0;
  final ScrollController _completionScroll = ScrollController();
  DateTime? _completionAcceptedAt;

  bool get isEditing => _editKind != null;
  bool get _editingComment =>
      _editKind == _EditKind.newComment || _editKind == _EditKind.editComment;

  @override
  void dispose() {
    _editText.dispose();
    _editFocus.dispose();
    _completionScroll.dispose();
    super.dispose();
  }

  /// Put a new object box at [patchPos] and edit its text inline.
  void startNewObject(Offset patchPos, [String initial = '']) =>
      _beginEdit(_EditKind.newObject, patchPos, initial);

  /// Put a new comment box at [patchPos] and edit its text inline.
  void startNewComment(Offset patchPos) =>
      _beginEdit(_EditKind.newComment, patchPos, '');

  void startEditInstance(ArInstance instance) => _beginEdit(
    _EditKind.editObject,
    Offset(instance.x.toDouble(), instance.y.toDouble()),
    instance.boxText,
    instanceName: instance.instanceName,
    selectAll: true,
  );

  void startEditComment(int index, ArComment comment) => _beginEdit(
    _EditKind.editComment,
    Offset(comment.x.toDouble(), comment.y.toDouble()),
    comment.comment,
    commentIndex: index,
    selectAll: true,
  );

  /// Confirm inline editing (Enter / click elsewhere).
  /// [refocusCanvas] is false for focus-loss commits, where the
  /// click that caused the commit is moving focus elsewhere and
  /// must not be stolen back.
  void commitEditing({bool refocusCanvas = true}) =>
      _commitEditing(refocusCanvas: refocusCanvas);

  /// Cancel inline editing (Esc); existing text is kept.
  void cancelEditing() => _cancelEditing();

  EditorController get c => widget.controller;

  // Last mouse position on the canvas (Java Put placement).
  ArComment? _menuComment;
  Offset? lastMousePatch;
  Offset? _hoverPatch;
  // Hover rebuild coalescing (M18): pointer-move fires per pixel,
  // but the canvas only needs a rebuild when the hover cursor or
  // error text actually changes.
  MouseCursor? _lastHoverCursor;
  String? _lastHoverError;
  int? _lastHoverConnection;
  Size _viewSize = Size.zero;
  Map<String, Offset> _dragStartInstances = {};
  Map<int, Offset> _dragStartComments = {};

  /// Alignment guides of the current object drag (empty when
  /// not snapped / snap disabled by Option/Alt or Ctrl).
  List<SnapGuide> _snapGuides = const [];
  Set<String> _rubberBaseInstances = {};
  Set<int> _rubberBaseComments = {};

  Offset _toPatch(Offset screen) => (screen - c.pan) / c.zoom;

  bool get _shift => HardwareKeyboard.instance.isShiftPressed;

  /// setState for the part-file extensions on this state, which
  /// cannot call the protected [State.setState] directly.
  void _refresh([VoidCallback? fn]) => setState(fn ?? () {});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: c,
      builder: (context, _) {
        return LayoutBuilder(
          builder: (context, constraints) {
            _viewSize = constraints.biggest;
            return Stack(
              children: [
                Listener(
                  onPointerDown: _onPointerDown,
                  onPointerMove: _onPointerMove,
                  onPointerUp: _onPointerUp,
                  onPointerCancel: (_) {
                    if (_transactionBegun) c.endTransaction();
                    _transactionBegun = false;
                    _mode = _DragMode.none;
                    _connectSrc = null;
                    _bendConnection = null;
                    _bendPoint = null;
                    _snapGuides = const [];
                    setState(() {});
                  },
                  onPointerSignal: _onPointerSignal,
                  child: MouseRegion(
                    cursor: _hoverCursor(),
                    onHover: (event) {
                      lastMousePatch = _toPatch(event.localPosition);
                      final patch = lastMousePatch!;
                      // Java: hovering a connection selects it --
                      // but only when nothing else is selected, so
                      // crossing a cord on the way to a menu does
                      // not destroy a multi-selection (M2).
                      final conn = _connectionAt(patch);
                      if (conn != null &&
                          _instanceAt(patch) == null &&
                          _commentAt(patch) == null &&
                          c.selectedConnection != conn &&
                          c.selectedInstances.isEmpty &&
                          c.selectedComments.isEmpty) {
                        c.selectConnection(conn);
                      }
                      _hoverPatch = patch;
                      final cursor = _hoverCursor();
                      final error = _hoverError();
                      // Bend-point handles appear/disappear with
                      // the hovered cord, so that change alone
                      // also needs a rebuild.
                      final hoverConnection = _hoverConnectionAt(patch);
                      if (cursor != _lastHoverCursor ||
                          error != _lastHoverError ||
                          hoverConnection != _lastHoverConnection) {
                        _lastHoverCursor = cursor;
                        _lastHoverError = error;
                        _lastHoverConnection = hoverConnection;
                        setState(() {});
                      }
                    },
                    onExit: (_) => setState(() {
                      lastMousePatch = null;
                      _hoverPatch = null;
                      _lastHoverCursor = null;
                      _lastHoverError = null;
                      _lastHoverConnection = null;
                    }),
                    child: Container(
                      color: Colors.white,
                      child: CustomPaint(
                        painter: PatchPainter(
                          controller: c,
                          connectSrc: _mode == _DragMode.connect
                              ? _connectSrc
                              : null,
                          connectOutlet: _connectOutlet,
                          connectTo: _currentPatch,
                          rubberBand: _mode == _DragMode.rubberBand && _moved
                              ? Rect.fromPoints(_dragStartPatch, _currentPatch)
                              : null,
                          editingInstanceName: _editKind == _EditKind.editObject
                              ? _editInstanceName
                              : null,
                          editingCommentIndex:
                              _editKind == _EditKind.editComment
                              ? _editCommentIndex
                              : null,
                          hoverConnection: _hoverPatch == null
                              ? null
                              : _hoverConnectionAt(_hoverPatch!),
                          draggingConnection: _bendConnection == null
                              ? null
                              : c.program.connections.indexWhere(
                                  (conn) => identical(conn, _bendConnection),
                                ),
                          snapGuides: _snapGuides,
                        ),
                        size: Size.infinite,
                      ),
                    ),
                  ),
                ),
                if (isEditing) _inlineEditor(),
                if (_hoverError() != null)
                  Positioned(
                    left: 6,
                    top: 4,
                    child: Text(
                      _hoverError()!,
                      style: const TextStyle(color: invalidColor, fontSize: 12),
                    ),
                  ),
                ..._scrollBars(),
              ],
            );
          },
        );
      },
    );
  }
}
