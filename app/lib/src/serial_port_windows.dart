part of 'serial_connection.dart';

// ---------------------------------------------------------------------
// Windows: kernel32 serial API.
// ---------------------------------------------------------------------

final class _Dcb extends Struct {
  @Uint32()
  external int dcbLength;
  @Uint32()
  external int baudRate;
  // Bitfields: fBinary:1 fParity:1 fOutxCtsFlow:1 fOutxDsrFlow:1
  // fDtrControl:2 fDsrSensitivity:1 fTXContinueOnXoff:1 fOutX:1
  // fInX:1 fErrorChar:1 fNull:1 fRtsControl:2 fAbortOnError:1 ...
  @Uint32()
  external int flags;
  @Uint16()
  external int wReserved;
  @Uint16()
  external int xonLim;
  @Uint16()
  external int xoffLim;
  @Uint8()
  external int byteSize;
  @Uint8()
  external int parity; // 0 = NOPARITY
  @Uint8()
  external int stopBits; // 0 = ONESTOPBIT
  @Int8()
  external int xonChar;
  @Int8()
  external int xoffChar;
  @Int8()
  external int errorChar;
  @Int8()
  external int eofChar;
  @Int8()
  external int evtChar;
  @Uint16()
  external int wReserved1;
}

final class _CommTimeouts extends Struct {
  @Uint32()
  external int readIntervalTimeout;
  @Uint32()
  external int readTotalTimeoutMultiplier;
  @Uint32()
  external int readTotalTimeoutConstant;
  @Uint32()
  external int writeTotalTimeoutMultiplier;
  @Uint32()
  external int writeTotalTimeoutConstant;
}

class _WindowsSerialPort implements _NativeSerialPort {
  _WindowsSerialPort._(this._handle, this._portName);

  final Pointer<Void> _handle;
  final String _portName;
  final Pointer<Uint8> _readBuffer = calloc<Uint8>(_chunkSize);
  bool _closed = false;

  static const int _chunkSize = 4096;

  static DynamicLibrary? _kernel32Cache;
  static DynamicLibrary get _kernel32 =>
      _kernel32Cache ??= DynamicLibrary.open('kernel32.dll');

  static final _createFileW = _kernel32
      .lookupFunction<
        Pointer<Void> Function(
          Pointer<Utf16>,
          Uint32,
          Uint32,
          Pointer<Void>,
          Uint32,
          Uint32,
          Pointer<Void>,
        ),
        Pointer<Void> Function(
          Pointer<Utf16>,
          int,
          int,
          Pointer<Void>,
          int,
          int,
          Pointer<Void>,
        )
      >('CreateFileW');
  static final _getCommState = _kernel32
      .lookupFunction<
        Int32 Function(Pointer<Void>, Pointer<_Dcb>),
        int Function(Pointer<Void>, Pointer<_Dcb>)
      >('GetCommState');
  static final _setCommState = _kernel32
      .lookupFunction<
        Int32 Function(Pointer<Void>, Pointer<_Dcb>),
        int Function(Pointer<Void>, Pointer<_Dcb>)
      >('SetCommState');
  static final _setCommTimeouts = _kernel32
      .lookupFunction<
        Int32 Function(Pointer<Void>, Pointer<_CommTimeouts>),
        int Function(Pointer<Void>, Pointer<_CommTimeouts>)
      >('SetCommTimeouts');
  static final _setupComm = _kernel32
      .lookupFunction<
        Int32 Function(Pointer<Void>, Uint32, Uint32),
        int Function(Pointer<Void>, int, int)
      >('SetupComm');
  static final _purgeComm = _kernel32
      .lookupFunction<
        Int32 Function(Pointer<Void>, Uint32),
        int Function(Pointer<Void>, int)
      >('PurgeComm');
  static final _readFile = _kernel32
      .lookupFunction<
        Int32 Function(
          Pointer<Void>,
          Pointer<Uint8>,
          Uint32,
          Pointer<Uint32>,
          Pointer<Void>,
        ),
        int Function(
          Pointer<Void>,
          Pointer<Uint8>,
          int,
          Pointer<Uint32>,
          Pointer<Void>,
        )
      >('ReadFile');
  static final _writeFile = _kernel32
      .lookupFunction<
        Int32 Function(
          Pointer<Void>,
          Pointer<Uint8>,
          Uint32,
          Pointer<Uint32>,
          Pointer<Void>,
        ),
        int Function(
          Pointer<Void>,
          Pointer<Uint8>,
          int,
          Pointer<Uint32>,
          Pointer<Void>,
        )
      >('WriteFile');
  static final _closeHandle = _kernel32
      .lookupFunction<
        Int32 Function(Pointer<Void>),
        int Function(Pointer<Void>)
      >('CloseHandle');
  static final _getLastError = _kernel32
      .lookupFunction<Uint32 Function(), int Function()>('GetLastError');

  static String _errorText(String what, String portName) {
    final code = _getLastError();
    final hint = switch (code) {
      2 => 'port not found',
      5 => 'access denied (the port may be in use by another program)',
      31 => 'device not functioning',
      _ => 'Win32 error $code',
    };
    return '$what $portName: $hint.';
  }

  factory _WindowsSerialPort.open(String portName, int baudRate) {
    const genericReadWrite = 0x80000000 | 0x40000000;
    const openExisting = 3;
    const fileAttributeNormal = 0x80;
    final path = windowsSerialPortPath(portName).toNativeUtf16();
    final Pointer<Void> handle;
    try {
      handle = _createFileW(
        path,
        genericReadWrite,
        0, // no sharing: exclusive, like jSerialComm
        nullptr,
        openExisting,
        fileAttributeNormal,
        nullptr,
      );
    } finally {
      calloc.free(path);
    }
    if (handle.address == -1) {
      // INVALID_HANDLE_VALUE
      throw SerialMonitorException(
        _errorText('Failed to open serial port', portName),
      );
    }

    void fail(String what) {
      final text = _errorText(what, portName);
      _closeHandle(handle);
      throw SerialMonitorException(text);
    }

    _setupComm(handle, 8192, 8192); // best effort

    final dcb = calloc<_Dcb>();
    try {
      dcb.ref.dcbLength = sizeOf<_Dcb>();
      if (_getCommState(handle, dcb) == 0) fail('Failed to configure');
      dcb.ref
        ..baudRate = baudRate
        // fBinary | fDtrControl=ENABLE (bits 4-5) |
        // fRtsControl=ENABLE (bits 12-13); parity/flow-control off.
        ..flags = 0x0001 | 0x0010 | 0x1000
        ..byteSize = 8
        ..parity = 0
        ..stopBits = 0;
      if (_setCommState(handle, dcb) == 0) fail('Failed to configure');
    } finally {
      calloc.free(dcb);
    }

    final timeouts = calloc<_CommTimeouts>();
    try {
      // MAXDWORD interval + MAXDWORD multiplier + constant: ReadFile
      // waits up to the constant for the first byte, then returns
      // whatever is available (documented special case).
      timeouts.ref
        ..readIntervalTimeout = 0xFFFFFFFF
        ..readTotalTimeoutMultiplier = 0xFFFFFFFF
        ..readTotalTimeoutConstant = 50
        ..writeTotalTimeoutMultiplier = 10
        ..writeTotalTimeoutConstant = 1000;
      if (_setCommTimeouts(handle, timeouts) == 0) {
        fail('Failed to configure');
      }
    } finally {
      calloc.free(timeouts);
    }

    // Discard anything stale from before the open.
    _purgeComm(handle, 0x0004 | 0x0008); // PURGE_TXCLEAR | PURGE_RXCLEAR
    return _WindowsSerialPort._(handle, portName);
  }

  @override
  Uint8List readChunk() {
    final read = calloc<Uint32>();
    try {
      final ok = _readFile(_handle, _readBuffer, _chunkSize, read, nullptr);
      if (ok == 0) {
        throw SerialMonitorException(
          _errorText('Serial connection lost on', _portName),
        );
      }
      final count = read.value;
      if (count == 0) return Uint8List(0);
      return Uint8List.fromList(_readBuffer.asTypedList(count));
    } finally {
      calloc.free(read);
    }
  }

  @override
  void writeAll(Uint8List bytes) {
    if (bytes.isEmpty) return;
    final buffer = calloc<Uint8>(bytes.length);
    final written = calloc<Uint32>();
    try {
      buffer.asTypedList(bytes.length).setAll(0, bytes);
      var offset = 0;
      while (offset < bytes.length) {
        final ok = _writeFile(
          _handle,
          buffer + offset,
          bytes.length - offset,
          written,
          nullptr,
        );
        if (ok == 0 || written.value == 0) {
          throw SerialMonitorException(
            _errorText('Failed to write to serial port', _portName),
          );
        }
        offset += written.value;
      }
    } finally {
      calloc.free(buffer);
      calloc.free(written);
    }
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    _closeHandle(_handle);
    calloc.free(_readBuffer);
  }
}
