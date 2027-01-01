import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import '../lib/src/arduino_cli.dart';
import '../lib/src/model.dart';
import '../lib/src/pdf.dart';

/// Extracts and inflates the (single) FlateDecode content stream.
String contentStreamOf(List<int> pdf) {
  final text = latin1.decode(pdf);
  final start = text.indexOf('stream\n') + 'stream\n'.length;
  final end = text.indexOf('\nendstream');
  expect(start, greaterThan('stream\n'.length - 1));
  expect(end, greaterThan(start));
  return utf8.decode(ZLibDecoder().convert(pdf.sublist(start, end)));
}

ArInstance instance({
  required String name,
  required String className,
  int x = 0,
  int y = 0,
  int inlets = 1,
  int outlets = 1,
  bool valid = true,
  String? boxText,
}) =>
    ArInstance(
      instanceName: name,
      className: className,
      x: x,
      y: y,
      w: 0,
      h: 16,
      numOfInlets: inlets,
      numOfOutlets: outlets,
      args: [],
      valid: valid,
      boxText: boxText ?? '',
    );

void main() {
  group('PatchPdfGenerator', () {
    final program = ArProgram(
      instances: [
        instance(
            name: 'metro1',
            className: 'metro',
            x: 100,
            y: 50,
            inlets: 2,
            outlets: 1,
            boxText: 'metro 100'),
        instance(name: 'toggle1', className: 'toggle', x: 100, y: 120),
      ],
      connections: [
        ArConnection('metro1', 0, 'toggle1', 0),
      ],
      comments: [
        ArComment(
          x: 100,
          y: 20,
          comment: 'hello patch\nsecond line',
          fontName: 'SansSerif',
          fontSize: 14,
          r: 255,
          g: 0,
          b: 0,
        ),
      ],
    );

    test('produces a one-page PDF with selectable box text', () {
      final pdf = PatchPdfGenerator.generatePdf(program);
      final text = latin1.decode(pdf);

      expect(text, startsWith('%PDF-1.4'));
      expect(text, contains('/Type /Pages'));
      expect(text, contains('/Count 1'));
      expect(text, contains('/BaseFont /Courier'));
      expect(text, contains('/Filter /FlateDecode'));
      expect(text.trimRight(), endsWith('%%EOF'));
      // xref offsets point at the objects they claim to.
      final xrefAt =
          int.parse(RegExp(r'startxref\n(\d+)').firstMatch(text)!.group(1)!);
      expect(text.substring(xrefAt, xrefAt + 4), 'xref');

      final content = contentStreamOf(pdf);
      // cm matrix flipping Y.
      expect(content, matches(RegExp(r'q [\d.]+ 0 0 -[\d.]+ ')));
      // Box text as a Tj text-showing operation.
      expect(content, contains('(metro 100) Tj'));
      expect(content, contains('(toggle) Tj'));
      // Box background rgb(246,248,248).
      expect(content, contains('0.965 0.973 0.973 rg'));
      // Connection line width 1.2.
      expect(content, contains('1.2 w'));
      expect(content, matches(RegExp(r'[\d.]+ [\d.]+ m [\d.]+ [\d.]+ l S')));
      // Comment: red, both lines.
      expect(content, contains('1.000 0.000 0.000 rg'));
      expect(content, contains('(hello patch) Tj'));
      expect(content, contains('(second line) Tj'));
      // Valid objects: no red dashed frame.
      expect(content, isNot(contains('[5 2] 0 d')));
    });

    test('invalid object gets red dashed frame and no ports', () {
      final pdf = PatchPdfGenerator.generatePdf(ArProgram(
        instances: [
          instance(
              name: 'bad1',
              className: 'nosuchobject',
              x: 10,
              y: 10,
              valid: false),
        ],
        connections: [],
        comments: [],
      ));
      final content = contentStreamOf(pdf);
      expect(content, contains('0.914 0.247 0.200 RG'));
      expect(content, contains('[5 2] 0 d'));
      expect(content, contains('(nosuchobject) Tj'));
      // No 8x2 port rects.
      expect(content, isNot(contains(' 8 2 re S')));
    });

    test('empty program still produces one page', () {
      final pdf = PatchPdfGenerator.generatePdf(
          ArProgram(instances: [], connections: [], comments: []));
      expect(latin1.decode(pdf), contains('/Count 1'));
    });

    test('non-ASCII becomes ? placeholders at full-width advance', () {
      // Documented gap: no glyph outlines in the Dart port, so
      // Japanese does not render; layout width is preserved.
      final pdf = PatchPdfGenerator.generatePdf(ArProgram(
        instances: [],
        connections: [],
        comments: [
          ArComment(
            x: 0,
            y: 0,
            comment: 'あい',
            fontName: 'SansSerif',
            fontSize: 14,
            r: 0,
            g: 0,
            b: 0,
          ),
        ],
      ));
      final content = contentStreamOf(pdf);
      expect(content, contains('[(?) -400 (?) -400 ] TJ'));
    });

    test('writePdf writes the file, title defaults to file name', () async {
      final dir = await Directory.systemTemp.createTemp('ardestan_pdf_');
      try {
        final path = '${dir.path}/mypatch.pdf';
        await PatchPdfGenerator.writePdf(program, path);
        final bytes = await File(path).readAsBytes();
        expect(latin1.decode(bytes), startsWith('%PDF-1.4'));
        expect(latin1.decode(bytes), contains('/Title (mypatch.pdf)'));
      } finally {
        await dir.delete(recursive: true);
      }
    });
  });

  group('arduino-cli JSON parsers', () {
    // Sample shapes as printed by arduino-cli 1.x --format json.
    const coreSearch = '''
{
  "platforms": [
    {
      "id": "arduino:avr",
      "maintainer": "Arduino",
      "website": "https://www.arduino.cc/",
      "email": "packages@arduino.cc",
      "indexed": true,
      "releases": {
        "1.8.6": {"name": "Arduino AVR Boards", "version": "1.8.6"},
        "1.8.8": {"name": "Arduino AVR Boards", "version": "1.8.8"}
      },
      "installed_version": "1.8.6",
      "latest_version": "1.8.8"
    },
    {
      "id": "esp32:esp32",
      "releases": {},
      "latest_version": "3.0.0"
    }
  ]
}
''';

    test('parseCoreSearchJson: name from releases[latest], versions', () {
      final cores = parseCoreSearchJson(coreSearch)!;
      expect(cores, hasLength(2));
      expect(cores[0].id, 'arduino:avr');
      expect(cores[0].name, 'Arduino AVR Boards');
      expect(cores[0].installed, '1.8.6');
      expect(cores[0].latest, '1.8.8');
      // No release entry for the latest version: name falls back to id.
      expect(cores[1].name, 'esp32:esp32');
      expect(cores[1].installed, isNull);
      expect(cores[1].latest, '3.0.0');
    });

    test('parseCoreSearchJson tolerates warning lines before JSON', () {
      final output = 'WARNING: library X claims to run on avr architecture\n'
          'Downloading index...\n$coreSearch';
      final cores = parseCoreSearchJson(output)!;
      expect(cores.map((c) => c.id), ['arduino:avr', 'esp32:esp32']);
    });

    test('parseCoreSearchJson plain error -> null (Java behaviour)', () {
      expect(
          parseCoreSearchJson(
              'Error initializing instance: Error loading hardware platform: '
              'platform not installed'),
          isNull);
      expect(parseInstalledCoresJson('some plain error'), isEmpty);
    });

    test('parseBoardListAllJson: boards with lowercase fqbn', () {
      final boards = parseBoardListAllJson('''
{"boards": [
  {"name": "Arduino Uno", "fqbn": "arduino:avr:uno"},
  {"name": "Arduino Mega 2560", "fqbn": "arduino:avr:mega"}
]}
''');
      expect(boards, hasLength(2));
      expect(boards[0].name, 'Arduino Uno');
      expect(boards[0].fqbn, 'arduino:avr:uno');
      expect(boards[1].fqbn, 'arduino:avr:mega');
    });

    test('parseBoardListAllJson plain error -> empty', () {
      expect(parseBoardListAllJson('Error: no boards found'), isEmpty);
    });

    test('parsePortListJson: detected_ports with matching boards', () {
      final ports = parsePortListJson('''
{"detected_ports": [
  {
    "matching_boards": [
      {"name": "Arduino Uno", "fqbn": "arduino:avr:uno"}
    ],
    "port": {
      "address": "/dev/ttyACM0",
      "label": "/dev/ttyACM0",
      "protocol": "serial",
      "protocol_label": "Serial Port (USB)"
    }
  },
  {
    "port": {
      "address": "/dev/ttyS0",
      "protocol": "serial",
      "protocol_label": "Serial Port"
    }
  }
]}
''');
      expect(ports, hasLength(2));
      expect(ports[0].address, '/dev/ttyACM0');
      expect(ports[0].protocol, 'serial');
      expect(ports[0].protocolLabel, 'Serial Port (USB)');
      expect(ports[0].boards.single.fqbn, 'arduino:avr:uno');
      expect(ports[1].address, '/dev/ttyS0');
      expect(ports[1].boards, isEmpty);
    });

    test('parsePortListJson warning prefix and plain error', () {
      expect(parsePortListJson('WARNING: something\n{"detected_ports": []}'),
          isEmpty);
      expect(parsePortListJson('Error listing ports'), isEmpty);
    });

    test('parseLibraryListJson: installed_libraries wrapping library', () {
      final libs = parseLibraryListJson('''
{"installed_libraries": [
  {"library": {"name": "Servo", "version": "1.2.2", "author": "Arduino"}},
  {"library": {"name": "Wire", "version": "1.0"}}
]}
''');
      expect(libs, hasLength(2));
      expect(libs[0].name, 'Servo');
      expect(libs[0].version, '1.2.2');
      expect(libs[1].name, 'Wire');
      expect(parseLibraryListJson('plain error'), isEmpty);
    });

    test('parseLibrarySearchJson: libraries/latest, fullInfo format', () {
      final items = parseLibrarySearchJson('''
{"libraries": [
  {
    "name": "Servo",
    "releases": {},
    "available_versions": ["1.1.8", "1.2.1", "1.2.2"],
    "latest": {
      "author": "Michael Margolis, Arduino",
      "version": "1.2.2",
      "sentence": "Allows Arduino boards to control a variety of servo motors.",
      "paragraph": "This library can control a great number of servos.",
      "website": "https://www.arduino.cc/en/Reference/Servo",
      "category": "Device Control"
    }
  }
]}
''')!;
      expect(items, hasLength(1));
      expect(items[0].name, 'Servo');
      expect(items[0].author, 'Michael Margolis, Arduino');
      expect(items[0].versions, ['1.1.8', '1.2.1', '1.2.2']);
      expect(
          items[0].fullInfo,
          'Name: "Servo"\n'
          '  Author: Michael Margolis, Arduino\n'
          '  Sentence: Allows Arduino boards to control a variety of '
          'servo motors.\n'
          '  Paragraph: This library can control a great number of servos.\n'
          '  Website: https://www.arduino.cc/en/Reference/Servo\n'
          '  Category: Device Control\n'
          '  Versions: [1.1.8, 1.2.1, 1.2.2]\n');
    });

    test('parseLibrarySearchJson plain error / no match -> null', () {
      expect(
          parseLibrarySearchJson('No libraries matching your search.'), isNull);
      expect(parseLibrarySearchJson('{"libraries": []}'), isNull);
      expect(
          parseLibrarySearchJson('WARNING: index not found\n{"libraries": []}'),
          isNull);
    });
  });
}
