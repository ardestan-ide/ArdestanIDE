import 'package:ardestan/ardestan.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'editor_state.dart';
import 'geometry.dart';
import 'patch_image_cache.dart';
import 'patch_painter.dart';

part 'patch_canvas_inline_editor.dart';
part 'patch_canvas_mouse.dart';

enum _DragMode {
  none,
  moveSelection,
  connect,
  pan,
  rubberBand,
  bendPoint,
  resizeImage,
  resizeButton,
}

/// Which corner of a selected image a resize drag grabbed.
enum _ImageCorner { topLeft, topRight, bottomLeft, bottomRight }

/// Platform menu-shortcut modifier only (Java
/// getMenuShortcutKeyMaskEx): Cmd on macOS, Ctrl elsewhere.
/// Used for wheel zoom and the inline editor's commit chord.
bool _platformModifierPressed() => defaultTargetPlatform == TargetPlatform.macOS
    ? HardwareKeyboard.instance.isMetaPressed
    : HardwareKeyboard.instance.isControlPressed;

/// The patch canvas: object boxes, comments, images, buttons
/// and connections in layer order (z), with click/shift
/// selection (topmost element wins), drag move, image corner
/// resize (aspect-locked, Shift for free), button corner
/// resize (free, min 60x20), outlet->inlet connection drag,
/// pan (drag empty space / right-drag), rubber-band
/// (shift+drag empty space), wheel pan and Ctrl+wheel zoom,
/// double-click edit (double-click a button opens its
/// embedded document), right-click context menu (put object/
/// comment, insert image/button here, open button, edit,
/// layer order, duplicate, cut/copy/paste, delete, select
/// all, undo/redo).
class PatchCanvas extends StatefulWidget {
  const PatchCanvas({
    super.key,
    required this.controller,
    this.onOpenHelp,
    this.onEditCommentDialog,
    this.onInsertImage,
    this.onInsertButtonImage,
    this.onInsertButtonPdf,
    this.onOpenButton,
    this.focusNode,
  });

  final EditorController controller;

  /// Open the help patch for a class name (context menu on a box).
  final void Function(String className)? onOpenHelp;

  /// Open the comment dialog (Java CommentBoxDialog) for a comment.
  final void Function(int index, ArComment comment)? onEditCommentDialog;

  /// Insert an image with its top-left corner at the given
  /// patch position (context menu). The host shows the file
  /// dialog and performs the import.
  final void Function(Offset patchPos)? onInsertImage;

  /// Insert a button annotation (image / PDF) with its
  /// top-left corner at the given patch position (context
  /// menu). The host shows the file dialog and label prompt.
  final void Function(Offset patchPos)? onInsertButtonImage;
  final void Function(Offset patchPos)? onInsertButtonPdf;

  /// Open a button's embedded document (double-click /
  /// context-menu Open). The host shows the image popup or
  /// opens the PDF tab.
  final void Function(ArPatchButton button)? onOpenButton;
  final FocusNode? focusNode;

  @override
  State<PatchCanvas> createState() => PatchCanvasState();
}

enum _EditKind { newObject, editObject, newComment }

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

  // Image resize drag: image held by identity, its rect at
  // drag start, and the grabbed corner (opposite corner is
  // the fixed anchor).
  ArPatchImage? _resizeImage;
  ArPatchButton? _resizeButton;
  Rect _resizeStartRect = Rect.zero;
  _ImageCorner _resizeCorner = _ImageCorner.bottomRight;

  DateTime? _lastTapTime;
  Offset _lastTapScreen = Offset.zero;

  // Right-button press: drag pans, click (no move) opens the menu.
  bool _rightDown = false;
  Offset _rightDownScreen = Offset.zero;
  Offset _rightDownGlobal = Offset.zero;

  // Inline text editing on the canvas (Java style, no dialog).
  _EditKind? _editKind;
  String? _editInstanceName;

  /// Document the edit session belongs to. A commit that finds
  /// a different active document (tab switch/reorder underneath
  /// the editor) discards the text instead of applying it to
  /// the wrong patch (bug audit H1/H3).
  int? _editDocumentId;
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
  bool get _editingComment => _editKind == _EditKind.newComment;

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
  Map<int, Offset> _dragStartImages = {};
  Map<int, Offset> _dragStartButtons = {};

  /// Alignment guides of the current object drag (empty when
  /// not snapped / snap disabled by Option/Alt or Ctrl).
  List<SnapGuide> _snapGuides = const [];
  Set<String> _rubberBaseInstances = {};
  Set<int> _rubberBaseComments = {};
  Set<int> _rubberBaseImages = {};
  Set<int> _rubberBaseButtons = {};

  Offset _toPatch(Offset screen) => (screen - c.pan) / c.zoom;

  bool get _shift => HardwareKeyboard.instance.isShiftPressed;

  /// setState for the part-file extensions on this state, which
  /// cannot call the protected [State.setState] directly.
  void _refresh([VoidCallback? fn]) => setState(fn ?? () {});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      // Also repaint when an image decode lands (placeholder
      // becomes the bitmap).
      animation: Listenable.merge([c, PatchImageCache.instance]),
      builder: (context, _) {
        return LayoutBuilder(
          builder: (context, constraints) {
            _viewSize = constraints.biggest;
            final hoverError = _hoverError();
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
                    _resizeImage = null;
                    _resizeButton = null;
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
                      final hit = _topHitAt(patch);
                      final conn =
                          (hit != null && hit.kind == ArLayerKind.connection)
                          ? hit.index
                          : null;
                      if (conn != null &&
                          c.selectedConnection != conn &&
                          c.selectedInstances.isEmpty &&
                          c.selectedComments.isEmpty &&
                          c.selectedImages.isEmpty &&
                          c.selectedButtons.isEmpty) {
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
                if (hoverError != null)
                  Positioned(
                    left: 6,
                    top: 4,
                    child: Text(
                      hoverError,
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
