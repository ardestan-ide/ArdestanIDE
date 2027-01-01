part of 'serial_connection.dart';

// ---------------------------------------------------------------------
// Linux: libc + termios2 (arbitrary baud via BOTHER).
// ---------------------------------------------------------------------

final class _Termios2 extends Struct {
  @Uint32()
  external int cIflag;
  @Uint32()
  external int cOflag;
  @Uint32()
  external int cCflag;
  @Uint32()
  external int cLflag;
  @Uint8()
  external int cLine;
  @Array(19)
  external Array<Uint8> cCc;
  @Uint32()
  external int cIspeed;
  @Uint32()
  external int cOspeed;
}

final class _PollFd extends Struct {
  @Int32()
  external int fd;
  @Int16()
  external int events;
  @Int16()
  external int revents;
}

class _LinuxSerialPort implements _NativeSerialPort {
  _LinuxSerialPort._(this._fd, this._portName);

  final int _fd;
  final String _portName;
  final Pointer<Uint8> _readBuffer = calloc<Uint8>(_chunkSize);
  bool _closed = false;

  static const int _chunkSize = 4096;

  static DynamicLibrary? _libcCache;
  static DynamicLibrary get _libc =>
      _libcCache ??= DynamicLibrary.open('libc.so.6');

  // open/ioctl are variadic in C; declaring the fixed arguments
  // we actually pass works on the System V ABI (no float arguments,
  // and glibc only reads the extra argument when the flags require
  // it, which ours do not except where we pass it explicitly).
  static final _open = _libc
      .lookupFunction<
        Int32 Function(Pointer<Utf8>, Int32),
        int Function(Pointer<Utf8>, int)
      >('open');
  static final _read = _libc
      .lookupFunction<
        IntPtr Function(Int32, Pointer<Uint8>, IntPtr),
        int Function(int, Pointer<Uint8>, int)
      >('read');
  static final _write = _libc
      .lookupFunction<
        IntPtr Function(Int32, Pointer<Uint8>, IntPtr),
        int Function(int, Pointer<Uint8>, int)
      >('write');
  static final _close = _libc
      .lookupFunction<Int32 Function(Int32), int Function(int)>('close');
  static final _ioctl = _libc
      .lookupFunction<
        Int32 Function(Int32, Uint64, Pointer<Void>),
        int Function(int, int, Pointer<Void>)
      >('ioctl');
  static final _poll = _libc
      .lookupFunction<
        Int32 Function(Pointer<_PollFd>, Uint64, Int32),
        int Function(Pointer<_PollFd>, int, int)
      >('poll');
  static final _errnoLocation = _libc
      .lookupFunction<Pointer<Int32> Function(), Pointer<Int32> Function()>(
        '__errno_location',
      );
  static final _strerror = _libc
      .lookupFunction<
        Pointer<Utf8> Function(Int32),
        Pointer<Utf8> Function(int)
      >('strerror');

  static String _errorText(String what, String portName) {
    final errno = _errnoLocation().value;
    final text = _strerror(errno).toDartString();
    return '$what $portName: $text (errno $errno).';
  }

  factory _LinuxSerialPort.open(String portName, int baudRate) {
    const oRdwr = 0x0002;
    const oNoctty = 0x0100;
    const oNonblock = 0x0800;
    final path = portName.toNativeUtf8();
    final int fd;
    try {
      fd = _open(path, oRdwr | oNoctty | oNonblock);
    } finally {
      calloc.free(path);
    }
    if (fd < 0) {
      throw SerialMonitorException(
        _errorText('Failed to open serial port', portName),
      );
    }

    void fail(String what) {
      final text = _errorText(what, portName);
      _close(fd);
      throw SerialMonitorException(text);
    }

    const tcgets2 = 0x802C542A;
    const tcsets2 = 0x402C542B;
    final termios = calloc<_Termios2>();
    try {
      if (_ioctl(fd, tcgets2, termios.cast()) != 0) {
        fail('Failed to configure serial port');
      }
      // Raw 8N1, no flow control, arbitrary baud via BOTHER.
      const csize = 0x0030;
      const cs8 = 0x0030;
      const cread = 0x0080;
      const clocal = 0x0800;
      const bother = 0x1000;
      termios.ref
        ..cIflag = 0
        ..cOflag = 0
        ..cLflag = 0
        ..cCflag = cs8 | cread | clocal | bother
        ..cIspeed = baudRate
        ..cOspeed = baudRate;
      for (var i = 0; i < 19; i++) {
        termios.ref.cCc[i] = 0;
      }
      // VMIN/VTIME stay 0: the fd remains O_NONBLOCK and readChunk
      // waits with poll() instead. (VMIN=0/VTIME>0 read timeouts
      // proved unreliable from the Dart VM against a PTY.)
      // Keep CSIZE bits exactly CS8 (csize mask documented above).
      assert(termios.ref.cCflag & csize == cs8);
      if (_ioctl(fd, tcsets2, termios.cast()) != 0) {
        fail('Failed to configure serial port');
      }
    } finally {
      calloc.free(termios);
    }

    // Assert DTR/RTS where the device supports modem control lines
    // (ignored for PTYs and similar).
    const tiocmbis = 0x5416;
    const tiocmDtr = 0x002;
    const tiocmRts = 0x004;
    final modemBits = calloc<Int32>()..value = tiocmDtr | tiocmRts;
    try {
      _ioctl(fd, tiocmbis, modemBits.cast());
    } finally {
      calloc.free(modemBits);
    }

    // Discard stale input/output.
    const tcflsh = 0x540B;
    const tcioflush = 2;
    _ioctl(fd, tcflsh, Pointer<Void>.fromAddress(tcioflush));

    return _LinuxSerialPort._(fd, portName);
  }

  static const int _pollIn = 0x0001;
  static const int _pollOut = 0x0004;
  static const int _pollErr = 0x0008;
  static const int _pollHup = 0x0010;
  static const int _eintr = 4;
  static const int _eagain = 11;

  /// Waits up to [timeoutMs] for [events]; returns revents (0 on
  /// timeout/interruption).
  int _waitFor(int events, int timeoutMs) {
    final pollFd = calloc<_PollFd>()
      ..ref.fd = _fd
      ..ref.events = events
      ..ref.revents = 0;
    try {
      final result = _poll(pollFd, 1, timeoutMs);
      if (result <= 0) return 0;
      return pollFd.ref.revents;
    } finally {
      calloc.free(pollFd);
    }
  }

  @override
  Uint8List readChunk() {
    final revents = _waitFor(_pollIn, 50);
    if (revents == 0) return Uint8List(0);
    if (revents & _pollIn == 0) {
      // POLLERR/POLLHUP without data: device went away.
      throw SerialMonitorException(
        'Serial connection lost on $_portName: device disconnected.',
      );
    }
    final count = _read(_fd, _readBuffer, _chunkSize);
    if (count < 0) {
      final errno = _errnoLocation().value;
      if (errno == _eintr || errno == _eagain) return Uint8List(0);
      throw SerialMonitorException(
        _errorText('Serial connection lost on', _portName),
      );
    }
    if (count == 0) {
      if (revents & (_pollErr | _pollHup) != 0) {
        throw SerialMonitorException(
          'Serial connection lost on $_portName: device disconnected.',
        );
      }
      return Uint8List(0);
    }
    return Uint8List.fromList(_readBuffer.asTypedList(count));
  }

  @override
  void writeAll(Uint8List bytes) {
    if (bytes.isEmpty) return;
    final buffer = calloc<Uint8>(bytes.length);
    try {
      buffer.asTypedList(bytes.length).setAll(0, bytes);
      var offset = 0;
      while (offset < bytes.length) {
        final written = _write(_fd, buffer + offset, bytes.length - offset);
        if (written < 0) {
          final errno = _errnoLocation().value;
          if (errno == _eintr) continue;
          if (errno == _eagain) {
            // Output buffer full: wait for room, bounded so a dead
            // device cannot wedge the worker isolate.
            if (_waitFor(_pollOut, 1000) & _pollOut == 0) {
              throw SerialMonitorException(
                'Timed out writing to serial port $_portName.',
              );
            }
            continue;
          }
          throw SerialMonitorException(
            _errorText('Failed to write to serial port', _portName),
          );
        }
        if (written == 0) {
          throw SerialMonitorException(
            'Failed to write to serial port $_portName.',
          );
        }
        offset += written;
      }
    } finally {
      calloc.free(buffer);
    }
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    _close(_fd);
    calloc.free(_readBuffer);
  }
}
