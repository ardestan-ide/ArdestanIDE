/// Serial communication layer for the serial monitor: connection
/// state ([SerialMonitorController]), the [SerialBackend]
/// interface, and the native backends. No widgets here; the panel
/// UI is in `serial_monitor.dart`, which re-exports this library.
/// Dart port of the Java `org.ardestan.gui.info.serialmonitor`
/// package (`SerialMonitor.java`; panel parity notes are in
/// `serial_monitor.dart`).
///
/// Backends (no pub dependencies; `dart:ffi` + the already-declared
/// `package:ffi`):
/// - Windows: kernel32 CreateFileW / DCB / SetCommState /
///   SetCommTimeouts / ReadFile / WriteFile / CloseHandle. Plain
///   `COMx` names are opened as `\\.\COMx`. 8N1, no flow control,
///   DTR/RTS asserted (opening therefore resets boards that reset on
///   DTR, as with the Java/jSerialComm version).
/// - Linux: libc open/read/write + termios2 ioctls (TCGETS2/TCSETS2
///   with BOTHER, so arbitrary baud rates such as 74880 work), raw
///   8N1, CLOCAL|CREAD, DTR/RTS asserted via TIOCMBIS when supported.
/// - Other platforms: opening fails gracefully with
///   "not supported on this platform" shown in the panel.
/// In both native backends the blocking reads run in a dedicated
/// isolate with short read timeouts (50 ms),
/// so the UI thread never blocks.
///
/// The platform FFI implementations are part files of this
/// library (`serial_port_windows.dart`, `serial_port_linux.dart`)
/// so their structs and port classes stay library-private.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ardestan/ardestan.dart';
import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';

part 'serial_port_linux.dart';
part 'serial_port_windows.dart';

/// Baud rates offered by the Java panel, in the same order.
const List<int> serialBaudRates = <int>[
  300,
  1200,
  2400,
  4800,
  9600,
  19200,
  38400,
  57600,
  74880,
  115200,
  230400,
  250000,
  500000,
  1000000,
  2000000,
];

/// Default baud rate (Java: combo index 4).
const int defaultSerialBaudRate = 9600;

/// Maximum characters kept in the received-data buffer.
const int maxSerialOutputChars = 200000;

/// Error opening/using a serial port. [message] is user-facing.
/// An external-tool (device) failure in the error policy
/// (ERROR-HANDLING.md); the panel shows [message] directly, and
/// [describeError] adds the next action at console boundaries.
class SerialMonitorException implements Exception, ArdestanError {
  const SerialMonitorException(this.message);

  @override
  final String message;

  @override
  ArdestanErrorCategory get category => ArdestanErrorCategory.externalTool;

  @override
  String? get path => null;

  @override
  Object? get cause => null;

  @override
  String? get nextAction =>
      'Check that the board is connected and that no other '
      'program is using the port, then try again.';

  @override
  String? get detail => null;

  @override
  String toString() => message;
}

/// Normalizes a Windows serial port name for CreateFileW: plain
/// `COMx` becomes `\\.\COMx` (required for COM10 and above, harmless
/// below). Already-prefixed names and non-COM names pass through.
String windowsSerialPortPath(String portName) {
  final name = portName.trim();
  if (name.startsWith(r'\\.\')) return name;
  if (RegExp(r'^COM\d+$', caseSensitive: false).hasMatch(name)) {
    return '\\\\.\\${name.toUpperCase()}';
  }
  return name;
}

/// Low-level serial port. Implementations: native isolate backend on
/// Windows/Linux, graceful-failure backend elsewhere. Tests and the
/// integrator may inject a fake via [SerialMonitorController].
abstract interface class SerialBackend {
  bool get isOpen;

  /// Name of the open port, or null when closed.
  String? get portName;

  /// Raw bytes received from the port. Errors on this stream mean the
  /// connection was lost (device unplugged, read error); the backend
  /// is closed by then.
  Stream<List<int>> get data;

  /// Opens [portName] at [baudRate] (8N1, no flow control).
  /// Throws [SerialMonitorException] on failure.
  Future<void> open(String portName, int baudRate);

  /// Closes the port. Safe to call when already closed.
  Future<void> close();

  /// Writes all of [bytes]. Throws [SerialMonitorException] on failure.
  Future<void> write(List<int> bytes);

  /// Releases all resources (isolate, handles). The backend must not
  /// be used afterwards.
  void dispose();
}

/// The platform default backend.
SerialBackend defaultSerialBackend() {
  if (Platform.isWindows || Platform.isLinux) {
    return _IsolateSerialBackend();
  }
  return _UnsupportedSerialBackend();
}

class _UnsupportedSerialBackend implements SerialBackend {
  @override
  bool get isOpen => false;

  @override
  String? get portName => null;

  @override
  Stream<List<int>> get data => const Stream<List<int>>.empty();

  @override
  Future<void> open(String portName, int baudRate) async {
    throw SerialMonitorException(
      'Serial monitor is not supported on this platform '
      '(${Platform.operatingSystem}).',
    );
  }

  @override
  Future<void> close() async {}

  @override
  Future<void> write(List<int> bytes) async {
    throw const SerialMonitorException('Serial port is not open.');
  }

  @override
  void dispose() {}
}

/// Owns the serial connection state shared by the panel and the
/// upload flow. Create one in the main window, pass it to
/// the serial monitor panel, and call [closeForUpload] /
/// [reopenAfterUpload] around `arduino-cli upload`.
class SerialMonitorController extends ChangeNotifier {
  SerialMonitorController({
    SerialBackend? backend,
    void Function(String message)? log,
  }) : _backend = backend ?? defaultSerialBackend(),
       _log = log {
    _dataSub = _backend.data.listen(
      _onBytes,
      onError: (Object e) {
        // Connection lost (unplugged / read error). The backend
        // has already closed itself.
        _isOpen = false;
        _portName = null;
        _resetDecoder();
        _lastError = e is SerialMonitorException
            ? e.message
            : describeError(e, action: 'Serial connection lost');
        _log?.call('serial monitor: $_lastError');
        _notify();
      },
    );
  }

  final SerialBackend _backend;
  final void Function(String message)? _log;
  late final StreamSubscription<List<int>> _dataSub;

  // Per-session UTF-8 decoder (M12): recreated on every open and
  // dropped on close, so a partial multi-byte sequence from one
  // session/device can never combine with the next session's.
  ByteConversionSink? _decoderSink;

  void _resetDecoder() {
    _decoderSink?.close();
    _decoderSink = null;
  }

  void _startDecoder() {
    _resetDecoder();
    _decoderSink = const Utf8Decoder(allowMalformed: true)
        .startChunkedConversion(
          StringConversionSink.fromStringSink(_SerialTextSink(_onData)),
        );
  }

  void _onBytes(List<int> bytes) {
    // Bytes arriving while closed (stale backend events) are
    // dropped, not decoded into the next session.
    _decoderSink?.add(bytes);
  }

  bool _isOpen = false;
  String? _portName;
  int _baudRate = defaultSerialBaudRate;
  String _output = '';
  int _outputSequence = 0;
  int _pendingOps = 0;
  int _cancelGeneration = 0;
  String? _lastError;
  String? _pendingReopenPort;
  bool _disposed = false;

  /// Serializes open/close/baud/send so rapid toggling cannot race.
  Future<void> _tail = Future<void>.value();

  bool get isOpen => _isOpen;

  /// Currently open port name, or null when closed.
  String? get portName => _portName;

  int get baudRate => _baudRate;

  /// All received text (capped at [maxSerialOutputChars]).
  String get output => _output;

  /// Monotonic counter bumped on every received chunk (M11):
  /// auto-scroll keys on this, not on output length, which stops
  /// changing once the cap is reached.
  int get outputSequence => _outputSequence;

  /// An open/close/baud/send operation is queued or running;
  /// the panel disables its controls meanwhile (M11).
  bool get busy => _pendingOps > 0;

  /// Last user-facing error, or null. Shown in the panel.
  String? get lastError => _lastError;

  /// True between [closeForUpload] and [reopenAfterUpload] when the
  /// monitor had been open.
  bool get reopenPending => _pendingReopenPort != null;

  Future<T> _enqueue<T>(Future<T> Function() op) {
    _pendingOps++;
    _notify();
    final result = _tail.then((_) async {
      try {
        return await op();
      } finally {
        _pendingOps--;
        _notify();
      }
    });
    _tail = result.then((_) {}, onError: (Object _) {});
    return result;
  }

  /// Record a failure at the controller boundary (M12): any
  /// error type, not only [SerialMonitorException], lands in
  /// [lastError] + log instead of escaping unawaited.
  void _recordError(Object e, String action) {
    _lastError = e is SerialMonitorException
        ? e.message
        : describeError(e, action: action);
    _log?.call('serial monitor: $_lastError');
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _onData(String text) {
    if (text.isEmpty) return;
    _outputSequence++;
    _output += text;
    if (_output.length > maxSerialOutputChars) {
      var cut = _output.length - maxSerialOutputChars;
      // Prefer dropping whole lines.
      final newline = _output.indexOf('\n', cut);
      if (newline >= 0 && newline - cut < 4096) cut = newline + 1;
      _output = _output.substring(cut);
    }
    _notify();
  }

  /// The "active" checkbox. With [active] true, opens [port] (the
  /// project-selected port); null/empty records the Java error
  /// "No serial port is selected yet." instead of opening. With
  /// [active] false, closes and cancels any pending upload reopen.
  Future<void> setActive(bool active, String? port) {
    // Deactivation preempts a queued/running reopen-retry loop
    // immediately, without waiting for the queue (M12).
    if (!active) _cancelGeneration++;
    return _enqueue(() async {
      if (_disposed) return;
      if (!active) {
        _pendingReopenPort = null;
        await _closeLocked();
        return;
      }
      final name = port?.trim();
      if (name == null || name.isEmpty) {
        _lastError = 'No serial port is selected yet.';
        _log?.call('serial monitor: $_lastError');
        _notify();
        return;
      }
      if (_isOpen && _portName == name) return;
      if (_isOpen) await _closeLocked();
      await _openLocked(name);
    });
  }

  /// Changes the baud rate. While open this closes and reopens the
  /// same port (Java behavior); if reopening fails the monitor stays
  /// closed and [lastError] explains why.
  Future<void> setBaudRate(int baudRate) {
    return _enqueue(() async {
      if (_disposed) return;
      if (baudRate == _baudRate) return;
      _baudRate = baudRate;
      _notify();
      if (!_isOpen) return;
      final name = _portName!;
      await _closeLocked();
      await _openLocked(name);
    });
  }

  /// Sends [text] as UTF-8 plus a 0x00 terminator (Java parity).
  /// Returns true only when the write completed, so the panel
  /// can keep the send field on failure (M11). No-op (with a log
  /// hint, false) when the port is closed.
  Future<bool> send(String text) {
    return _enqueue(() async {
      if (!_isOpen) {
        _log?.call('serial monitor: port is not open, nothing sent.');
        return false;
      }
      final bytes = Uint8List.fromList(<int>[...utf8.encode(text), 0]);
      try {
        await _backend.write(bytes);
        return true;
      } catch (e) {
        _recordError(e, 'Could not write to the serial port');
        return false;
      }
    });
  }

  /// Clears the received-data area ("clear" button).
  void clearOutput() {
    if (_output.isEmpty) return;
    _output = '';
    _notify();
  }

  /// Closes the port before an upload so arduino-cli can use it.
  /// Remembers the port for [reopenAfterUpload]. No-op when closed.
  /// The panel's "active" checkbox shows unchecked meanwhile.
  /// Drop a pending upload-reopen without touching the port
  /// (S3: closeForUpload failed, so no reopen must follow).
  void cancelPendingReopen() {
    _pendingReopenPort = null;
    _cancelGeneration++;
  }

  Future<void> closeForUpload() {
    return _enqueue(() async {
      if (!_isOpen) {
        _pendingReopenPort = null;
        return;
      }
      _pendingReopenPort = _portName;
      _log?.call(
        'serial monitor: closing $_portName for upload, '
        'will reopen afterwards.',
      );
      await _closeLocked();
    });
  }

  /// Reopens the port closed by [closeForUpload], retrying for a few
  /// seconds because boards (especially native-USB ones) take time
  /// to re-enumerate after an upload/reset. No-op when nothing is
  /// pending. Gives up after [maxAttempts] tries, leaving the error
  /// in [lastError] and the "active" checkbox unchecked.
  Future<void> reopenAfterUpload({
    int maxAttempts = 10,
    Duration retryDelay = const Duration(milliseconds: 500),
  }) {
    final generation = _cancelGeneration;
    return _enqueue(() async {
      final name = _pendingReopenPort;
      _pendingReopenPort = null;
      if (name == null || _isOpen || _disposed) return;
      for (var attempt = 1; attempt <= maxAttempts; attempt++) {
        // A deactivate/dispose during the retry window cancels
        // the loop instead of queueing behind it (M12).
        if (generation != _cancelGeneration || _disposed) return;
        if (await _openLocked(name, quiet: attempt < maxAttempts)) {
          return;
        }
        if (attempt < maxAttempts) {
          await Future<void>.delayed(retryDelay);
        }
      }
      _log?.call(
        'serial monitor: could not reopen $name after upload '
        '($maxAttempts attempts).',
      );
    });
  }

  /// Opens [name]; returns success. Caller must hold the queue.
  Future<bool> _openLocked(String name, {bool quiet = false}) async {
    try {
      _log?.call('serial monitor: opening $name at $_baudRate baud...');
      await _backend.open(name, _baudRate);
      _startDecoder();
      _isOpen = true;
      _portName = name;
      _lastError = null;
      _log?.call('serial monitor: $name open.');
      _notify();
      return true;
    } catch (e) {
      _isOpen = false;
      _portName = null;
      _resetDecoder();
      _lastError = e is SerialMonitorException
          ? e.message
          : describeError(e, action: 'Could not open serial port $name');
      if (!quiet) _log?.call('serial monitor: $_lastError');
      _notify();
      return false;
    }
  }

  /// Closes the backend; caller must hold the queue.
  Future<void> _closeLocked() async {
    if (!_isOpen && !_backend.isOpen) {
      _isOpen = false;
      _portName = null;
      return;
    }
    final name = _portName;
    try {
      await _backend.close();
    } catch (e) {
      _recordError(e, 'Could not close the serial port');
    }
    _resetDecoder();
    _isOpen = false;
    _portName = null;
    if (name != null) _log?.call('serial monitor: $name closed.');
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelGeneration++;
    _resetDecoder();
    unawaited(_dataSub.cancel());
    _backend.dispose();
    super.dispose();
  }
}

class _SerialTextSink implements StringSink {
  _SerialTextSink(this._onData);
  final void Function(String) _onData;
  @override
  void write(Object? obj) => _onData('$obj');
  @override
  void writeAll(Iterable<dynamic> objects, [String separator = '']) =>
      _onData(objects.join(separator));
  @override
  void writeCharCode(int charCode) => _onData(String.fromCharCode(charCode));
  @override
  void writeln([Object? obj = '']) => _onData('$obj\n');
}

// ---------------------------------------------------------------------
// Native backend: a dedicated isolate owns the OS handle and runs the
// blocking read loop with short timeouts; commands and received bytes
// cross via ports. All native calls happen on that one isolate, so
// open/read/write/close are naturally serialized.
// ---------------------------------------------------------------------

class _IsolateSerialBackend implements SerialBackend {
  Isolate? _isolate;
  SendPort? _commandPort;
  ReceivePort? _receivePort;
  Completer<void>? _readyCompleter;
  Completer<void>? _openCompleter;
  Completer<void>? _closeCompleter;
  final Map<int, Completer<void>> _writeCompleters = <int, Completer<void>>{};
  int _nextWriteId = 0;
  bool _isOpen = false;
  String? _portName;
  bool _disposed = false;

  final StreamController<List<int>> _data =
      StreamController<List<int>>.broadcast();

  @override
  bool get isOpen => _isOpen;

  @override
  String? get portName => _portName;

  @override
  Stream<List<int>> get data => _data.stream;

  Future<void> _ensureIsolate() async {
    if (_commandPort != null) return;
    final receivePort = ReceivePort();
    _receivePort = receivePort;
    _readyCompleter = Completer<void>();
    receivePort.listen(_onIsolateMessage);
    final errorPort = ReceivePort();
    errorPort.listen((Object? error) {
      // An unhandled worker error must surface as a disconnect,
      // not leave the port "open" forever (S2).
      _isOpen = false;
      _portName = null;
      if (!_data.isClosed) {
        _data.addError(
          SerialMonitorException('Serial monitor worker failed: $error'),
        );
      }
      _killIsolate();
      errorPort.close();
    });
    _isolate = await Isolate.spawn<SendPort>(
      _serialIsolateMain,
      receivePort.sendPort,
      debugName: 'ardestan-serial-monitor',
      onError: errorPort.sendPort,
      errorsAreFatal: false,
    );
    await _readyCompleter!.future.timeout(
      const Duration(seconds: 10),
      onTimeout: () {
        _killIsolate();
        throw const SerialMonitorException(
          'Serial monitor worker did not start.',
        );
      },
    );
  }

  void _onIsolateMessage(Object? message) {
    if (message is! List<Object?> || message.isEmpty) return;
    switch (message[0]) {
      case 'ready':
        _commandPort = message[1]! as SendPort;
        _readyCompleter?.complete();
      case 'opened':
        _isOpen = true;
        _portName = message[1]! as String;
        _openCompleter?.complete();
        _openCompleter = null;
      case 'openError':
        _isOpen = false;
        _portName = null;
        _openCompleter?.completeError(
          SerialMonitorException(message[1]! as String),
        );
        _openCompleter = null;
      case 'data':
        if (!_data.isClosed) _data.add(message[1]! as Uint8List);
      case 'writeDone':
        final completer = _writeCompleters.remove(message[1]! as int);
        final error = message[2] as String?;
        if (error == null) {
          completer?.complete();
        } else {
          completer?.completeError(SerialMonitorException(error));
        }
      case 'closed':
        _isOpen = false;
        _portName = null;
        _closeCompleter?.complete();
        _closeCompleter = null;
      case 'disconnected':
        // Read error / device vanished; isolate already closed it.
        _isOpen = false;
        _portName = null;
        if (!_data.isClosed) {
          _data.addError(SerialMonitorException(message[1]! as String));
        }
    }
  }

  @override
  Future<void> open(String portName, int baudRate) async {
    if (_disposed) {
      throw const SerialMonitorException('Serial monitor is disposed.');
    }
    if (_isOpen) {
      throw const SerialMonitorException(
        'There is an active serial port. Close it first.',
      );
    }
    if (_openCompleter != null) {
      throw const SerialMonitorException(
        'A serial port open is already in progress.',
      );
    }
    await _ensureIsolate();
    _openCompleter = Completer<void>();
    _commandPort!.send(<Object?>['open', portName, baudRate]);
    await _openCompleter!.future.timeout(
      const Duration(seconds: 10),
      onTimeout: () {
        // The isolate may be stuck in a native call; kill it so a
        // later open starts from a clean state.
        _killIsolate();
        throw SerialMonitorException(
          'Timed out opening serial port $portName.',
        );
      },
    );
  }

  @override
  Future<void> close() async {
    if (_commandPort == null || !_isOpen) {
      _isOpen = false;
      _portName = null;
      return;
    }
    if (_closeCompleter != null) {
      throw const SerialMonitorException(
        'A serial port close is already in progress.',
      );
    }
    _closeCompleter = Completer<void>();
    _commandPort!.send(<Object?>['close']);
    await _closeCompleter!.future.timeout(
      const Duration(seconds: 5),
      onTimeout: _killIsolate,
    );
    _isOpen = false;
    _portName = null;
  }

  @override
  Future<void> write(List<int> bytes) async {
    if (!_isOpen || _commandPort == null) {
      throw const SerialMonitorException('Serial port is not open.');
    }
    final id = _nextWriteId++;
    final completer = Completer<void>();
    _writeCompleters[id] = completer;
    _commandPort!.send(<Object?>[
      'write',
      id,
      bytes is Uint8List ? bytes : Uint8List.fromList(bytes),
    ]);
    await completer.future.timeout(
      const Duration(seconds: 5),
      onTimeout: () {
        // A native write blocked in the worker also blocks
        // queued close/read processing there; kill the worker
        // so the next open starts clean (S2).
        _writeCompleters.remove(id);
        _killIsolate();
        throw const SerialMonitorException(
          'Timed out writing to the serial port.',
        );
      },
    );
  }

  void _killIsolate() {
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    _commandPort = null;
    _receivePort?.close();
    _receivePort = null;
    _isOpen = false;
    _portName = null;
    _openCompleter = null;
    _closeCompleter = null;
    for (final completer in _writeCompleters.values) {
      if (!completer.isCompleted) {
        completer.completeError(
          const SerialMonitorException('Serial monitor worker stopped.'),
        );
      }
    }
    _writeCompleters.clear();
  }

  @override
  void dispose() {
    _disposed = true;
    _commandPort?.send(<Object?>['shutdown']);
    _killIsolate();
    unawaited(_data.close());
  }
}

/// Isolate entry point. Protocol (lists, first element is the tag):
/// main -> isolate: ['open', port, baud], ['write', id, bytes],
/// ['close'], ['shutdown'].
/// isolate -> main: ['ready', SendPort], ['opened', port],
/// ['openError', message], ['data', Uint8List],
/// ['writeDone', id, errorOrNull], ['closed'],
/// ['disconnected', message].
void _serialIsolateMain(SendPort mainPort) {
  final commandPort = ReceivePort();
  mainPort.send(<Object?>['ready', commandPort.sendPort]);

  _NativeSerialPort? port;
  var generation = 0; // Invalidates stale read loops after close.

  Future<void> readLoop(_NativeSerialPort openPort, int gen) async {
    while (gen == generation && identical(port, openPort)) {
      final Uint8List chunk;
      try {
        // Blocks at most ~50 ms.
        chunk = openPort.readChunk();
      } catch (e) {
        // Any error type disconnects visibly (S2), not only
        // SerialMonitorException.
        if (gen == generation && identical(port, openPort)) {
          port = null;
          try {
            openPort.close();
          } catch (_) {
            // Already failing; the disconnect message is what
            // matters (ERROR-HANDLING.md allowed silent catch).
          }
          mainPort.send(<Object?>[
            'disconnected',
            e is SerialMonitorException ? e.message : 'Serial read failed: $e',
          ]);
        }
        return;
      }
      if (chunk.isNotEmpty) {
        mainPort.send(<Object?>['data', chunk]);
      }
      // Yield so queued commands (write/close) are processed between
      // reads; this is what keeps native calls serialized here.
      await Future<void>.delayed(Duration.zero);
    }
  }

  commandPort.listen((Object? message) {
    if (message is! List<Object?> || message.isEmpty) return;
    switch (message[0]) {
      case 'open':
        final name = message[1]! as String;
        final baudRate = message[2]! as int;
        try {
          port?.close();
          final opened = _NativeSerialPort.open(name, baudRate);
          port = opened;
          final gen = ++generation;
          mainPort.send(<Object?>['opened', name]);
          unawaited(readLoop(opened, gen));
        } catch (e) {
          port = null;
          mainPort.send(<Object?>[
            'openError',
            e is SerialMonitorException
                ? e.message
                : 'Could not open serial port $name: $e',
          ]);
        }
      case 'write':
        final id = message[1]! as int;
        final bytes = message[2]! as Uint8List;
        final openPort = port;
        if (openPort == null) {
          mainPort.send(<Object?>['writeDone', id, 'Serial port is not open.']);
          return;
        }
        try {
          openPort.writeAll(bytes);
          mainPort.send(<Object?>['writeDone', id, null]);
        } catch (e) {
          mainPort.send(<Object?>[
            'writeDone',
            id,
            e is SerialMonitorException ? e.message : 'Serial write failed: $e',
          ]);
        }
      case 'close':
        generation++;
        try {
          port?.close();
        } catch (_) {
          // Close is best-effort; always report closed (S2).
        }
        port = null;
        mainPort.send(<Object?>['closed']);
      case 'shutdown':
        generation++;
        try {
          port?.close();
        } catch (_) {
          // Shutting down anyway.
        }
        port = null;
        commandPort.close();
    }
  });
}

/// One open native serial port inside the worker isolate.
abstract class _NativeSerialPort {
  factory _NativeSerialPort.open(String portName, int baudRate) {
    if (Platform.isWindows) return _WindowsSerialPort.open(portName, baudRate);
    if (Platform.isLinux) return _LinuxSerialPort.open(portName, baudRate);
    throw SerialMonitorException(
      'Serial monitor is not supported on this platform '
      '(${Platform.operatingSystem}).',
    );
  }

  /// Reads available bytes, waiting briefly for the first byte.
  /// Returns an empty list on timeout; throws on a real error
  /// (including device disconnect).
  Uint8List readChunk();

  void writeAll(Uint8List bytes);

  void close();
}
