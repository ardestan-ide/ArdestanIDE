import 'dart:io';
import 'dart:typed_data';

import 'package:ardestan/ardestan.dart';
import 'package:ardestan_app/src/comment_dialog.dart';
import 'package:ardestan_app/src/editor_state.dart';
import 'package:ardestan_app/src/geometry.dart';
import 'package:ardestan_app/src/system_fonts.dart';
import 'package:ardestan_app/src/text_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Tests for the med-divergence follow-ups: system font
/// enumeration (row 15), TextPainter-metric geometry (row 17)
/// and real tab characters in the text editor (row 24; code
/// folding remains a documented divergence only). Rows 7/9/10/
/// 14/16/18 were already fixed and are covered in
/// spec_divergences_20261231_test.dart.

ArClassDatabase testDb() => ArClassDatabase.fromJsonString('''
[
  {"className": "metro", "numOfInlets": 2, "numOfOutlets": 1,
   "minArgNum": 0, "maxArgNum": 1, "argTypes": ["if"]},
  {"className": "toggle", "numOfInlets": 1, "numOfOutlets": 1,
   "minArgNum": 0, "maxArgNum": 0, "argTypes": []}
]
''');

/// Minimal sfnt font with one `name` table holding [records]
/// (platform, language, nameId, text); platform 3/0 text is
/// UTF-16BE, platform 1 is single-byte.
Uint8List fakeFont(List<(int, int, int, String)> records) {
  final strings = BytesBuilder();
  final recordBytes = BytesBuilder();
  for (final (platform, language, nameId, text) in records) {
    final offset = strings.length;
    if (platform == 1) {
      strings.add(text.codeUnits);
    } else {
      for (final unit in text.codeUnits) {
        strings.add([unit >> 8, unit & 0xff]);
      }
    }
    final length = strings.length - offset;
    void u16(int v) => recordBytes.add([v >> 8, v & 0xff]);
    u16(platform);
    u16(platform == 3 ? 1 : 0);
    u16(language);
    u16(nameId);
    u16(length);
    u16(offset);
  }
  final nameTable = BytesBuilder()
    ..add([0, 0]) // format
    ..add([records.length >> 8, records.length & 0xff])
    ..add([0, 6 + records.length * 12]) // string offset
    ..add(recordBytes.toBytes())
    ..add(strings.toBytes());
  final nameBytes = nameTable.toBytes();
  const nameOffset = 12 + 16;
  final out = BytesBuilder()
    ..add([0, 1, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0]) // header, 1 table
    ..add('name'.codeUnits)
    ..add([0, 0, 0, 0]) // checksum
    ..add([0, 0, 0, nameOffset])
    ..add([
      nameBytes.length >> 24,
      (nameBytes.length >> 16) & 0xff,
      (nameBytes.length >> 8) & 0xff,
      nameBytes.length & 0xff,
    ])
    ..add(nameBytes);
  return out.toBytes();
}

void main() {
  group('system font enumeration', () {
    test('name table: preferred family (16) beats family (1)', () {
      final bytes = fakeFont([
        (3, 0x409, 1, 'Family One'),
        (3, 0x409, 16, 'Preferred Fam'),
      ]);
      expect(fontFamiliesFromBytes(bytes), {'Preferred Fam'});
    });

    test('name table: family (1) and Mac records', () {
      expect(fontFamiliesFromBytes(fakeFont([(3, 0x409, 1, 'Win Fam')])), {
        'Win Fam',
      });
      expect(fontFamiliesFromBytes(fakeFont([(1, 0, 1, 'Mac Fam')])), {
        'Mac Fam',
      });
      // Windows en-US wins over a Mac record for the same ID.
      expect(
        fontFamiliesFromBytes(
          fakeFont([(1, 0, 1, 'Mac Fam'), (3, 0x409, 1, 'Win Fam')]),
        ),
        {'Win Fam'},
      );
    });

    test('ttc collection yields every face family', () {
      final a = fakeFont([(3, 0x409, 1, 'Fam A')]);
      final b = fakeFont([(3, 0x409, 1, 'Fam B')]);
      const headerLength = 12 + 2 * 4;
      // The embedded fonts' name-table offsets are absolute, so
      // rebuild them at their collection offsets by padding: the
      // parser reads the table directory at the face offset and
      // the name table at its stored absolute offset, which must
      // be patched. Simpler: place face A at headerLength and
      // patch its name offset, likewise B.
      Uint8List placed(Uint8List font, int base) {
        final copy = Uint8List.fromList(font);
        final nameOffset = base + 28;
        copy[12 + 8] = (nameOffset >> 24) & 0xff;
        copy[12 + 9] = (nameOffset >> 16) & 0xff;
        copy[12 + 10] = (nameOffset >> 8) & 0xff;
        copy[12 + 11] = nameOffset & 0xff;
        return copy;
      }

      final out = BytesBuilder()
        ..add('ttcf'.codeUnits)
        ..add([0, 1, 0, 0, 0, 0, 0, 2])
        ..add([0, 0, 0, headerLength])
        ..add([
          0,
          0,
          (headerLength + a.length) >> 8,
          (headerLength + a.length) & 0xff,
        ])
        ..add(placed(a, headerLength))
        ..add(placed(b, headerLength + a.length));
      expect(fontFamiliesFromBytes(out.toBytes()), {'Fam A', 'Fam B'});
    });

    test('malformed bytes yield no families, never throw', () {
      expect(fontFamiliesFromBytes(const []), isEmpty);
      expect(fontFamiliesFromBytes(List.filled(64, 0xff)), isEmpty);
      expect(
        fontFamiliesFromBytes('not a font at all.....'.codeUnits),
        isEmpty,
      );
    });

    test('font file reader', () {
      final dir = Directory.systemTemp.createTempSync('ardestan_fonts');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/fake.ttf')
        ..writeAsBytesSync(fakeFont([(3, 0x409, 1, 'File Fam')]));
      expect(fontFamiliesFromFile(file), {'File Fam'});
    });

    test('fc-list and registry output parsing', () {
      expect(
        parseFcListFamilies(
          'DejaVu Sans,DejaVu Sans:style=Book\n'
          'Noto Sans CJK JP\n\n',
        ),
        {'DejaVu Sans', 'Noto Sans CJK JP'},
      );
      expect(
        parseWindowsRegistryFamilies(
          '\nHKEY_LOCAL_MACHINE\\SOFTWARE\\...\\Fonts\n'
          '    Arial (TrueType)    REG_SZ    arial.ttf\n'
          '    Courier New (TrueType)    REG_SZ    cour.ttf\n',
        ),
        {'Arial', 'Courier New'},
      );
    });

    test('font directories per platform', () {
      expect(
        fontDirectories(
          isWindows: true,
          isMacOS: false,
          isLinux: false,
          environment: {'WINDIR': r'D:\Win', 'LOCALAPPDATA': r'C:\Users\x'},
        ),
        [r'D:\Win\Fonts', r'C:\Users\x\Microsoft\Windows\Fonts'],
      );
      expect(
        fontDirectories(
          isWindows: false,
          isMacOS: true,
          isLinux: false,
          environment: {'HOME': '/Users/x'},
        ),
        contains('/Users/x/Library/Fonts'),
      );
      expect(
        fontDirectories(
          isWindows: false,
          isMacOS: false,
          isLinux: true,
          environment: {'HOME': '/home/x'},
        ),
        containsAll(['/usr/share/fonts', '/home/x/.local/share/fonts']),
      );
    });

    test('merge dedupes, sorts and keeps the logical fallbacks', () {
      final merged = mergeFontFamilies(['zebra', 'Alpha', 'COURIER', ' ']);
      expect(merged, containsAll([...fallbackCommentFonts, 'Alpha', 'zebra']));
      expect(merged.where((n) => n.toLowerCase() == 'courier'), hasLength(1));
      final lower = merged.map((n) => n.toLowerCase()).toList();
      expect(lower, [...lower]..sort());
    });

    test('real enumeration returns the fallbacks at minimum', () async {
      final names = await enumerateSystemFontFamilies();
      expect(names, containsAll(fallbackCommentFonts));
      expect(names, isNotEmpty);
    });
  });

  group('comment dialog font list', () {
    Future<void> openDialog(
      WidgetTester tester, {
      required String fontName,
      required List<String> loaderNames,
    }) async {
      tester.view.physicalSize = const Size(1000, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showCommentBoxDialog(
                  context,
                  initial: ArComment(
                    x: 0,
                    y: 0,
                    comment: 'hi',
                    fontName: fontName,
                  ),
                  fontNamesLoader: () async => loaderNames,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    testWidgets('enumerated system fonts replace the fallback list', (
      tester,
    ) async {
      await openDialog(
        tester,
        fontName: 'Courier',
        loaderNames: ['Alpha Font', 'Courier', 'Zebra Font'],
      );
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      expect(find.text('Alpha Font'), findsWidgets);
      expect(find.text('Zebra Font'), findsWidgets);
    });

    testWidgets('unknown stored font stays selectable', (tester) async {
      await openDialog(
        tester,
        fontName: 'No Such Font XYZ',
        loaderNames: ['Alpha Font', 'Courier'],
      );
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      expect(find.text('No Such Font XYZ'), findsWidgets);
      expect(find.text('Alpha Font'), findsWidgets);
    });
  });

  group('metric geometry', () {
    test('box width is measured text plus both __ margins', () {
      final instance = ArInstance(
        instanceName: 'metro_0',
        className: 'metro',
        w: 10, // stored width below the measured width
        h: 16,
        numOfInlets: 2,
        numOfOutlets: 1,
        boxText: 'metro 1000',
      );
      final expected =
          (PatchGeometry.textWidth('metro 1000') +
                  PatchGeometry.textHorizontalMargin * 2)
              .ceilToDouble();
      expect(PatchGeometry.boxSize(instance).width, expected);
      expect(PatchGeometry.textHorizontalMargin, PatchGeometry.textWidth('__'));
    });

    test('stored w/h are kept when larger (loaded patch stability)', () {
      final instance = ArInstance(
        instanceName: 'metro_0',
        className: 'metro',
        w: 999,
        h: 20,
        boxText: 'metro',
      );
      expect(PatchGeometry.boxSize(instance), const Size(999, 20));
      // Height never drops below the Java default 16.
      instance.h = 8;
      expect(PatchGeometry.boxSize(instance).height, 16);
    });

    test('port rows can widen the box', () {
      final instance = ArInstance(
        instanceName: 'x_0',
        className: 'x',
        w: 10,
        numOfInlets: 8,
        numOfOutlets: 0,
        boxText: 'x',
      );
      expect(
        PatchGeometry.boxSize(instance).width,
        greaterThanOrEqualTo(PatchGeometry.portRowWidth(8)),
      );
    });

    test('comment size: widest line, natural line height, font name', () {
      final size = PatchGeometry.commentSizeForText(
        'short\na much longer line\nmid',
        size: 20,
        fontName: 'Arial',
      );
      expect(
        size.width,
        (PatchGeometry.textWidth('a much longer line', 20, 'Arial') + 8)
            .ceilToDouble(),
      );
      expect(
        size.height,
        (3 * PatchGeometry.lineHeight(20, 'Arial') + 4).ceilToDouble(),
      );
      final comment = ArComment(
        x: 5,
        y: 6,
        comment: 'short\na much longer line\nmid',
        fontName: 'Arial',
        fontSize: 20,
      );
      expect(PatchGeometry.commentRect(comment).size, size);
      expect(PatchGeometry.commentRect(comment).topLeft, const Offset(5, 6));
    });

    test('add/edit sync stored w to the measured width', () {
      final c = EditorController(db: testDb())..newPatch();
      final box = c.addObject('metro 500', const Offset(10, 10));
      expect(box.w, PatchGeometry.boxSize(box).width.round());
      expect(box.h, 16);
      c.editInstanceText(box.instanceName, 'metro 5000');
      final edited = c.program.instances.single;
      expect(edited.w, PatchGeometry.boxSize(edited).width.round());
      expect(edited.w, greaterThan(box.w - 1));
    });

    test('loading does not churn stored w', () {
      final c = EditorController(db: testDb())..newPatch();
      final program = ArProgram(
        instances: [
          ArInstance(
            instanceName: 'metro_0',
            className: 'metro',
            w: 999,
            h: 16,
            boxText: 'metro',
          ),
        ],
      );
      c.loadProgram(program, '/tmp/loaded.ard');
      expect(c.program.instances.single.w, 999);
      expect(c.active.dirty, isFalse);
    });
  });

  group('text editor tab character', () {
    Future<TextEditingController> pumpEditor(
      WidgetTester tester, {
      required String initialText,
      required ValueChanged<String> onChanged,
    }) async {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TextEditorView(
              initialText: initialText,
              onChanged: onChanged,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.byType(TextField));
      await tester.pump();
      return tester.widget<TextField>(find.byType(TextField)).controller!;
    }

    testWidgets('multi-line selection indents with tabs', (tester) async {
      var text = 'int a;\nint b;';
      final controller = await pumpEditor(
        tester,
        initialText: text,
        onChanged: (v) => text = v,
      );
      controller.selection = TextSelection(
        baseOffset: 0,
        extentOffset: text.length,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(text, '\tint a;\n\tint b;');
    });

    testWidgets('shift+tab dedents a tab-indented line', (tester) async {
      var text = '\tint a;';
      final controller = await pumpEditor(
        tester,
        initialText: text,
        onChanged: (v) => text = v,
      );
      controller.selection = TextSelection.collapsed(offset: text.length);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      expect(text, 'int a;');
    });

    testWidgets('tab replaces a single-line selection with a tab', (
      tester,
    ) async {
      var text = 'abcd';
      final controller = await pumpEditor(
        tester,
        initialText: text,
        onChanged: (v) => text = v,
      );
      controller.selection = const TextSelection(
        baseOffset: 1,
        extentOffset: 3,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(text, 'a\td');
    });
  });
}
