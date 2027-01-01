part of 'patch_canvas.dart';

/// Inline editing for [PatchCanvasState]: the object/comment text
/// edit session (begin/commit/cancel) and the editor overlay widget
/// drawn exactly where the confirmed box will be. A part-file
/// extension because it works directly on the state's private edit
/// fields; the public entry points (`startNewObject`,
/// `commitEditing`, ...) stay on [PatchCanvasState] itself.
extension _PatchCanvasInlineEditor on PatchCanvasState {
  void _beginEdit(
    _EditKind kind,
    Offset patchPos,
    String initial, {
    String? instanceName,
    int? commentIndex,
    bool selectAll = false,
  }) {
    commitEditing();
    _refresh(() {
      _completionActive = false;
      _completionIndex = 0;
      _editKind = kind;
      _editPatchPos = patchPos;
      _editInstanceName = instanceName;
      _editCommentIndex = commentIndex;
      _editDocumentId = c.active.id;
      _editCommentRef =
          commentIndex != null &&
              commentIndex >= 0 &&
              commentIndex < c.program.comments.length
          ? c.program.comments[commentIndex]
          : null;
      _editText.text = initial;
      _editText.selection = selectAll
          ? TextSelection(baseOffset: 0, extentOffset: initial.length)
          : TextSelection.collapsed(offset: initial.length);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && isEditing) _editFocus.requestFocus();
    });
  }

  /// Confirm inline editing (Enter / click elsewhere).
  void _commitEditing({bool refocusCanvas = true}) {
    final kind = _editKind;
    if (kind == null) return;
    final text = _editText.text;
    final pos = _editPatchPos;
    final instanceName = _editInstanceName;
    final commentRef = _editCommentRef;
    final documentId = _editDocumentId;
    _refresh(() {
      _completionActive = false;
      _completionIndex = 0;
      _editKind = null;
      _editInstanceName = null;
      _editCommentIndex = null;
      _editDocumentId = null;
      _editCommentRef = null;
    });
    if (documentId != null && c.active.id != documentId) {
      // The active document changed underneath the editor; the
      // typed text belongs to the other patch. Discard it rather
      // than corrupting this one (H3), and say so.
      c.log(
        'warning: inline edit discarded: the active patch changed '
        'while editing',
      );
      return;
    }
    switch (kind) {
      case _EditKind.newObject:
        final trimmed = text.trim();
        // Empty commit cancels (M1): it must not create an
        // invalid empty box.
        if (trimmed.isEmpty) break;
        final instance = c.addObject(trimmed, pos);
        if (!instance.valid) {
          c.log(
            'warning: "$trimmed" is not a valid object '
            '(unknown class or bad arguments)',
          );
        }
      case _EditKind.editObject:
        final trimmed = text.trim();
        // Empty commit cancels, keeping the existing box (M1);
        // deleting a box is the explicit Delete action.
        if (trimmed.isEmpty) break;
        if (instanceName != null &&
            c.program.instanceByName(instanceName) == null) {
          // The box was deleted/undone while editing (H1).
          c.log(
            'warning: inline edit discarded: the object box no '
            'longer exists',
          );
        } else if (instanceName != null) {
          c.editInstanceText(instanceName, trimmed);
          final updated = c.program.instanceByName(instanceName);
          if (updated != null && !updated.valid) {
            c.log(
              'warning: "$trimmed" is not a valid object '
              '(unknown class or bad arguments)',
            );
          }
        }
      case _EditKind.newComment:
        c.addComment(text.trim().isEmpty ? 'Enter your text here.' : text, pos);
      case _EditKind.editComment:
        // Resolve by identity, not the index captured when
        // editing started: other comments may have been
        // inserted/deleted since (H1).
        final index = commentRef == null
            ? -1
            : c.program.comments.indexWhere(
                (comment) => identical(comment, commentRef),
              );
        if (index < 0) {
          c.log(
            'warning: inline edit discarded: the comment box no '
            'longer exists',
          );
        } else {
          c.editCommentText(
            index,
            text.trim().isEmpty ? 'Enter your text here.' : text,
          );
        }
    }
    if (refocusCanvas) widget.focusNode?.requestFocus();
  }

  /// Cancel inline editing (Esc); existing text is kept.
  void _cancelEditing() {
    if (_editKind == null) return;
    _refresh(() {
      _completionActive = false;
      _completionIndex = 0;
      _editKind = null;
      _editInstanceName = null;
      _editCommentIndex = null;
      _editDocumentId = null;
      _editCommentRef = null;
    });
    widget.focusNode?.requestFocus();
  }

  /// Completion candidates for the text being typed: the
  /// built-in objects (plus project subpatches/UDOs, which are
  /// in the same database) filtered by the first word.
  /// Prefix matches first, then substring matches, each
  /// alphabetical. Empty once a space starts the arguments,
  /// and for comment boxes.
  List<String> _completionCandidates() {
    if (!_completionActive || _editingComment) return const [];
    final query = _editText.text.trimLeft();
    if (query.contains(RegExp(r'\s'))) return const [];
    final q = query.toLowerCase();
    final prefix = <String>[];
    final contains = <String>[];
    for (final name in c.db.classNames) {
      final lower = name.toLowerCase();
      if (lower.startsWith(q)) {
        prefix.add(name);
      } else if (lower.contains(q)) {
        contains.add(name);
      }
    }
    return [...prefix, ...contains];
  }

  static const double _completionItemHeight = 24;
  static const int _completionMaxVisible = 8;

  /// Accept a candidate: replace the first word with the object
  /// name plus a space, keep editing so arguments can follow.
  void _acceptCompletion(String name) {
    _completionAcceptedAt = DateTime.now();
    _refresh(() {
      _completionActive = false;
      _completionIndex = 0;
      _editText.text = '$name ';
      _editText.selection = TextSelection.collapsed(
        offset: _editText.text.length,
      );
    });
    _editFocus.requestFocus();
  }

  void _moveCompletion(int delta, int count) {
    _refresh(() {
      _completionIndex = (_completionIndex + delta) % count;
      if (_completionIndex < 0) _completionIndex += count;
    });
    if (_completionScroll.hasClients) {
      final top = _completionIndex * _completionItemHeight;
      final view = _completionMaxVisible * _completionItemHeight;
      final offset = _completionScroll.offset;
      if (top < offset) {
        _completionScroll.jumpTo(top);
      } else if (top + _completionItemHeight > offset + view) {
        _completionScroll.jumpTo(top + _completionItemHeight - view);
      }
    }
  }

  Widget _completionList(List<String> candidates, double width) {
    final visible = candidates.length < _completionMaxVisible
        ? candidates.length
        : _completionMaxVisible;
    return Container(
      key: const Key('object-completion-list'),
      width: width,
      height: visible * _completionItemHeight + 2,
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: selectedColor, width: 1),
        boxShadow: const [
          BoxShadow(color: Colors.black26, blurRadius: 4, offset: Offset(0, 2)),
        ],
      ),
      child: ListView.builder(
        controller: _completionScroll,
        itemExtent: _completionItemHeight,
        itemCount: candidates.length,
        itemBuilder: (context, i) {
          final name = candidates[i];
          final highlighted = i == _completionIndex;
          return MouseRegion(
            onEnter: (_) => _refresh(() => _completionIndex = i),
            child: GestureDetector(
              key: Key('object-completion-$name'),
              behavior: HitTestBehavior.opaque,
              onTap: () => _acceptCompletion(name),
              child: Container(
                color: highlighted ? selectedColor : Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                alignment: Alignment.centerLeft,
                child: Text(
                  name,
                  style: TextStyle(
                    color: highlighted ? Colors.white : Colors.black,
                    fontFamily: PatchGeometry.boxFontFamily,
                    fontFamilyFallback: PatchGeometry.fontFallback,
                    fontSize: PatchGeometry.fontSize,
                    height: 1.0,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _inlineEditor() {
    final zoom = c.zoom;
    final screenPos = c.pan + _editPatchPos * zoom;
    final text = _editText.text;
    // The editor occupies exactly the size the confirmed box will
    // have (inlet row on top and outlet row at the bottom included),
    // so confirming does not make the box grow or shrink.
    final ArInstance? preview = _editingComment
        ? null
        : instanceFromBoxText(text.trim(), c.db);
    final Size editSize;
    var commentFontSize = PatchGeometry.fontSize;
    // A new comment is created with ArComment's default font
    // name; an existing one keeps its stored font, so the editor
    // measures and draws with the font the confirmed comment
    // will use.
    var commentFontName = 'Courier';
    if (_editingComment) {
      if (_editKind == _EditKind.editComment && _editCommentIndex != null) {
        final index = _editCommentIndex!;
        if (index >= 0 && index < c.program.comments.length) {
          final stored = c.program.comments[index];
          if (stored.fontSize > 0) commentFontSize = stored.fontSize;
          if (stored.fontName.isNotEmpty) commentFontName = stored.fontName;
        }
      }
      // An empty comment is confirmed as the placeholder text.
      final effective = text.trim().isEmpty ? 'Enter your text here.' : text;
      editSize = PatchGeometry.commentSizeForText(
        effective,
        size: commentFontSize,
        fontName: commentFontName,
      );
    } else {
      editSize = PatchGeometry.boxSize(preview!);
    }
    // Empty object text is a pending cancel, shown neutral --
    // not "valid" (M1).
    final valid = _editingComment || preview!.valid;
    final borderColor = valid ? selectedColor : invalidColor;
    OutlineInputBorder border(Color color, double w) => OutlineInputBorder(
      borderRadius: BorderRadius.zero,
      borderSide: BorderSide(color: color, width: w),
    );
    final candidates = _completionCandidates();
    final editWidth = editSize.width * zoom;
    final editHeight = editSize.height * zoom;
    final listWidth = editWidth < 160 ? 160.0 : editWidth;
    final listHeight = candidates.isEmpty
        ? 0.0
        : (candidates.length < _completionMaxVisible
                      ? candidates.length
                      : _completionMaxVisible) *
                  _completionItemHeight +
              2;
    // Below the box, unless that would run off the canvas and
    // there is room above.
    final flipList =
        candidates.isNotEmpty &&
        screenPos.dy + editHeight + listHeight > _viewSize.height &&
        screenPos.dy >= listHeight;
    final box = SizedBox(
      width: editWidth,
      height: editHeight,
      child: Stack(
        children: [
          Positioned.fill(
            child: Focus(
              onKeyEvent: (node, event) {
                if (event is! KeyDownEvent) return KeyEventResult.ignored;
                if (event.logicalKey == LogicalKeyboardKey.escape) {
                  cancelEditing();
                  return KeyEventResult.handled;
                }
                final mod = _platformModifierPressed();
                // IME composition Enter confirms a conversion
                // candidate; it must not commit the box (S5).
                final composing = _editText.value.composing;
                if (composing.isValid && !composing.isCollapsed) {
                  return KeyEventResult.ignored;
                }
                if (!_editingComment) {
                  final list = _completionCandidates();
                  final index = list.isEmpty
                      ? 0
                      : _completionIndex.clamp(0, list.length - 1);
                  if (event.logicalKey == LogicalKeyboardKey.arrowDown &&
                      list.isNotEmpty) {
                    _moveCompletion(1, list.length);
                    return KeyEventResult.handled;
                  }
                  if (event.logicalKey == LogicalKeyboardKey.arrowUp &&
                      list.isNotEmpty) {
                    _moveCompletion(-1, list.length);
                    return KeyEventResult.handled;
                  }
                  if (event.logicalKey == LogicalKeyboardKey.tab) {
                    if (list.isNotEmpty) _acceptCompletion(list[index]);
                    return KeyEventResult.handled;
                  }
                  if (event.logicalKey == LogicalKeyboardKey.enter ||
                      event.logicalKey == LogicalKeyboardKey.numpadEnter) {
                    // Enter accepts the highlighted candidate,
                    // unless the typed word already is that
                    // object, in which case it commits the box.
                    if (list.isNotEmpty &&
                        _editText.text.trim() != list[index]) {
                      _acceptCompletion(list[index]);
                    } else {
                      commitEditing();
                    }
                    return KeyEventResult.handled;
                  }
                }
                if (event.logicalKey == LogicalKeyboardKey.enter &&
                    (!_editingComment || mod)) {
                  commitEditing();
                  return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              },
              child: TextField(
                controller: _editText,
                focusNode: _editFocus,
                autofocus: true,
                expands: true,
                maxLines: null,
                minLines: null,
                textInputAction: _editingComment
                    ? TextInputAction.newline
                    : TextInputAction.done,
                textAlignVertical: _editingComment
                    ? TextAlignVertical.top
                    : TextAlignVertical.center,
                inputFormatters: _editingComment
                    ? null
                    : [FilteringTextInputFormatter.deny(RegExp(r'[\r\n]'))],
                style: TextStyle(
                  color: Colors.black,
                  fontFamily: _editingComment
                      ? commentFontName
                      : PatchGeometry.boxFontFamily,
                  fontFamilyFallback: PatchGeometry.fontFallback,
                  fontSize:
                      (_editingComment
                          ? commentFontSize
                          : PatchGeometry.fontSize) *
                      zoom,
                  // Comments: natural line height, matching the
                  // painter/geometry. Object boxes keep the
                  // single-line 1.0 the painter uses.
                  height: _editingComment ? null : 1.0,
                ),
                cursorColor: selectedColor,
                decoration: InputDecoration(
                  isDense: true,
                  filled: true,
                  fillColor: boxBackground,
                  contentPadding: _editingComment
                      ? EdgeInsets.fromLTRB(
                          PatchGeometry.commentPaddingX * zoom,
                          PatchGeometry.commentPaddingY * zoom,
                          PatchGeometry.commentPaddingX * zoom,
                          PatchGeometry.commentPaddingY * zoom,
                        )
                      : EdgeInsets.symmetric(
                          horizontal: PatchGeometry.textHorizontalMargin * zoom,
                        ),
                  border: border(borderColor, 1.4),
                  enabledBorder: border(borderColor, 1.4),
                  focusedBorder: border(borderColor, 1.6),
                ),
                onChanged: (_) => _refresh(() {
                  _completionActive = !_editingComment;
                  _completionIndex = 0;
                  if (_completionScroll.hasClients) {
                    _completionScroll.jumpTo(0);
                  }
                }),
                // Clicking the console / project pane / a menu /
                // another field commits instead of leaving the
                // editor open over a stale session (H1). Focus
                // stays with the clicked target.
                onTapOutside: (event) {
                  // Clicking a completion candidate is not
                  // clicking away from the editor.
                  if (candidates.isNotEmpty) {
                    final render = context.findRenderObject();
                    if (render is RenderBox) {
                      final listRect = Rect.fromLTWH(
                        screenPos.dx,
                        flipList
                            ? screenPos.dy - listHeight
                            : screenPos.dy + editHeight,
                        listWidth,
                        listHeight,
                      );
                      final globalRect =
                          render.localToGlobal(listRect.topLeft) &
                          listRect.size;
                      if (globalRect.contains(event.position)) return;
                    }
                  }
                  commitEditing(refocusCanvas: false);
                },
                onSubmitted: _editingComment
                    ? null
                    : (_) {
                        // The same Enter that accepted a candidate
                        // must not also commit the completed box.
                        final acceptedAt = _completionAcceptedAt;
                        if (acceptedAt != null &&
                            DateTime.now().difference(acceptedAt) <
                                const Duration(milliseconds: 300)) {
                          return;
                        }
                        commitEditing();
                      },
              ),
            ),
          ),
          // Ports are part of the box while editing too (top inlet
          // row, bottom outlet row), as after confirming.
          if (preview != null && preview.valid)
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(
                  painter: EditPortsPainter(
                    numOfInlets: preview.numOfInlets,
                    numOfOutlets: preview.numOfOutlets,
                    zoom: zoom,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    if (candidates.isEmpty) {
      return Positioned(left: screenPos.dx, top: screenPos.dy, child: box);
    }
    final list = _completionList(candidates, listWidth);
    return Positioned(
      left: screenPos.dx,
      top: flipList ? screenPos.dy - listHeight : screenPos.dy,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: flipList ? [list, box] : [box, list],
      ),
    );
  }
}
