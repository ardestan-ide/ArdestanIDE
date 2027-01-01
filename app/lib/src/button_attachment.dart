import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ardestan/ardestan.dart';
import 'package:flutter/material.dart';

import 'common_dialogs.dart';
import 'pdf_viewer.dart';

/// Opening/printing a button annotation's embedded document.
///
/// A PDF button opens a tab ([AttachmentTabView]) rendering
/// the PDF in the tab (see pdf_viewer.dart: pdfrx_engine, a
/// pure-Dart package, so still no Flutter plugin and no
/// Windows Developer Mode / symlink requirement), with
/// "Open in system viewer" / "Print" in its toolbar and in
/// the File menu; those extract the embedded bytes to a temp
/// file and hand it to the OS. If the PDF cannot be rendered
/// in the tab, the tab falls back to a launcher view with the
/// document info and the same two buttons. An image button
/// opens a popup dialog showing the image fit-to-window with
/// Print / Close. Printing writes the
/// decoded bytes to a temp file and invokes the OS print
/// path: `mspaint /pt <file>` on Windows for images (the
/// PowerShell Print verb for PDFs, which mspaint cannot
/// print), `lpr <file>` on macOS/Linux. Command construction
/// is pure and unit-tested, like open_in_file_manager.dart;
/// failures surface in the dialog/tab, never silently.

/// Decoded attachment bytes, or null when [data] is missing
/// or its base64 does not decode.
Uint8List? attachmentBytes(ArAttachmentData? data) {
  if (data == null) return null;
  try {
    return base64Decode(data.base64.replaceAll(RegExp(r'\s+'), ''));
  } catch (_) {
    return null;
  }
}

/// Safe temp-file name for an extracted attachment: the
/// button's file name reduced to its basename with path
/// separators / control characters removed, or a fallback
/// from the kind/mime when nothing usable remains.
String attachmentTempFileName(ArPatchButton button, ArAttachmentData? data) {
  var name = button.fileName.split(RegExp(r'[/\\]')).last.trim();
  name = name.replaceAll(RegExp(r'[\x00-\x1f<>:"|?*]'), '_');
  if (name.isEmpty || name == '.' || name == '..') {
    final ext = switch (data?.mime) {
      'application/pdf' => 'pdf',
      'image/jpeg' => 'jpg',
      'image/png' => 'png',
      _ => button.isPdf ? 'pdf' : 'png',
    };
    name = 'attachment.$ext';
  }
  return name;
}

/// Write [bytes] to a fresh temp directory under the
/// attachment's file name and return the file. The directory
/// is left for the OS temp cleanup: the external viewer /
/// print spooler may still be reading it after we return.
Future<File> extractAttachment(
  ArPatchButton button,
  ArAttachmentData? data,
  Uint8List bytes,
) async {
  final dir = await Directory.systemTemp.createTemp('ardestan-attachment-');
  final file = File('${dir.path}/${attachmentTempFileName(button, data)}');
  await file.writeAsBytes(bytes, flush: true);
  return file;
}

/// The OS command that prints [path].
///
/// - Windows, image: `mspaint /pt <file>` (print to the
///   default printer).
/// - Windows, PDF: mspaint cannot print PDFs, so the shell
///   Print verb via PowerShell `Start-Process -Verb Print`,
///   which hands the file to the registered PDF viewer's
///   print handler.
/// - macOS/Linux: `lpr <file>` (CUPS; images and PDFs alike).
({String executable, List<String> arguments}) printCommand(
  String path, {
  required bool isPdf,
  String? operatingSystem,
}) {
  switch (operatingSystem ?? Platform.operatingSystem) {
    case 'windows':
      if (isPdf) {
        // Single-quote the path for PowerShell, doubling any
        // embedded single quote.
        final quoted = "'${path.replaceAll("'", "''")}'";
        return (
          executable: 'powershell',
          arguments: [
            '-NoProfile',
            '-Command',
            'Start-Process -FilePath $quoted -Verb Print',
          ],
        );
      }
      return (executable: 'mspaint', arguments: ['/pt', path]);
    default:
      return (executable: 'lpr', arguments: [path]);
  }
}

/// The OS command that opens [path] in its default viewer.
({String executable, List<String> arguments}) openCommand(
  String path, {
  String? operatingSystem,
}) {
  switch (operatingSystem ?? Platform.operatingSystem) {
    case 'windows':
      return (executable: 'cmd', arguments: ['/c', 'start', '', path]);
    case 'macos':
      return (executable: 'open', arguments: [path]);
    default:
      return (executable: 'xdg-open', arguments: [path]);
  }
}

/// Extract and print the attachment. Throws with a readable
/// message when the data is missing/undecodable or the print
/// command fails (non-zero exit, stderr included).
Future<void> printAttachment(
  ArPatchButton button,
  ArAttachmentData? data,
) async {
  final bytes = attachmentBytes(data);
  if (bytes == null) {
    throw const AttachmentException(
      'The embedded document is missing or corrupt, so it '
      'cannot be printed.',
    );
  }
  final file = await extractAttachment(button, data, bytes);
  final command = printCommand(file.path, isPdf: button.isPdf);
  final result = await Process.run(command.executable, command.arguments);
  if (result.exitCode != 0) {
    final stderr = '${result.stderr}'.trim();
    throw AttachmentException(
      'Printing failed (${command.executable} exited with '
      'code ${result.exitCode})${stderr.isEmpty ? '.' : ': $stderr'}',
    );
  }
}

/// Extract and open the attachment in the system viewer.
/// Throws [AttachmentException] when the data is
/// missing/undecodable or the viewer cannot be started.
Future<void> openAttachmentInSystemViewer(
  ArPatchButton button,
  ArAttachmentData? data,
) async {
  final bytes = attachmentBytes(data);
  if (bytes == null) {
    throw const AttachmentException(
      'The embedded document is missing or corrupt, so it '
      'cannot be opened.',
    );
  }
  final file = await extractAttachment(button, data, bytes);
  final command = openCommand(file.path);
  await Process.start(
    command.executable,
    command.arguments,
    mode: ProcessStartMode.detached,
  );
}

class AttachmentException implements Exception {
  const AttachmentException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Popup for an image button: the image fit to the window,
/// with Print and Close. Missing/corrupt data shows an
/// explanation instead of the image; print failures are
/// shown in the dialog.
Future<void> showButtonImageDialog(
  BuildContext context, {
  required ArPatchButton button,
  required ArAttachmentData? data,
  Future<void> Function()? onPrint,
}) {
  return showDialog<void>(
    context: context,
    builder: (context) => _ButtonImageDialog(
      button: button,
      data: data,
      onPrint: onPrint ?? () => printAttachment(button, data),
    ),
  );
}

class _ButtonImageDialog extends StatefulWidget {
  const _ButtonImageDialog({
    required this.button,
    required this.data,
    required this.onPrint,
  });

  final ArPatchButton button;
  final ArAttachmentData? data;
  final Future<void> Function() onPrint;

  @override
  State<_ButtonImageDialog> createState() => _ButtonImageDialogState();
}

class _ButtonImageDialogState extends State<_ButtonImageDialog> {
  String? _status;
  bool _printing = false;

  Future<void> _print() async {
    setState(() {
      _printing = true;
      _status = null;
    });
    try {
      await widget.onPrint();
      if (mounted) setState(() => _status = 'Sent to the printer.');
    } catch (e) {
      if (mounted) {
        setState(() => _status = e is AttachmentException ? e.message : '$e');
      }
    } finally {
      if (mounted) setState(() => _printing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final button = widget.button;
    final bytes = attachmentBytes(widget.data);
    final title = button.label.isNotEmpty
        ? button.label
        : (button.fileName.isNotEmpty ? button.fileName : 'Image');
    return AlertDialog(
      title: Text(title),
      content: SizedBox(
        width: dialogContentWidth(context, 900),
        height: dialogContentHeight(context, 700),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: bytes == null
                  ? const Center(
                      child: Text(
                        'The image embedded in this button is '
                        'missing or corrupt.',
                        textAlign: TextAlign.center,
                      ),
                    )
                  : Image.memory(
                      bytes,
                      fit: BoxFit.contain,
                      errorBuilder: (context, error, stack) => const Center(
                        child: Text(
                          'The embedded image could not be displayed.',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
            ),
            if (button.fileName.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                button.fileName,
                style: const TextStyle(color: Color(0xFF616161), fontSize: 12),
              ),
            ],
            if (_status != null) ...[
              const SizedBox(height: 8),
              Text(_status!, style: const TextStyle(fontSize: 12)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _printing || bytes == null ? null : _print,
          child: const Text('Print'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

/// Body of a PDF button's tab: the PDF rendered in the tab
/// ([PdfViewer], with "Open in system viewer" / "Print" in
/// its toolbar; the File menu offers the same actions for the
/// active PDF tab). When the embedded document is missing/
/// corrupt or cannot be rendered, the tab falls back to a
/// launcher view: document info (label, file name, size) with
/// the same two buttons, which extract the embedded PDF to a
/// temp file for the OS viewer/printer. Errors are shown in
/// the tab.
class AttachmentTabView extends StatefulWidget {
  const AttachmentTabView({
    super.key,
    required this.button,
    required this.data,
    this.onOpen,
    this.onPrint,
    this.controller,
    this.loader,
    this.stateKey,
  });

  final ArPatchButton button;
  final ArAttachmentData? data;

  /// Injectable for tests; normally the OS viewer/printer.
  final Future<void> Function()? onOpen;
  final Future<void> Function()? onPrint;

  /// Lets the main window's zoom menu/shortcuts drive the
  /// viewer while this tab is active.
  final PdfViewerController? controller;

  /// Injectable for tests; normally PDFium via pdfrx_engine.
  final PdfDocumentLoader? loader;

  /// Tab identity for preserving zoom/page across tab switches
  /// (see [PdfViewer.stateKey]).
  final int? stateKey;

  @override
  State<AttachmentTabView> createState() => _AttachmentTabViewState();
}

class _AttachmentTabViewState extends State<AttachmentTabView> {
  String? _status;
  bool _busy = false;
  Object? _renderError;

  @override
  void didUpdateWidget(AttachmentTabView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.data, widget.data) ||
        !identical(oldWidget.button, widget.button)) {
      _renderError = null;
      _status = null;
    }
  }

  Future<void> _run(Future<void> Function() action, String done) async {
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      await action();
      if (mounted) setState(() => _status = done);
    } catch (e) {
      if (mounted) {
        setState(() => _status = e is AttachmentException ? e.message : '$e');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _open() => _run(
    widget.onOpen ??
        () => openAttachmentInSystemViewer(widget.button, widget.data),
    'Opened in the system viewer.',
  );

  Future<void> _print() => _run(
    widget.onPrint ?? () => printAttachment(widget.button, widget.data),
    'Sent to the printer.',
  );

  @override
  Widget build(BuildContext context) {
    final button = widget.button;
    final bytes = attachmentBytes(widget.data);
    if (bytes != null && button.isPdf && _renderError == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: PdfViewer(
              bytes: bytes,
              fileName: button.fileName.isNotEmpty
                  ? button.fileName
                  : '(unnamed document)',
              sizeLabel: PatchPdfGenerator.formatByteSize(bytes.length),
              loader: widget.loader ?? loadPdfWithPdfium,
              controller: widget.controller,
              stateKey: widget.stateKey,
              onOpen: _open,
              onPrint: _print,
              actionsEnabled: !_busy,
              onLoadError: (error) {
                if (mounted) setState(() => _renderError = error);
              },
            ),
          ),
          if (_status != null)
            Container(
              color: const Color(0xFFF5F5F5),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Text(_status!, style: const TextStyle(fontSize: 12)),
            ),
        ],
      );
    }
    return _launcher(bytes);
  }

  /// Fallback when the PDF cannot be rendered in the tab (or
  /// the data is missing/corrupt): document info with "Open in
  /// system viewer" and "Print" buttons.
  Widget _launcher(Uint8List? bytes) {
    final button = widget.button;
    final fileName = button.fileName.isNotEmpty
        ? button.fileName
        : '(unnamed document)';
    return Container(
      color: Colors.white,
      alignment: Alignment.center,
      padding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Icon(
              button.isPdf
                  ? Icons.picture_as_pdf_outlined
                  : Icons.image_outlined,
              size: 56,
              color: const Color(0xFF616161),
            ),
            const SizedBox(height: 16),
            Text(
              button.label.isNotEmpty ? button.label : fileName,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Text(
              bytes == null
                  ? '$fileName\nThe embedded document is missing or corrupt.'
                  : '$fileName · ${PatchPdfGenerator.formatByteSize(bytes.length)}',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Color(0xFF616161)),
            ),
            if (_renderError != null) ...[
              const SizedBox(height: 8),
              Text(
                'This PDF could not be rendered in the tab '
                '($_renderError). It can still be opened in the '
                'system viewer or printed.',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Color(0xFF616161)),
              ),
            ],
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: _busy || bytes == null ? null : _open,
              icon: const Icon(Icons.open_in_new),
              label: const Text('Open in system viewer'),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _busy || bytes == null ? null : _print,
              icon: const Icon(Icons.print_outlined),
              label: const Text('Print'),
            ),
            if (_status != null) ...[
              const SizedBox(height: 16),
              Text(_status!, textAlign: TextAlign.center),
            ],
          ],
        ),
      ),
    );
  }
}
