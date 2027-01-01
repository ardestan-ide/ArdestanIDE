part of 'patch_canvas.dart';

/// Mouse operations for [PatchCanvasState]: hit testing, pointer
/// down/move/up/signal (selection, drag move, outlet->inlet
/// connection drag, pan, rubber-band, wheel pan/zoom, double-click
/// edit), the right-click context menu, hover cursor/error, and the
/// scroll bars. A part-file extension because it works directly on
/// the state's private drag/hover fields.
extension _PatchCanvasMouse on PatchCanvasState {
  // ---------------------------------------------------------------
  // Hit testing (patch coordinates)

  ({ArInstance instance, int outlet})? _outletAt(Offset p) {
    final tol = 5 / c.zoom; // screen pixels, not patch units (M5)
    for (final i in c.program.instances.reversed) {
      for (var o = 0; o < i.numOfOutlets; o++) {
        if ((PatchGeometry.outletCenter(i, o) - p).distance <= tol) {
          return (instance: i, outlet: o);
        }
      }
    }
    return null;
  }

  ({ArInstance instance, int inlet})? _inletAt(Offset p) {
    final tol = 5 / c.zoom; // screen pixels, not patch units (M5)
    for (final i in c.program.instances.reversed) {
      for (var n = 0; n < i.numOfInlets; n++) {
        if ((PatchGeometry.inletCenter(i, n) - p).distance <= tol) {
          return (instance: i, inlet: n);
        }
      }
    }
    return null;
  }

  ArInstance? _instanceAt(Offset p) {
    for (final i in c.program.instances.reversed) {
      if (PatchGeometry.boxRect(i).contains(p)) return i;
    }
    return null;
  }

  int? _commentAt(Offset p) {
    for (var i = c.program.comments.length - 1; i >= 0; i--) {
      if (PatchGeometry.commentRect(c.program.comments[i]).contains(p)) {
        return i;
      }
    }
    return null;
  }

  int? _connectionAt(Offset p) {
    final tol = 5 / c.zoom;
    final byName = <String, ArInstance>{
      for (final i in c.program.instances) i.instanceName: i,
    };
    for (var i = c.program.connections.length - 1; i >= 0; i--) {
      final conn = c.program.connections[i];
      final src = byName[conn.src];
      final dest = byName[conn.dest];
      if (src == null || dest == null) continue;
      final polyline = PatchGeometry.wirePoints(conn, src, dest);
      if (PatchGeometry.distanceToPolyline(p, polyline) <= tol) return i;
    }
    return null;
  }

  /// Bend point under [p], if any. Checked before boxes and
  /// cords: the handle is small and sits on its own wire, so it
  /// must win the click there.
  ({int connection, int point})? _bendPointAt(Offset p) {
    final tol = 6 / c.zoom; // screen pixels, as the other hit tests
    for (var i = c.program.connections.length - 1; i >= 0; i--) {
      final points = c.program.connections[i].points;
      for (var j = points.length - 1; j >= 0; j--) {
        if ((PatchGeometry.fromWirePoint(points[j]) - p).distance <= tol) {
          return (connection: i, point: j);
        }
      }
    }
    return null;
  }

  // ---------------------------------------------------------------
  // Pointer handling

  void _onPointerDown(PointerDownEvent event) {
    // Clicking elsewhere on the canvas confirms inline editing.
    // (Clicks inside the editor field do not reach this listener.)
    if (isEditing) commitEditing();
    widget.focusNode?.requestFocus();
    final screen = event.localPosition;
    final patch = _toPatch(screen);
    _lastScreen = screen;
    _dragStartPatch = patch;
    _currentPatch = patch;
    _transactionBegun = false;
    _moved = false;
    _downShift = _shift;
    _downScreen = screen;

    final isRightOrMiddle =
        event.buttons & kSecondaryMouseButton != 0 ||
        event.buttons & kMiddleMouseButton != 0;
    if (isRightOrMiddle) {
      _mode = _DragMode.pan;
      _rightDown = event.buttons & kSecondaryMouseButton != 0;
      _rightDownScreen = screen;
      _rightDownGlobal = event.position;
      return;
    }

    // Double-click: edit box/comment.
    final now = DateTime.now();
    final isDouble =
        _lastTapTime != null &&
        now.difference(_lastTapTime!) < const Duration(milliseconds: 450) &&
        (screen - _lastTapScreen).distance < 6;
    _lastTapTime = now;
    _lastTapScreen = screen;
    if (isDouble) {
      final instance = _instanceAt(patch);
      if (instance != null) {
        startEditInstance(instance);
        _mode = _DragMode.none;
        return;
      }
      final commentIndex = _commentAt(patch);
      if (commentIndex != null) {
        widget.onEditCommentDialog?.call(
          commentIndex,
          c.program.comments[commentIndex],
        );
        _mode = _DragMode.none;
        return;
      }
      // Double-click on a cord adds a bend point there (not on
      // an existing bend point, which a double-click would
      // otherwise duplicate). Reset the tap clock so a third
      // click does not add another.
      final connectionIndex = _connectionAt(patch);
      if (connectionIndex != null && _bendPointAt(patch) == null) {
        c.selectConnection(connectionIndex);
        c.addBendPoint(connectionIndex, patch);
        _lastTapTime = null;
        _mode = _DragMode.none;
        return;
      }
    }

    final bend = _bendPointAt(patch);
    if (bend != null) {
      c.selectConnection(bend.connection);
      _bendConnection = c.program.connections[bend.connection];
      _bendPoint = _bendConnection!.points[bend.point];
      _mode = _DragMode.bendPoint;
      return;
    }

    final outlet = _outletAt(patch);
    if (outlet != null) {
      _mode = _DragMode.connect;
      _connectSrc = outlet.instance.instanceName;
      _connectOutlet = outlet.outlet;
      _refresh(() {});
      return;
    }

    final instance = _instanceAt(patch);
    if (instance != null) {
      if (_shift) {
        c.toggleInstance(instance.instanceName);
      } else if (!c.selectedInstances.contains(instance.instanceName)) {
        c.selectInstance(instance.instanceName);
      }
      _mode = _DragMode.moveSelection;
      _captureDragStart();
      return;
    }

    final commentIndex = _commentAt(patch);
    if (commentIndex != null) {
      if (_shift) {
        c.toggleComment(commentIndex);
      } else if (!c.selectedComments.contains(commentIndex)) {
        c.selectComment(commentIndex);
      }
      _mode = _DragMode.moveSelection;
      _captureDragStart();
      return;
    }

    final connectionIndex = _connectionAt(patch);
    if (connectionIndex != null && !_shift) {
      c.selectConnection(connectionIndex);
      _mode = _DragMode.none;
      return;
    }

    _mode = _DragMode.rubberBand;
    if (_shift) {
      _rubberBaseInstances = {...c.selectedInstances};
      _rubberBaseComments = {...c.selectedComments};
    } else {
      _rubberBaseInstances = {};
      _rubberBaseComments = {};
      c.clearSelection();
    }
  }

  void _captureDragStart() {
    _dragStartInstances = {
      for (final i in c.program.instances)
        if (c.selectedInstances.contains(i.instanceName))
          i.instanceName: Offset(i.x.toDouble(), i.y.toDouble()),
    };
    _dragStartComments = {
      for (final index in c.selectedComments)
        if (index >= 0 && index < c.program.comments.length)
          index: Offset(
            c.program.comments[index].x.toDouble(),
            c.program.comments[index].y.toDouble(),
          ),
    };
  }

  void _onPointerMove(PointerMoveEvent event) {
    final screen = event.localPosition;
    final patch = _toPatch(screen);
    final screenDelta = screen - _lastScreen;
    _lastScreen = screen;
    _currentPatch = patch;
    // Drag threshold (M4): 1px trackpad jitter must not turn a
    // click-to-edit into a drag (or eat the redo stack).
    if ((screen - _downScreen).distance > 3) _moved = true;

    switch (_mode) {
      case _DragMode.moveSelection:
        if (!_moved) break;
        var delta = patch - _dragStartPatch;
        // PowerPoint-style alignment snapping: the selection's
        // left/centre/right and top/middle/bottom snap to the
        // stationary boxes' anchors within 6 screen px, with
        // guide lines. Holding Option/Alt or Ctrl (Cmd on
        // macOS) disables it for fine adjustment; arrow keys
        // never snap.
        final keyboard = HardwareKeyboard.instance;
        if (keyboard.isAltPressed ||
            keyboard.isControlPressed ||
            keyboard.isMetaPressed) {
          _snapGuides = const [];
        } else {
          final moving = <Rect>[
            for (final i in c.program.instances)
              if (_dragStartInstances[i.instanceName] != null)
                Rect.fromLTWH(
                  _dragStartInstances[i.instanceName]!.dx + delta.dx,
                  _dragStartInstances[i.instanceName]!.dy + delta.dy,
                  PatchGeometry.boxSize(i).width,
                  PatchGeometry.boxSize(i).height,
                ),
            for (final entry in _dragStartComments.entries)
              if (entry.key < c.program.comments.length)
                Rect.fromLTWH(
                  entry.value.dx + delta.dx,
                  entry.value.dy + delta.dy,
                  PatchGeometry.commentRect(
                    c.program.comments[entry.key],
                  ).width,
                  PatchGeometry.commentRect(
                    c.program.comments[entry.key],
                  ).height,
                ),
          ];
          final stationary = <Rect>[
            for (final i in c.program.instances)
              if (!_dragStartInstances.containsKey(i.instanceName))
                PatchGeometry.boxRect(i),
            for (var i = 0; i < c.program.comments.length; i++)
              if (!_dragStartComments.containsKey(i))
                PatchGeometry.commentRect(c.program.comments[i]),
          ];
          final snap = PatchGeometry.snapDrag(moving, stationary, 6 / c.zoom);
          delta += snap.adjustment;
          _snapGuides = snap.guides;
        }
        // Begin the undo transaction lazily, only once the drag
        // actually moves a box by a whole patch unit (M4).
        if (!_transactionBegun &&
            (delta.dx.round() != 0 || delta.dy.round() != 0)) {
          c.beginTransaction();
          _transactionBegun = true;
        }
        for (final i in c.program.instances) {
          final start = _dragStartInstances[i.instanceName];
          if (start != null) {
            i.x = (start.dx + delta.dx).round();
            i.y = (start.dy + delta.dy).round();
          }
        }
        _dragStartComments.forEach((index, start) {
          if (index < c.program.comments.length) {
            c.program.comments[index].x = (start.dx + delta.dx).round();
            c.program.comments[index].y = (start.dy + delta.dy).round();
          }
        });
        c.touch();
        break;
      case _DragMode.bendPoint:
        if (!_moved) break;
        final conn = _bendConnection;
        final point = _bendPoint;
        if (conn == null || point == null) break;
        final pointIndex = conn.points.indexWhere((p) => identical(p, point));
        if (pointIndex < 0) break;
        if (!_transactionBegun) {
          c.beginTransaction();
          _transactionBegun = true;
        }
        // Neighbouring vertices (port or bend point) for
        // horizontal/vertical alignment snapping.
        final src = c.program.instanceByName(conn.src);
        final dest = c.program.instanceByName(conn.dest);
        final neighbours = <Offset>[
          if (pointIndex > 0)
            PatchGeometry.fromWirePoint(conn.points[pointIndex - 1])
          else if (src != null)
            PatchGeometry.outletCenter(src, conn.outletNo),
          if (pointIndex + 1 < conn.points.length)
            PatchGeometry.fromWirePoint(conn.points[pointIndex + 1])
          else if (dest != null)
            PatchGeometry.inletCenter(dest, conn.inletNo),
        ];
        final snapped = PatchGeometry.snapBendPoint(
          patch,
          neighbours,
          6 / c.zoom,
        );
        point.x = snapped.dx;
        point.y = snapped.dy;
        c.touch();
        break;
      case _DragMode.pan:
        c.panBy(screenDelta);
        c.clampPan(_viewSize);
        break;
      case _DragMode.connect:
        _refresh(() {});
        break;
      case _DragMode.rubberBand:
        final rect = Rect.fromPoints(_dragStartPatch, patch);
        c.selectedInstances
          ..clear()
          ..addAll(_rubberBaseInstances);
        c.selectedComments
          ..clear()
          ..addAll(_rubberBaseComments);
        for (final i in c.program.instances) {
          if (rect.overlaps(PatchGeometry.boxRect(i))) {
            c.selectedInstances.add(i.instanceName);
          }
        }
        for (var i = 0; i < c.program.comments.length; i++) {
          if (rect.overlaps(PatchGeometry.commentRect(c.program.comments[i]))) {
            c.selectedComments.add(i);
          }
        }
        c.touch(markDirty: false);
        break;
      case _DragMode.none:
        break;
    }
  }

  void _onPointerUp(PointerUpEvent event) {
    final patch = _toPatch(event.localPosition);
    // Right-click without drag: context menu (right-drag still pans).
    if (_rightDown && (event.localPosition - _rightDownScreen).distance < 5) {
      _rightDown = false;
      _mode = _DragMode.none;
      _showContextMenu(_rightDownGlobal, _toPatch(_rightDownScreen));
      return;
    }
    _rightDown = false;
    switch (_mode) {
      case _DragMode.connect:
        final inlet = _inletAt(patch);
        if (inlet != null && _connectSrc != null) {
          c.addConnection(
            _connectSrc!,
            _connectOutlet,
            inlet.instance.instanceName,
            inlet.inlet,
          );
        }
        _connectSrc = null;
        break;
      case _DragMode.rubberBand:
        break;
      case _DragMode.moveSelection:
        if (_transactionBegun) c.endTransaction();
        // Java: a click (no drag) on an object box starts inline
        // editing with the text selected. A shift-click only
        // toggles selection (M4).
        if (!_moved && !_downShift && event.buttons == 0) {
          final instance = _instanceAt(patch);
          if (instance != null) startEditInstance(instance);
        }
        break;
      case _DragMode.bendPoint:
        if (_transactionBegun) c.endTransaction();
        _bendConnection = null;
        _bendPoint = null;
        break;
      case _DragMode.pan:
      case _DragMode.none:
        break;
    }
    _mode = _DragMode.none;
    _snapGuides = const [];
    _refresh(() {});
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is PointerScaleEvent) {
      // Pinch zoom (L1).
      if (event.scale > 0 && event.scale != 1) {
        c.setZoom(c.zoom * event.scale, aroundScreenPoint: event.localPosition);
      }
      return;
    }
    if (event is PointerScrollEvent) {
      final ctrl = _platformModifierPressed();
      final delta = event.scrollDelta;
      if (ctrl) {
        // Magnitude-aware zoom (L1): high-resolution wheels and
        // trackpads emit many small deltas; a fixed x1.1 per
        // event slammed zoom to its limits. A zero/horizontal
        // delta is not zoom-out.
        final dy = delta.dy != 0 ? delta.dy : delta.dx;
        if (dy == 0) return;
        final factor = _zoomFactorForScroll(dy);
        c.setZoom(c.zoom * factor, aroundScreenPoint: event.localPosition);
      } else if (_shift) {
        c.panBy(Offset(-(delta.dy != 0 ? delta.dy : delta.dx), 0));
        c.clampPan(_viewSize);
      } else {
        c.panBy(Offset(-delta.dx, -delta.dy));
        c.clampPan(_viewSize);
      }
    }
  }

  /// Scroll-delta -> zoom factor: ~x1.1 per classic 100-unit
  /// wheel notch, proportional for smaller/larger deltas.
  static double _zoomFactorForScroll(double dy) {
    final exponent = (-dy / 100).clamp(-2.0, 2.0);
    return _pow11(exponent);
  }

  static double _pow11(double exponent) {
    // 1.1^exponent without dart:math import in this part file.
    var result = 1.0;
    final whole = exponent.truncate();
    for (var i = 0; i < whole.abs(); i++) {
      result *= whole > 0 ? 1.1 : 1 / 1.1;
    }
    final frac = exponent - whole;
    // exp(frac * ln 1.1) via a short series; |frac| < 1.
    final x = frac * 0.09531017980432493;
    result *= 1 + x + x * x / 2 + x * x * x / 6;
    return result;
  }

  // ---------------------------------------------------------------
  // Right-click context menu

  Future<void> _showContextMenu(Offset globalPos, Offset patchPos) async {
    // A bend point wins over whatever is under it, as in the
    // left-click hit test.
    final bend = _bendPointAt(patchPos);
    final instance = bend == null ? _instanceAt(patchPos) : null;
    final commentIndex = (bend == null && instance == null)
        ? _commentAt(patchPos)
        : null;
    _menuComment = commentIndex == null
        ? null
        : c.program.comments[commentIndex];
    final connectionIndex =
        bend?.connection ??
        ((instance == null && commentIndex == null)
            ? _connectionAt(patchPos)
            : null);
    // Captured by identity: indices may shift while the modal
    // menu is up (see the comment resolution below).
    final connection = connectionIndex == null
        ? null
        : c.program.connections[connectionIndex];
    final bendPoint = bend == null ? null : connection!.points[bend.point];

    // Right-clicking an unselected item selects it first, so the
    // menu actions apply to what was clicked.
    if (instance != null &&
        !c.selectedInstances.contains(instance.instanceName)) {
      c.selectInstance(instance.instanceName);
    } else if (commentIndex != null &&
        !c.selectedComments.contains(commentIndex)) {
      c.selectComment(commentIndex);
    } else if (connectionIndex != null) {
      c.selectConnection(connectionIndex);
    }

    PopupMenuItem<String> item(
      String value,
      String label, {
      bool enabled = true,
    }) => PopupMenuItem<String>(
      value: value,
      enabled: enabled,
      height: 36,
      child: Text(label),
    );

    final items = <PopupMenuEntry<String>>[];
    if (instance != null) {
      items.addAll([
        item('edit', 'Edit'),
        if (widget.onOpenHelp != null)
          item('help', 'Open Help for "${instance.className}"'),
        const PopupMenuDivider(),
      ]);
    } else if (commentIndex != null) {
      items.addAll([item('editComment', 'Edit'), const PopupMenuDivider()]);
    } else if (connection != null) {
      items.addAll([
        if (bendPoint != null) item('deleteBendPoint', 'Delete Bend Point'),
        item('orthogonalWire', 'Orthogonal Wire'),
        item(
          'straightWire',
          'Straight Wire',
          enabled: connection.points.isNotEmpty,
        ),
        item('addBendPoint', 'Add Bend Point'),
        CheckedPopupMenuItem<String>(
          value: 'jumpSymbol',
          checked: connection.jump,
          height: 36,
          child: const Text('Jump Symbol'),
        ),
        item('delete', 'Delete Connection'),
        const PopupMenuDivider(),
      ]);
    }
    items.addAll([
      item('putObject', 'Object Box\tCtrl+1'),
      item('putComment', 'Comment Box\tCtrl+2'),
      const PopupMenuDivider(),
      item('cut', 'Cut\tCtrl+X', enabled: c.hasSelection),
      item('copy', 'Copy\tCtrl+C', enabled: c.hasSelection),
      item('paste', 'Paste\tCtrl+V', enabled: c.hasClipboard),
      item('delete', 'Delete\tDel', enabled: c.hasSelection),
      const PopupMenuDivider(),
      item('selectAll', 'Select All\tCtrl+A'),
      item('undo', 'Undo\tCtrl+Z', enabled: c.canUndo),
      item('redo', 'Redo\tCtrl+Shift+Z', enabled: c.canRedo),
    ]);

    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final chosen = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        Rect.fromPoints(globalPos, globalPos),
        Offset.zero & overlay.size,
      ),
      items: items,
    );
    if (chosen == null || !mounted) return;
    // Resolve captured items by identity after the modal (S4):
    // the watchdog may have pruned/reordered meanwhile.
    final comment = commentIndex == null
        ? null
        : c.program.comments
              .where((cm) => identical(cm, _menuComment))
              .firstOrNull;
    switch (chosen) {
      case 'edit':
        if (instance != null &&
            c.program.instances.any((i) => identical(i, instance))) {
          startEditInstance(instance);
        }
      case 'editComment':
        if (comment != null) {
          widget.onEditCommentDialog?.call(
            c.program.comments.indexOf(comment),
            comment,
          );
        }
      case 'help':
        if (instance != null) widget.onOpenHelp?.call(instance.className);
      case 'orthogonalWire':
      case 'straightWire':
      case 'addBendPoint':
      case 'jumpSymbol':
      case 'deleteBendPoint':
        final index = connection == null
            ? -1
            : c.program.connections.indexWhere(
                (conn) => identical(conn, connection),
              );
        if (index >= 0) {
          switch (chosen) {
            case 'orthogonalWire':
              c.makeConnectionOrthogonal(index);
            case 'straightWire':
              c.straightenConnection(index);
            case 'addBendPoint':
              c.addBendPoint(index, patchPos);
            case 'jumpSymbol':
              c.toggleConnectionJump(index);
            case 'deleteBendPoint':
              final pointIndex = connection!.points.indexWhere(
                (p) => identical(p, bendPoint),
              );
              if (pointIndex >= 0) c.deleteBendPoint(index, pointIndex);
          }
        }
      case 'putObject':
        startNewObject(patchPos);
      case 'putComment':
        startNewComment(patchPos);
      case 'cut':
        c.cutSelected();
      case 'copy':
        c.copySelected();
      case 'paste':
        c.paste(at: patchPos);
      case 'delete':
        c.deleteSelected();
      case 'selectAll':
        c.selectAll();
      case 'undo':
        c.undo();
      case 'redo':
        c.redo();
    }
  }

  /// Cord whose bend-point handles should show for the
  /// cursor at [patch]: the cord of a bend point under the
  /// cursor, else the cord under the cursor (not when a box
  /// or comment covers it). Null when the cursor is
  /// elsewhere, so the circles disappear at rest.
  int? _hoverConnectionAt(Offset patch) {
    final bend = _bendPointAt(patch);
    if (bend != null) return bend.connection;
    if (_instanceAt(patch) != null || _commentAt(patch) != null) {
      return null;
    }
    return _connectionAt(patch);
  }

  MouseCursor _hoverCursor() {
    final patch = _hoverPatch;
    if (patch == null) return SystemMouseCursors.basic;
    if (_bendPointAt(patch) != null) return SystemMouseCursors.move;
    if (_instanceAt(patch) != null || _commentAt(patch) != null) {
      return SystemMouseCursors.click;
    }
    if (_connectionAt(patch) != null) return SystemMouseCursors.precise;
    return SystemMouseCursors.basic;
  }

  String? _hoverError() {
    final patch = _hoverPatch;
    if (patch == null || isEditing) return null;
    final instance = _instanceAt(patch);
    if (instance == null || instance.valid) return null;
    final info = c.db[instance.className];
    if (info == null) {
      // Java ObjectBoxTextParser hover/error text.
      return instance.className.isEmpty
          ? 'no object name is given.'
          : 'no such object exists: ${instance.className}.';
    }
    return info.errorFor(instance.args.map((a) => a.value).toList());
  }

  List<Widget> _scrollBars() {
    var minX = 0.0;
    var minY = 0.0;
    var maxX = 0.0;
    var maxY = 0.0;
    for (final i in c.program.instances) {
      if (i.x < minX) minX = i.x.toDouble();
      if (i.y < minY) minY = i.y.toDouble();
      if (i.x + i.w > maxX) maxX = i.x + i.w.toDouble();
      if (i.y + i.h > maxY) maxY = i.y + i.h.toDouble();
    }
    for (final cm in c.program.comments) {
      if (cm.x < minX) minX = cm.x.toDouble();
      if (cm.y < minY) minY = cm.y.toDouble();
      if (cm.x + 200 > maxX) maxX = cm.x + 200.0;
      if (cm.y + 60 > maxY) maxY = cm.y + 60.0;
    }
    for (final conn in c.program.connections) {
      for (final p in conn.points) {
        if (p.x < minX) minX = p.x;
        if (p.y < minY) minY = p.y;
        if (p.x > maxX) maxX = p.x;
        if (p.y > maxY) maxY = p.y;
      }
    }
    // Content extent includes negative coordinates (M6).
    final contentW = (maxX - minX + 80) * c.zoom;
    final contentH = (maxY - minY + 80) * c.zoom;
    final bars = <Widget>[];
    if (contentW > _viewSize.width && _viewSize.width > 0) {
      final thumbW = _viewSize.width * _viewSize.width / contentW;
      final maxScroll = contentW - _viewSize.width;
      final left =
          (-(c.pan.dx + (minX - 40) * c.zoom)).clamp(0.0, maxScroll) /
          maxScroll *
          (_viewSize.width - thumbW);
      bars.add(
        Positioned(
          left: left,
          bottom: 0,
          width: thumbW,
          height: 10,
          child: GestureDetector(
            onHorizontalDragUpdate: (d) {
              c.panBy(Offset(-d.delta.dx * contentW / _viewSize.width, 0));
              c.clampPan(_viewSize);
            },
            child: Container(color: const Color(0xFFB8C0C0)),
          ),
        ),
      );
    }
    if (contentH > _viewSize.height && _viewSize.height > 0) {
      final thumbH = _viewSize.height * _viewSize.height / contentH;
      final maxScroll = contentH - _viewSize.height;
      final top =
          (-(c.pan.dy + (minY - 40) * c.zoom)).clamp(0.0, maxScroll) /
          maxScroll *
          (_viewSize.height - thumbH);
      bars.add(
        Positioned(
          right: 0,
          top: top,
          width: 10,
          height: thumbH,
          child: GestureDetector(
            onVerticalDragUpdate: (d) {
              c.panBy(Offset(0, -d.delta.dy * contentH / _viewSize.height));
              c.clampPan(_viewSize);
            },
            child: Container(color: const Color(0xFFB8C0C0)),
          ),
        ),
      );
    }
    return bars;
  }
}
