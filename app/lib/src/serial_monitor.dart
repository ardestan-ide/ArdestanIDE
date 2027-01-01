/// Serial monitor panel UI, Dart port of the Java
/// `org.ardestan.gui.info.serialmonitor` package
/// (`SerialMonitorPanel.java` / `SerialMonitor.java`).
///
/// Java parity:
/// - "active" checkbox opens/closes the port selected in the project
///   settings; it reflects the real open state (Java notifyOpen/Close).
/// - "auto scroll" checkbox, ON by default.
/// - Baud-rate dropdown: 300..2000000, default 9600. Changing it while
///   the port is open closes and reopens the port at the new rate
///   (exactly what the Java panel does).
/// - "clear" button empties the received-data area.
/// - Send text field + "send" button; Enter in the field also sends.
/// - "add '\\n'" checkbox appends a line feed to the sent text
///   (OFF by default, as in Java).
/// - "keep output data" checkbox keeps the send field after sending.
/// - Sent bytes are UTF-8 followed by a 0x00 terminator byte, as in
///   Java `SerialMonitor.send()`.
///
/// Deliberate deviations from Java:
/// - Open failures are shown as an inline error line (and sent to the
///   `log` callback) instead of a modal dialog.
/// - Sending while the port is closed logs a hint and keeps the text
///   in the field (Java silently dropped it and cleared the field).
/// - Received bytes are decoded as UTF-8 with malformed sequences
///   replaced (Java used the platform default charset).
/// - The received-data buffer is capped (oldest data is dropped) so a
///   chatty board cannot grow memory without bound.
///
/// The communication layer (controller, backend, native serial
/// ports) lives in `serial_connection.dart` and is re-exported
/// here, so existing imports of this file keep working.
///
/// Integration (importing this file also gives the controller
/// and backend types from `serial_connection.dart`):
///
/// ```dart
/// import 'src/serial_monitor.dart';
///
/// // Owned by the main window so upload can close/reopen the port:
/// final serialMonitor = SerialMonitorController(log: addConsoleLine);
///
/// // In the bottom area, e.g. as one tab next to the console:
/// SerialMonitorPanel(
///   controller: serialMonitor,
///   portName: () => project.setting.portName, // read on every build/toggle
///   log: addConsoleLine,
/// )
///
/// // Around `arduino-cli upload` (no-ops if the monitor is closed):
/// await serialMonitor.closeForUpload();
/// try {
///   ... run upload ...
/// } finally {
///   await serialMonitor.reopenAfterUpload(); // retries while the
/// }                                          // board re-enumerates
///
/// // On window dispose: serialMonitor.dispose();
/// ```
///
/// If no controller is passed, the panel creates and disposes its own
/// (then upload auto-close/reopen is unavailable, so pass one).
library;

import 'dart:async';

import 'package:flutter/material.dart';

import 'serial_connection.dart';

export 'serial_connection.dart';

/// The serial monitor panel (Java `SerialMonitorPanel` layout):
/// control row on top, received data in the middle, send row at the
/// bottom. Put it in the bottom area, e.g. as a tab next to the
/// console; it expands to fill the space it is given.
class SerialMonitorPanel extends StatefulWidget {
  const SerialMonitorPanel({
    super.key,
    required this.portName,
    required this.log,
    this.controller,
  });

  /// Project-selected port, read when "active" is toggled on and
  /// shown in the control row. Return null when none is selected.
  final String? Function() portName;

  /// Sink for status/error lines (e.g. the main console).
  final void Function(String message) log;

  /// Shared controller (needed for upload auto-close/reopen). When
  /// null the panel creates and disposes its own.
  final SerialMonitorController? controller;

  @override
  State<SerialMonitorPanel> createState() => _SerialMonitorPanelState();
}

class _SerialMonitorPanelState extends State<SerialMonitorPanel> {
  late SerialMonitorController _controller;
  late bool _ownsController;
  final TextEditingController _sendField = TextEditingController();
  final ScrollController _scroll = ScrollController();

  bool _autoScroll = true; // Java: selected by default.
  bool _addLineFeed = false; // Java: unselected by default.
  bool _keepOutputData = false;
  int _lastOutputSequence = 0;

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? SerialMonitorController(log: widget.log);
    _controller.addListener(_onControllerChanged);
    _lastOutputSequence = _controller.outputSequence;
  }

  @override
  void didUpdateWidget(SerialMonitorPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Swapping the controller after mount must move the listener
    // (and ownership), not keep listening to the old one (L5).
    if (oldWidget.controller != widget.controller) {
      _controller.removeListener(_onControllerChanged);
      if (_ownsController) _controller.dispose();
      _ownsController = widget.controller == null;
      _controller =
          widget.controller ?? SerialMonitorController(log: widget.log);
      _controller.addListener(_onControllerChanged);
      _lastOutputSequence = _controller.outputSequence;
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_onControllerChanged);
    if (_ownsController) _controller.dispose();
    _sendField.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    // Key on the chunk sequence, not length: at the output cap
    // the length stops changing while data still arrives (M11).
    final sequence = _controller.outputSequence;
    if (_autoScroll && sequence != _lastOutputSequence) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) {
          _scroll.jumpTo(_scroll.position.maxScrollExtent);
        }
      });
    }
    _lastOutputSequence = sequence;
  }

  void _send() {
    if (!_controller.isOpen) {
      widget.log('serial monitor: port is not open, nothing sent.');
      return;
    }
    final fieldText = _sendField.text;
    var text = fieldText;
    if (_addLineFeed) text = '$text\n';
    // Clear only after a successful write (M11), and only if
    // the user has not typed something new meanwhile.
    unawaited(
      _controller.send(text).then((sent) {
        if (sent && !_keepOutputData && _sendField.text == fieldText) {
          _sendField.clear();
        }
      }),
    );
  }

  Widget _checkBox({
    required Key key,
    required String label,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return InkWell(
      onTap: () => onChanged(!value),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Checkbox(
            key: key,
            value: value,
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            onChanged: (v) => onChanged(v ?? false),
          ),
          Text(label),
          const SizedBox(width: 8),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final theme = Theme.of(context);
        final selectedPort = widget.portName();
        final shownPort = _controller.isOpen
            ? _controller.portName
            : selectedPort;
        final error = _controller.lastError;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            // Control row: active / auto scroll | port | baud / clear.
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              // Wrap instead of overflowing in a narrow panel (M11).
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  _checkBox(
                    key: const ValueKey<String>('serial-active'),
                    label: 'active',
                    value: _controller.isOpen,
                    onChanged: (v) {
                      if (!_controller.busy) {
                        unawaited(_controller.setActive(v, widget.portName()));
                      }
                    },
                  ),
                  _checkBox(
                    key: const ValueKey<String>('serial-auto-scroll'),
                    label: 'auto scroll',
                    value: _autoScroll,
                    onChanged: (v) => setState(() => _autoScroll = v),
                  ),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 220),
                    child: Text(
                      shownPort == null || shownPort.isEmpty
                          ? 'no port selected'
                          : 'port: $shownPort',
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  const Text('baud rate:'),
                  const SizedBox(width: 4),
                  DropdownButton<int>(
                    key: const ValueKey<String>('serial-baud-rate'),
                    value: _controller.baudRate,
                    isDense: true,
                    items: <DropdownMenuItem<int>>[
                      // A programmatically set rate outside the
                      // list must not crash the dropdown (L5).
                      for (final rate in <int>{
                        ...serialBaudRates,
                        _controller.baudRate,
                      }.toList()..sort())
                        DropdownMenuItem<int>(
                          value: rate,
                          child: Text('$rate'),
                        ),
                    ],
                    onChanged: _controller.busy
                        ? null
                        : (v) {
                            if (v != null) {
                              unawaited(_controller.setBaudRate(v));
                            }
                          },
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    key: const ValueKey<String>('serial-clear'),
                    onPressed: _controller.clearOutput,
                    child: const Text('clear'),
                  ),
                ],
              ),
            ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
                child: Row(
                  children: <Widget>[
                    Icon(
                      Icons.warning_amber,
                      size: 16,
                      color: theme.colorScheme.error,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        error,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.error,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            // Received data.
            Expanded(
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 8),
                decoration: BoxDecoration(
                  border: Border.all(color: theme.colorScheme.outlineVariant),
                ),
                child: Scrollbar(
                  controller: _scroll,
                  child: SingleChildScrollView(
                    controller: _scroll,
                    padding: const EdgeInsets.all(6),
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: SelectableText(
                        _controller.output,
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            // Send row.
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final fieldAndButton = Row(
                    children: <Widget>[
                      Expanded(
                        child: TextField(
                          key: const ValueKey<String>('serial-send-field'),
                          controller: _sendField,
                          decoration: const InputDecoration(
                            isDense: true,
                            border: OutlineInputBorder(),
                            hintText: 'send data',
                          ),
                          onSubmitted: (_) => _send(),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        key: const ValueKey<String>('serial-send'),
                        onPressed: _send,
                        child: const Text('send'),
                      ),
                    ],
                  );
                  final options = Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      _checkBox(
                        key: const ValueKey<String>('serial-add-line-feed'),
                        label: "add '\\n'",
                        value: _addLineFeed,
                        onChanged: (v) => setState(() => _addLineFeed = v),
                      ),
                      _checkBox(
                        key: const ValueKey<String>('serial-keep-output'),
                        label: 'keep output data',
                        value: _keepOutputData,
                        onChanged: (v) => setState(() => _keepOutputData = v),
                      ),
                    ],
                  );
                  if (constraints.maxWidth < 680) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[fieldAndButton, options],
                    );
                  }
                  return Row(
                    children: <Widget>[
                      Expanded(child: fieldAndButton),
                      const SizedBox(width: 8),
                      options,
                    ],
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }
}
