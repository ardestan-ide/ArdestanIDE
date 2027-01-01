import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdfrx_engine/pdfrx_engine.dart' as pdfrx;

/// In-tab PDF rendering for a PDF button's attachment tab.
///
/// Rendering uses pdfrx_engine, a pure-Dart package (no Flutter
/// plugin, so no Windows Developer Mode / symlink requirement,
/// unlike the pdfrx plugin itself): its pdfium_dart dependency
/// downloads PDFium at build time through a Dart native-assets
/// hook and bundles it with the app. The first build therefore
/// needs network access; the downloaded library is cached under
/// .dart_tool afterwards. Only the engine is used, not the
/// pdfrx viewer widget, so the viewer UI here is Ardestan's own:
/// continuous vertical scrolling, zoom (toolbar, Edit menu,
/// Ctrl+wheel, Ctrl+=/-), fit width / fit page / actual size,
/// and page navigation (previous/next, page number field,
/// PageUp/PageDown).
///
/// [PdfRenderDocument]/[PdfDocumentLoader] abstract the engine
/// so widget tests can inject a fake document instead of the
/// native library.

/// A loaded PDF ready to render pages from.
abstract class PdfRenderDocument {
  int get pageCount;

  /// Page size in PDF points (1/72 inch), rotation applied.
  Size pageSize(int index);

  /// Render page [index] at [pixelWidth] pixels wide.
  Future<ui.Image> renderPage(int index, int pixelWidth);

  Future<void> dispose();
}

/// Opens [bytes] as a PDF. [sourceName] identifies the document
/// to the engine and must be unique per distinct document.
typedef PdfDocumentLoader =
    Future<PdfRenderDocument> Function(Uint8List bytes, String sourceName);

Future<void>? _engineInit;
int _sourceCounter = 0;

/// Initialize PDFium once. A failed initialization is not
/// cached, so a later tab can retry (e.g. after the library
/// becomes available).
Future<void> ensurePdfEngineInitialized() {
  final existing = _engineInit;
  if (existing != null) return existing;
  final future = () async {
    // Point the pdfium_dart loader at the bundled library when
    // it can be found next to the executable / in the build
    // tree. This matters on macOS, where the loader otherwise
    // assumes PDFium is linked into the app by the
    // pdfium_flutter plugin's XCFramework (Ardestan has no
    // plugin; the native-assets hook bundles libpdfium.dylib),
    // and under `flutter test`, where the library sits in
    // build/native_assets instead of the app bundle layout.
    if (pdfrx.Pdfrx.pdfiumModulePath == null) {
      final libraryName = Platform.isWindows
          ? 'pdfium.dll'
          : Platform.isMacOS
          ? 'libpdfium.dylib'
          : 'libpdfium.so';
      final exeDir = File(Platform.resolvedExecutable).parent.path;
      final osDir = Platform.isWindows
          ? 'windows'
          : Platform.isMacOS
          ? 'macos'
          : 'linux';
      for (final candidate in [
        '$exeDir/$libraryName',
        '$exeDir/lib/$libraryName',
        '$exeDir/../Frameworks/$libraryName',
        '$exeDir/../lib/$libraryName',
        '${Directory.current.path}/build/native_assets/$osDir/$libraryName',
      ]) {
        if (File(candidate).existsSync()) {
          pdfrx.Pdfrx.pdfiumModulePath = candidate;
          break;
        }
      }
    }
    await pdfrx.pdfrxInitialize();
  }();
  _engineInit = future;
  future.then(
    (_) {},
    onError: (Object _) {
      if (identical(_engineInit, future)) _engineInit = null;
    },
  );
  return future;
}

/// Default [PdfDocumentLoader]: PDFium via pdfrx_engine.
Future<PdfRenderDocument> loadPdfWithPdfium(
  Uint8List bytes,
  String sourceName,
) async {
  // A missing/broken PDFium library can leave the engine's
  // worker hanging instead of throwing; time out so the tab
  // falls back to the launcher view instead of loading forever.
  final document =
      await () async {
        await ensurePdfEngineInitialized();
        return pdfrx.PdfDocument.openData(
          bytes,
          sourceName: 'ardestan:${_sourceCounter++}:$sourceName',
        );
      }().timeout(
        const Duration(seconds: 30),
        onTimeout: () => throw TimeoutException(
          'Timed out loading the PDF rendering engine.',
        ),
      );
  if (document.pages.isEmpty) {
    await document.dispose();
    throw const FormatException('The PDF has no pages.');
  }
  return _PdfiumDocument(document);
}

class _PdfiumDocument implements PdfRenderDocument {
  _PdfiumDocument(this._document);

  final pdfrx.PdfDocument _document;

  @override
  int get pageCount => _document.pages.length;

  @override
  Size pageSize(int index) {
    final page = _document.pages[index];
    return Size(page.width, page.height);
  }

  @override
  Future<ui.Image> renderPage(int index, int pixelWidth) async {
    final page = _document.pages[index];
    final pixelHeight = math.max(
      1,
      (pixelWidth * page.height / page.width).round(),
    );
    final rendered = await page.render(
      fullWidth: pixelWidth.toDouble(),
      fullHeight: pixelHeight.toDouble(),
    );
    if (rendered == null) {
      throw StateError('PDFium could not render page ${index + 1}.');
    }
    try {
      final completer = Completer<ui.Image>();
      ui.decodeImageFromPixels(
        rendered.pixels,
        rendered.width,
        rendered.height,
        ui.PixelFormat.bgra8888,
        completer.complete,
      );
      return await completer.future;
    } finally {
      rendered.dispose();
    }
  }

  @override
  Future<void> dispose() => _document.dispose();
}

/// Lets the main window's Edit menu / zoom shortcuts drive the
/// PDF viewer in the active tab. Only the active tab's viewer
/// is mounted, so at most one viewer is attached at a time.
class PdfViewerController {
  void Function()? _zoomIn;
  void Function()? _zoomOut;

  bool get isAttached => _zoomIn != null;

  void zoomIn() => _zoomIn?.call();
  void zoomOut() => _zoomOut?.call();

  void _attach(void Function() zoomIn, void Function() zoomOut) {
    _zoomIn = zoomIn;
    _zoomOut = zoomOut;
  }

  void _detach(void Function() zoomIn) {
    if (identical(_zoomIn, zoomIn)) {
      _zoomIn = null;
      _zoomOut = null;
    }
  }
}

/// The PDF tab body: toolbar (document info, page navigation,
/// zoom, fit modes, Open in system viewer / Print) over a
/// continuously scrolling page view. Load failures are reported
/// through [onLoadError] so the tab can fall back to the
/// launcher view; this widget shows a loading indicator until
/// the document is ready.
class PdfViewer extends StatefulWidget {
  const PdfViewer({
    super.key,
    required this.bytes,
    required this.fileName,
    required this.sizeLabel,
    this.loader = loadPdfWithPdfium,
    this.controller,
    this.onOpen,
    this.onPrint,
    this.actionsEnabled = true,
    this.onLoadError,
    this.stateKey,
  });

  final Uint8List bytes;
  final String fileName;

  /// Human-readable embedded size, e.g. "1.2 MB".
  final String sizeLabel;
  final PdfDocumentLoader loader;
  final PdfViewerController? controller;

  /// Open in the system viewer / print the embedded PDF.
  final Future<void> Function()? onOpen;
  final Future<void> Function()? onPrint;
  final bool actionsEnabled;

  /// Called once if the document cannot be loaded/rendered.
  final void Function(Object error)? onLoadError;

  /// Identity of the tab (document id) whose zoom/page should
  /// survive switching to another tab and back: only the
  /// active tab's viewer is mounted, so the state is kept in a
  /// small static map keyed by this.
  final int? stateKey;

  @override
  State<PdfViewer> createState() => _PdfViewerState();
}

class _PdfViewerState extends State<PdfViewer> {
  /// Zoom/page per tab, restored when the tab is shown again.
  static final Map<int, ({double zoom, int page})> _savedStates = {};

  static const double _pagePadding = 16;
  static const double _pageSpacing = 16;
  static const double _minZoom = 0.1;
  static const double _maxZoom = 8;

  PdfRenderDocument? _document;
  bool _loadFailed = false;

  /// Zoom relative to fit-width (1.0 = widest page fills the
  /// viewport width).
  double _zoom = 1;
  int _currentPage = 0;

  final ScrollController _vertical = ScrollController();
  final ScrollController _horizontal = ScrollController();
  final TextEditingController _pageField = TextEditingController(text: '1');
  final FocusNode _pageFieldFocus = FocusNode();
  final FocusNode _viewerFocus = FocusNode();

  /// Last layout metrics, for scroll-offset math outside build.
  Size _viewport = Size.zero;
  double _fitScale = 1;
  List<double> _pageOffsets = const [];
  List<double> _pageHeights = const [];

  bool _modifierDown = false;

  void _saveState() {
    final key = widget.stateKey;
    if (key != null) {
      _savedStates[key] = (zoom: _zoom, page: _currentPage);
    }
  }

  @override
  void initState() {
    super.initState();
    final saved = widget.stateKey == null
        ? null
        : _savedStates[widget.stateKey];
    if (saved != null) {
      _zoom = saved.zoom;
      _currentPage = saved.page;
      _pageField.text = '${saved.page + 1}';
    }
    widget.controller?._attach(_zoomIn, _zoomOut);
    _vertical.addListener(_onScroll);
    HardwareKeyboard.instance.addHandler(_onHardwareKey);
    _load();
  }

  @override
  void didUpdateWidget(PdfViewer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller?._detach(_zoomIn);
      widget.controller?._attach(_zoomIn, _zoomOut);
    }
    if (!identical(oldWidget.bytes, widget.bytes)) {
      _document?.dispose();
      _document = null;
      _loadFailed = false;
      _zoom = 1;
      _currentPage = 0;
      _pageField.text = '1';
      _load();
    }
  }

  @override
  void dispose() {
    _saveState();
    widget.controller?._detach(_zoomIn);
    HardwareKeyboard.instance.removeHandler(_onHardwareKey);
    _vertical.removeListener(_onScroll);
    _vertical.dispose();
    _horizontal.dispose();
    _pageField.dispose();
    _pageFieldFocus.dispose();
    _viewerFocus.dispose();
    _document?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final document = await widget.loader(widget.bytes, widget.fileName);
      if (!mounted) {
        await document.dispose();
        return;
      }
      setState(() => _document = document);
      // Restore the saved page position once layout knows the
      // page offsets.
      if (_currentPage > 0) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _pageOffsets.isNotEmpty) {
            _goToPage(_currentPage);
          }
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _loadFailed = true);
      widget.onLoadError?.call(e);
    }
  }

  bool _onHardwareKey(KeyEvent event) {
    // Track Ctrl/Cmd so Ctrl+wheel zooms instead of scrolling
    // (the scroll views are disabled while it is held).
    final down =
        HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed;
    if (down != _modifierDown && mounted) {
      setState(() => _modifierDown = down);
    }
    return false;
  }

  void _onScroll() {
    if (_pageOffsets.isEmpty || !_vertical.hasClients) return;
    final probe = _vertical.offset + _viewport.height / 3;
    var page = 0;
    for (var i = 0; i < _pageOffsets.length; i++) {
      if (_pageOffsets[i] <= probe) page = i;
    }
    if (page != _currentPage && mounted) {
      setState(() => _currentPage = page);
      _saveState();
      if (!_pageFieldFocus.hasFocus) {
        _pageField.text = '${page + 1}';
      }
    }
  }

  void _goToPage(int index) {
    final document = _document;
    if (document == null || _pageOffsets.isEmpty) return;
    final target = index.clamp(0, document.pageCount - 1);
    setState(() => _currentPage = target);
    _saveState();
    _pageField.text = '${target + 1}';
    if (!_vertical.hasClients) return;
    final offset = math.min(
      _pageOffsets[target],
      _vertical.position.maxScrollExtent,
    );
    _vertical.animateTo(
      offset,
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
    );
  }

  void _setZoom(double zoom) {
    final clamped = zoom.clamp(_minZoom, _maxZoom);
    if (clamped == _zoom) return;
    final ratio = clamped / _zoom;
    final verticalOffset = _vertical.hasClients ? _vertical.offset : 0.0;
    final horizontalOffset = _horizontal.hasClients ? _horizontal.offset : 0.0;
    setState(() => _zoom = clamped);
    _saveState();
    // Keep roughly the same content in view: page offsets scale
    // with the zoom (padding/spacing aside).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_vertical.hasClients) {
        _vertical.jumpTo(
          (verticalOffset * ratio).clamp(
            0.0,
            _vertical.position.maxScrollExtent,
          ),
        );
      }
      if (_horizontal.hasClients) {
        final center = horizontalOffset + _viewport.width / 2;
        _horizontal.jumpTo(
          (center * ratio - _viewport.width / 2).clamp(
            0.0,
            _horizontal.position.maxScrollExtent,
          ),
        );
      }
      _onScroll();
    });
  }

  void _zoomIn() => _setZoom(_zoom * 1.25);
  void _zoomOut() => _setZoom(_zoom / 1.25);

  void _fitWidth() => _setZoom(1);

  void _fitPage() {
    final document = _document;
    if (document == null) return;
    final pageHeight = document.pageSize(_currentPage).height * _fitScale;
    if (pageHeight <= 0) return;
    _setZoom((_viewport.height - _pagePadding * 2) / pageHeight);
  }

  void _actualSize() {
    if (_fitScale > 0) _setZoom(1 / _fitScale);
  }

  KeyEventResult _onViewerKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.pageDown) {
      _goToPage(_currentPage + 1);
    } else if (key == LogicalKeyboardKey.pageUp) {
      _goToPage(_currentPage - 1);
    } else if (key == LogicalKeyboardKey.home) {
      _goToPage(0);
    } else if (key == LogicalKeyboardKey.end) {
      _goToPage((_document?.pageCount ?? 1) - 1);
    } else if (key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.arrowUp) {
      if (_vertical.hasClients) {
        final delta = key == LogicalKeyboardKey.arrowDown ? 80.0 : -80.0;
        _vertical.jumpTo(
          (_vertical.offset + delta).clamp(
            0.0,
            _vertical.position.maxScrollExtent,
          ),
        );
      }
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is PointerScrollEvent && _modifierDown) {
      _setZoom(_zoom * math.exp(-event.scrollDelta.dy / 400));
    }
  }

  @override
  Widget build(BuildContext context) {
    final document = _document;
    if (document == null) {
      return Container(
        color: const Color(0xFFECECEC),
        alignment: Alignment.center,
        child: Text(
          _loadFailed
              ? 'Could not render this PDF.'
              : 'Loading ${widget.fileName}…',
          style: const TextStyle(color: Color(0xFF616161)),
        ),
      );
    }
    // Compute the fit-width scale from the width here, before
    // the toolbar reads it for the zoom percentage; the page
    // view's own layout only refines the viewport height.
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxPageWidth = [
          for (var i = 0; i < document.pageCount; i++)
            document.pageSize(i).width,
        ].reduce(math.max);
        _fitScale =
            math.max(100.0, constraints.maxWidth - _pagePadding * 2) /
            maxPageWidth;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _toolbar(document),
            const Divider(height: 1),
            Expanded(child: _pageView(document)),
          ],
        );
      },
    );
  }

  Widget _toolbar(PdfRenderDocument document) {
    final percent = (_fitScale * _zoom * 100).round();
    return Container(
      color: const Color(0xFFF5F5F5),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Wrap(
        spacing: 4,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 280),
            child: Text(
              '${widget.fileName} · ${widget.sizeLabel}',
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12),
            ),
          ),
          const SizedBox(width: 8),
          IconButton(
            tooltip: 'Previous page (PageUp)',
            icon: const Icon(Icons.keyboard_arrow_up),
            onPressed: _currentPage > 0
                ? () => _goToPage(_currentPage - 1)
                : null,
          ),
          SizedBox(
            width: 52,
            child: TextField(
              controller: _pageField,
              focusNode: _pageFieldFocus,
              textAlign: TextAlign.center,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: const InputDecoration(
                isDense: true,
                border: OutlineInputBorder(),
                contentPadding: EdgeInsets.symmetric(vertical: 6),
              ),
              onSubmitted: (value) {
                final page = int.tryParse(value);
                if (page != null) {
                  _goToPage(page - 1);
                } else {
                  _pageField.text = '${_currentPage + 1}';
                }
                _viewerFocus.requestFocus();
              },
            ),
          ),
          Text('/ ${document.pageCount}'),
          IconButton(
            tooltip: 'Next page (PageDown)',
            icon: const Icon(Icons.keyboard_arrow_down),
            onPressed: _currentPage < document.pageCount - 1
                ? () => _goToPage(_currentPage + 1)
                : null,
          ),
          const SizedBox(width: 8),
          IconButton(
            tooltip: 'Zoom out (Ctrl+-)',
            icon: const Icon(Icons.remove),
            onPressed: _zoomOut,
          ),
          SizedBox(
            width: 56,
            child: Text(
              '$percent%',
              key: const ValueKey('pdfZoomPercent'),
              textAlign: TextAlign.center,
            ),
          ),
          IconButton(
            tooltip: 'Zoom in (Ctrl+=)',
            icon: const Icon(Icons.add),
            onPressed: _zoomIn,
          ),
          TextButton(onPressed: _fitWidth, child: const Text('Fit width')),
          TextButton(onPressed: _fitPage, child: const Text('Fit page')),
          TextButton(onPressed: _actualSize, child: const Text('100%')),
          const SizedBox(width: 8),
          OutlinedButton.icon(
            onPressed: widget.actionsEnabled ? widget.onOpen : null,
            icon: const Icon(Icons.open_in_new, size: 16),
            label: const Text('Open in system viewer'),
          ),
          OutlinedButton.icon(
            onPressed: widget.actionsEnabled ? widget.onPrint : null,
            icon: const Icon(Icons.print_outlined, size: 16),
            label: const Text('Print'),
          ),
        ],
      ),
    );
  }

  Widget _pageView(PdfRenderDocument document) {
    return LayoutBuilder(
      builder: (context, constraints) {
        _viewport = constraints.biggest;
        final sizes = [
          for (var i = 0; i < document.pageCount; i++) document.pageSize(i),
        ];
        final maxPageWidth = sizes.map((s) => s.width).reduce(math.max);
        final scale = _fitScale * _zoom;
        _pageHeights = [for (final s in sizes) s.height * scale];
        _pageOffsets = [];
        var offset = _pagePadding;
        for (final height in _pageHeights) {
          _pageOffsets.add(offset);
          offset += height + _pageSpacing;
        }
        final contentWidth = math.max(
          _viewport.width,
          maxPageWidth * scale + _pagePadding * 2,
        );
        final devicePixelRatio = MediaQuery.devicePixelRatioOf(context);
        final physics = _modifierDown
            ? const NeverScrollableScrollPhysics()
            : const ClampingScrollPhysics();
        return Focus(
          focusNode: _viewerFocus,
          autofocus: true,
          onKeyEvent: _onViewerKey,
          child: Listener(
            onPointerSignal: _onPointerSignal,
            child: GestureDetector(
              onTap: _viewerFocus.requestFocus,
              child: Container(
                color: const Color(0xFFECECEC),
                child: Scrollbar(
                  controller: _vertical,
                  child: Scrollbar(
                    controller: _horizontal,
                    notificationPredicate: (notification) =>
                        notification.metrics.axis == Axis.horizontal,
                    child: SingleChildScrollView(
                      controller: _horizontal,
                      scrollDirection: Axis.horizontal,
                      physics: physics,
                      child: SizedBox(
                        width: contentWidth,
                        child: ListView.builder(
                          controller: _vertical,
                          physics: physics,
                          padding: const EdgeInsets.symmetric(
                            vertical: _pagePadding,
                          ),
                          itemCount: document.pageCount,
                          itemBuilder: (context, index) {
                            final displayWidth = sizes[index].width * scale;
                            final pixelWidth = (displayWidth * devicePixelRatio)
                                .round()
                                .clamp(200, 3000);
                            return Padding(
                              padding: EdgeInsets.only(
                                bottom: index == document.pageCount - 1
                                    ? 0
                                    : _pageSpacing,
                              ),
                              child: Center(
                                child: _PdfPageView(
                                  key: ValueKey(index),
                                  document: document,
                                  index: index,
                                  displaySize: Size(
                                    displayWidth,
                                    _pageHeights[index],
                                  ),
                                  pixelWidth: pixelWidth,
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// One rendered page. Re-renders (debounced) when the required
/// pixel width changes with zoom/resize, keeping the previous
/// bitmap scaled in the meantime so zooming stays smooth.
class _PdfPageView extends StatefulWidget {
  const _PdfPageView({
    super.key,
    required this.document,
    required this.index,
    required this.displaySize,
    required this.pixelWidth,
  });

  final PdfRenderDocument document;
  final int index;
  final Size displaySize;
  final int pixelWidth;

  @override
  State<_PdfPageView> createState() => _PdfPageViewState();
}

class _PdfPageViewState extends State<_PdfPageView> {
  ui.Image? _image;
  int _renderedPixelWidth = 0;
  Object? _error;
  Timer? _debounce;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _render();
  }

  @override
  void didUpdateWidget(_PdfPageView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.document, widget.document) ||
        oldWidget.index != widget.index) {
      _image?.dispose();
      _image = null;
      _renderedPixelWidth = 0;
      _error = null;
      _render();
    } else if ((widget.pixelWidth - _renderedPixelWidth).abs() >
        _renderedPixelWidth * 0.1) {
      _debounce?.cancel();
      _debounce = Timer(const Duration(milliseconds: 150), _render);
    }
  }

  @override
  void dispose() {
    _generation++;
    _debounce?.cancel();
    _image?.dispose();
    super.dispose();
  }

  Future<void> _render() async {
    final generation = ++_generation;
    final pixelWidth = widget.pixelWidth;
    try {
      final image = await widget.document.renderPage(widget.index, pixelWidth);
      if (!mounted || generation != _generation) {
        image.dispose();
        return;
      }
      final old = _image;
      setState(() {
        _image = image;
        _renderedPixelWidth = pixelWidth;
        _error = null;
      });
      old?.dispose();
    } catch (e) {
      if (mounted && generation == _generation) {
        setState(() => _error = e);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: widget.displaySize.width,
      height: widget.displaySize.height,
      decoration: const BoxDecoration(
        color: Colors.white,
        boxShadow: [
          BoxShadow(
            color: Color(0x33000000),
            blurRadius: 6,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: _image != null
          ? RawImage(image: _image, fit: BoxFit.fill)
          : Center(
              child: Text(
                _error == null
                    ? 'Page ${widget.index + 1}…'
                    : 'Page ${widget.index + 1} could not be rendered.',
                style: const TextStyle(color: Color(0xFF616161)),
              ),
            ),
    );
  }
}
