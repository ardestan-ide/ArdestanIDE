import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ardestan_app/src/serial_monitor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// In-memory [SerialBackend] recording open/close/write calls.
class FakeSerialBackend implements SerialBackend {
  bool _isOpen = false;
  String? _portName;
  int? baudRate;
  int openCount = 0;
  int closeCount = 0;
  final List<List<int>> writes = <List<int>>[];
  final StreamController<List<int>> _data =
      StreamController<List<int>>.broadcast();

  /// When set, open() throws this.
  SerialMonitorException? openError;

  @override
  bool get isOpen => _isOpen;

  @override
  String? get portName => _portName;

  @override
  Stream<List<int>> get data => _data.stream;

  @override
  Future<void> open(String portName, int baudRate) async {
    final error = openError;
    if (error != null) throw error;
    _isOpen = true;
    _portName = portName;
    this.baudRate = baudRate;
    openCount++;
  }

  @override
  Future<void> close() async {
    if (_isOpen) closeCount++;
    _isOpen = false;
    _portName = null;
  }

  @override
  Future<void> write(List<int> bytes) async {
    writes.add(List<int>.of(bytes));
  }

  void emit(String text) => _data.add(utf8.encode(text));

  @override
  void dispose() {
    unawaited(_data.close());
  }
}

void main() {
  group('baud rates (Java parity)', () {
    test('list matches SerialMonitorPanel.java', () {
      expect(serialBaudRates, <int>[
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
      ]);
    });

    test('default is 9600 and in the list', () {
      expect(defaultSerialBaudRate, 9600);
      expect(serialBaudRates, contains(defaultSerialBaudRate));
      final controller = SerialMonitorController(backend: FakeSerialBackend());
      addTearDown(controller.dispose);
      expect(controller.baudRate, 9600);
      expect(controller.isOpen, isFalse);
    });
  });

  group('windowsSerialPortPath', () {
    test('plain COM names get the device prefix', () {
      expect(windowsSerialPortPath('COM3'), r'\\.\COM3');
      expect(windowsSerialPortPath('COM12'), r'\\.\COM12');
      expect(windowsSerialPortPath('com7'), r'\\.\COM7');
    });

    test('already-prefixed and non-COM names pass through', () {
      expect(windowsSerialPortPath(r'\\.\COM3'), r'\\.\COM3');
      expect(windowsSerialPortPath('/dev/ttyUSB0'), '/dev/ttyUSB0');
    });
  });

  group('SerialMonitorController with fake backend', () {
    late FakeSerialBackend backend;
    late SerialMonitorController controller;
    late List<String> logs;

    setUp(() {
      backend = FakeSerialBackend();
      logs = <String>[];
      controller = SerialMonitorController(backend: backend, log: logs.add);
    });

    tearDown(() => controller.dispose());

    test('setActive opens and closes the selected port', () async {
      await controller.setActive(true, 'COM3');
      expect(controller.isOpen, isTrue);
      expect(controller.portName, 'COM3');
      expect(backend.baudRate, 9600);

      await controller.setActive(false, null);
      expect(controller.isOpen, isFalse);
      expect(controller.portName, isNull);
      expect(backend.closeCount, 1);
    });

    test('setActive with no port selected records the Java error', () async {
      await controller.setActive(true, null);
      expect(controller.isOpen, isFalse);
      expect(controller.lastError, 'No serial port is selected yet.');
      expect(backend.openCount, 0);
    });

    test('open failure is reported, monitor stays closed', () async {
      backend.openError = const SerialMonitorException(
        'Failed to open serial port COM3: access denied.',
      );
      await controller.setActive(true, 'COM3');
      expect(controller.isOpen, isFalse);
      expect(controller.lastError, contains('access denied'));
      expect(logs.join('\n'), contains('access denied'));
    });

    test('baud change while open closes and reopens (Java behavior)', () async {
      await controller.setActive(true, 'COM3');
      await controller.setBaudRate(115200);
      expect(controller.isOpen, isTrue);
      expect(controller.baudRate, 115200);
      expect(backend.baudRate, 115200);
      expect(backend.openCount, 2);
      expect(backend.closeCount, 1);
    });

    test('received data accumulates and clear empties it', () async {
      await controller.setActive(true, 'COM3');
      backend.emit('hello\n');
      backend.emit('world\n');
      await pumpEventQueue();
      expect(controller.output, 'hello\nworld\n');
      controller.clearOutput();
      expect(controller.output, isEmpty);
    });

    test('send writes UTF-8 plus NUL terminator (Java parity)', () async {
      await controller.setActive(true, 'COM3');
      await controller.send('abc\n');
      expect(backend.writes, hasLength(1));
      expect(backend.writes.single, <int>[...utf8.encode('abc\n'), 0]);
    });

    test('send while closed writes nothing', () async {
      await controller.send('abc');
      expect(backend.writes, isEmpty);
      expect(logs.join('\n'), contains('not open'));
    });

    test('closeForUpload / reopenAfterUpload round trip', () async {
      await controller.setActive(true, 'COM3');
      await controller.closeForUpload();
      expect(controller.isOpen, isFalse);
      expect(controller.reopenPending, isTrue);

      await controller.reopenAfterUpload();
      expect(controller.isOpen, isTrue);
      expect(controller.portName, 'COM3');
      expect(controller.reopenPending, isFalse);
    });

    test('upload hooks are no-ops when the monitor was closed', () async {
      await controller.closeForUpload();
      expect(controller.reopenPending, isFalse);
      await controller.reopenAfterUpload();
      expect(controller.isOpen, isFalse);
      expect(backend.openCount, 0);
    });

    test('manual deactivate cancels a pending upload reopen', () async {
      await controller.setActive(true, 'COM3');
      await controller.closeForUpload();
      await controller.setActive(false, null);
      expect(controller.reopenPending, isFalse);
      await controller.reopenAfterUpload();
      expect(controller.isOpen, isFalse);
    });
  });

  group('SerialMonitorPanel', () {
    Future<FakeSerialBackend> pumpPanel(
      WidgetTester tester, {
      String? port = 'COM3',
    }) async {
      tester.view.physicalSize = const Size(1100, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final backend = FakeSerialBackend();
      final controller = SerialMonitorController(backend: backend);
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SerialMonitorPanel(
              controller: controller,
              portName: () => port,
              log: (_) {},
            ),
          ),
        ),
      );
      await tester.pump();
      return backend;
    }

    testWidgets('shows all Java controls, auto scroll on by default', (
      tester,
    ) async {
      await pumpPanel(tester);

      for (final label in <String>[
        'active',
        'auto scroll',
        'baud rate:',
        'clear',
        'send',
        "add '\\n'",
        'keep output data',
      ]) {
        expect(find.text(label), findsOneWidget, reason: label);
      }
      expect(find.byType(Checkbox), findsNWidgets(4));
      expect(find.byType(TextField), findsOneWidget);
      expect(find.text('9600'), findsOneWidget);
      expect(find.text('port: COM3'), findsOneWidget);

      bool checkboxValue(String key) =>
          tester.widget<Checkbox>(find.byKey(ValueKey<String>(key))).value!;
      expect(checkboxValue('serial-active'), isFalse);
      expect(checkboxValue('serial-auto-scroll'), isTrue);
      expect(checkboxValue('serial-add-line-feed'), isFalse);
      expect(checkboxValue('serial-keep-output'), isFalse);
    });

    testWidgets('active toggle opens/closes, send + clear work', (
      tester,
    ) async {
      final backend = await pumpPanel(tester);

      await tester.tap(find.byKey(const ValueKey<String>('serial-active')));
      await tester.pump();
      expect(backend.isOpen, isTrue);
      expect(backend.portName, 'COM3');

      // Type and send with Enter; field clears (keep is off).
      await tester.enterText(
        find.byKey(const ValueKey<String>('serial-send-field')),
        'ping',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(backend.writes.single, <int>[...utf8.encode('ping'), 0]);
      final field = tester.widget<TextField>(
        find.byKey(const ValueKey<String>('serial-send-field')),
      );
      expect(field.controller!.text, isEmpty);

      // Received data shows, clear empties it.
      backend.emit('pong\n');
      await tester.pump();
      expect(find.textContaining('pong'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey<String>('serial-clear')));
      await tester.pump();
      expect(find.textContaining('pong'), findsNothing);

      await tester.tap(find.byKey(const ValueKey<String>('serial-active')));
      await tester.pump();
      expect(backend.isOpen, isFalse);
    });

    testWidgets("add '\\n' and keep output data checkboxes", (tester) async {
      final backend = await pumpPanel(tester);
      await tester.tap(find.byKey(const ValueKey<String>('serial-active')));
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey<String>('serial-add-line-feed')),
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('serial-keep-output')),
      );
      await tester.pump();

      await tester.enterText(
        find.byKey(const ValueKey<String>('serial-send-field')),
        'hi',
      );
      await tester.tap(find.byKey(const ValueKey<String>('serial-send')));
      await tester.pump();
      expect(backend.writes.single, <int>[...utf8.encode('hi\n'), 0]);
      final field = tester.widget<TextField>(
        find.byKey(const ValueKey<String>('serial-send-field')),
      );
      expect(field.controller!.text, 'hi');
    });

    testWidgets('no port selected: error shown, stays inactive', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1100, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      // No controller passed: panel creates its own (default backend
      // is never opened because no port is selected).
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SerialMonitorPanel(portName: () => null, log: (_) {}),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('no port selected'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey<String>('serial-active')));
      await tester.pump();
      expect(find.text('No serial port is selected yet.'), findsOneWidget);
      final active = tester.widget<Checkbox>(
        find.byKey(const ValueKey<String>('serial-active')),
      );
      expect(active.value, isFalse);
    });
  });

  group('Linux PTY integration (real termios backend)', () {
    test(
      'open, echo round trip, baud change, upload close/reopen',
      () async {
        // A python helper owns the PTY master and echoes back.
        final Process process;
        try {
          process = await Process.start('python3', <String>[
            '-c',
            'import os, pty, sys\n'
                'm, s = pty.openpty()\n'
                'print(os.ttyname(s), flush=True)\n'
                'while True:\n'
                '    data = os.read(m, 1024)\n'
                '    if not data:\n'
                '        break\n'
                '    os.write(m, b"echo:" + data)\n',
          ]);
        } on ProcessException {
          markTestSkipped('python3 not available');
          return;
        }
        addTearDown(() => process.kill());
        final slaveName = await process.stdout
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .first
            .timeout(const Duration(seconds: 10));

        final logs = <String>[];
        final controller = SerialMonitorController(log: logs.add);
        addTearDown(controller.dispose);

        Future<void> waitForOutput(String needle) async {
          final deadline = DateTime.now().add(const Duration(seconds: 10));
          while (!controller.output.contains(needle)) {
            if (DateTime.now().isAfter(deadline)) {
              fail(
                'timed out waiting for "$needle"; '
                'output=${controller.output.codeUnits} logs=$logs',
              );
            }
            await Future<void>.delayed(const Duration(milliseconds: 50));
          }
        }

        await controller.setActive(true, slaveName);
        expect(controller.isOpen, isTrue, reason: logs.join('\n'));
        expect(controller.lastError, isNull);

        await controller.send('hello');
        await waitForOutput('echo:hello');

        // Baud change while open: close + reopen at 74880 (a
        // nonstandard rate only termios2/BOTHER can express).
        await controller.setBaudRate(74880);
        expect(controller.isOpen, isTrue, reason: logs.join('\n'));
        controller.clearOutput();
        await controller.send('again');
        await waitForOutput('echo:again');

        // Upload hooks against the real backend.
        await controller.closeForUpload();
        expect(controller.isOpen, isFalse);
        await controller.reopenAfterUpload();
        expect(controller.isOpen, isTrue, reason: logs.join('\n'));
        controller.clearOutput();
        await controller.send('back');
        await waitForOutput('echo:back');

        await controller.setActive(false, null);
        expect(controller.isOpen, isFalse);
      },
      skip: !Platform.isLinux,
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test('opening a nonexistent port fails gracefully', () async {
      final controller = SerialMonitorController();
      addTearDown(controller.dispose);
      await controller.setActive(true, '/dev/ardestan-no-such-port');
      expect(controller.isOpen, isFalse);
      expect(controller.lastError, contains('Failed to open'));
    }, skip: !Platform.isLinux);
  });
}
