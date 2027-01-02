import 'dart:async';
import 'dart:convert';

import 'package:ardestan/ardestan.dart';
import 'package:ardestan_app/src/text_editor.dart';
import 'package:ardestan_app/src/udo_wizard.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

String spanText(TextSpan span) {
  final buf = StringBuffer(span.text ?? '');
  for (final child in span.children ?? const <InlineSpan>[]) {
    if (child is TextSpan) buf.write(spanText(child));
  }
  return buf.toString();
}

List<TextSpan> flatSpans(TextSpan span) => [
  for (final child in span.children ?? const <InlineSpan>[])
    if (child is TextSpan) child,
];

TextSpan? spanFor(TextSpan root, String text) {
  for (final span in flatSpans(root)) {
    if (span.text == text) return span;
  }
  return null;
}

void main() {
  group('highlightCpp', () {
    test('concatenated span text is exactly the source', () {
      const source =
          '#include "Ardestan.h"\n'
          '// comment with "quote" and 42\n'
          '/* block\n   comment */\n'
          'void init_func_my_obj(ARObject* self, int32_t n) {\n'
          '    const char* s = "a\\n\\"b";\n'
          "    char c = 'x';\n"
          '    float f = 3.14f + 0x1F + 1e-3;\n'
          '    if (self == nullptr) return;\n'
          '}\n';
      expect(spanText(highlightCpp(source)), source);
      expect(spanText(highlightCpp('')), '');
      expect(
        spanText(highlightCpp('unterminated "string\nnext')),
        'unterminated "string\nnext',
      );
      expect(spanText(highlightCpp('/* unterminated')), '/* unterminated');
    });

    test('keywords, types, comments, strings, numbers, preprocessor', () {
      const source =
          '#define MAX 10\n'
          'static uint_fast8_t count = 42; // trailing\n'
          'const char* name = "bang";\n';
      final root = highlightCpp(source);
      final preprocessor = spanFor(root, '#define MAX 10');
      final keyword = spanFor(root, 'static');
      final type = spanFor(root, 'uint_fast8_t');
      final number = spanFor(root, '42');
      final comment = spanFor(root, '// trailing');
      final string = spanFor(root, '"bang"');
      for (final span in [
        preprocessor,
        keyword,
        type,
        number,
        comment,
        string,
      ]) {
        expect(span, isNotNull);
        expect(span!.style?.color, isNotNull);
      }
      // Distinct categories get distinct colours (except where the
      // palette intentionally reuses one).
      expect(keyword!.style!.color, isNot(type!.style!.color));
      expect(comment!.style!.color, isNot(string!.style!.color));
      expect(number!.style!.color, isNot(keyword.style!.color));
      expect(comment.style!.fontStyle, FontStyle.italic);
    });

    test('a # inside a comment or string is not a preprocessor line', () {
      final root = highlightCpp('// #include <x>\nchar* s = "#define";\n');
      expect(spanFor(root, '// #include <x>'), isNotNull);
      expect(spanFor(root, '"#define"'), isNotNull);
    });
  });

  group('TextEditorView', () {
    Future<void> pumpEditor(
      WidgetTester tester, {
      required String initialText,
      required ValueChanged<String> onChanged,
      bool readOnly = false,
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
              readOnly: readOnly,
            ),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('shows line numbers and reports edits', (tester) async {
      var text = 'int a;\nint b;\nint c;';
      await pumpEditor(tester, initialText: text, onChanged: (v) => text = v);
      expect(find.text('1'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);
      expect(find.text('3'), findsOneWidget);
      expect(find.text('4'), findsNothing);

      await tester.tap(find.byType(TextField));
      await tester.enterText(find.byType(TextField), 'int a;\nint b;');
      await tester.pump();
      expect(text, 'int a;\nint b;');
      expect(find.text('3'), findsNothing);
    });

    testWidgets('tab inserts a real tab character', (tester) async {
      var text = 'ab';
      await pumpEditor(tester, initialText: text, onChanged: (v) => text = v);
      await tester.tap(find.byType(TextField));
      await tester.pump();
      // Cursor starts at offset 0 after tap placement is unreliable in
      // tests; move to the end explicitly.
      final field = tester.widget<TextField>(find.byType(TextField));
      field.controller!.selection = const TextSelection.collapsed(offset: 2);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(text, 'ab\t');
      expect(field.controller!.selection.baseOffset, 3);
    });

    testWidgets('shift+tab dedents the current line', (tester) async {
      var text = '    int a;';
      await pumpEditor(tester, initialText: text, onChanged: (v) => text = v);
      await tester.tap(find.byType(TextField));
      await tester.pump();
      final field = tester.widget<TextField>(find.byType(TextField));
      field.controller!.selection = const TextSelection.collapsed(offset: 10);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      expect(text, 'int a;');
    });

    testWidgets('gutter scrolls in sync with the editor', (tester) async {
      final manyLines = List.generate(100, (i) => 'int v$i;').join('\n');
      await pumpEditor(tester, initialText: manyLines, onChanged: (_) {});
      final before = tester.getTopLeft(find.text('1')).dy;
      final center = tester.getCenter(find.byType(TextField));
      await tester.sendEventToBinding(
        PointerScrollEvent(position: center, scrollDelta: const Offset(0, 300)),
      );
      await tester.pumpAndSettle();
      // The gutter is virtualized (M18): line 1 has scrolled out
      // of the cache extent and been disposed, which itself
      // proves the gutter followed the editor scroll.
      expect(before, isNonNegative);
      expect(find.text('1'), findsNothing);
      final gutter = tester.widget<ListView>(find.byType(ListView));
      expect(gutter.controller!.offset, greaterThan(100));
    });

    testWidgets('readOnly shows text but does not edit', (tester) async {
      var text = 'int a;';
      await pumpEditor(
        tester,
        initialText: text,
        onChanged: (v) => text = v,
        readOnly: true,
      );
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.readOnly, isTrue);
      expect(field.controller!.text, 'int a;');
    });

    testWidgets('changing initialText replaces the buffer', (tester) async {
      await pumpEditor(tester, initialText: 'one', onChanged: (_) {});
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TextEditorView(initialText: 'one\ntwo', onChanged: (_) {}),
          ),
        ),
      );
      await tester.pump();
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.controller!.text, 'one\ntwo');
      expect(find.text('2'), findsOneWidget);
    });
  });

  group('UDO derived names and validation helpers', () {
    test('Java default names', () {
      expect(udoDefaultHeaderFilename('my_obj'), 'arobj_my_obj.hpp');
      expect(udoDefaultCppFilename('my_obj'), 'arobj_my_obj.cpp');
      expect(udoDefaultInitFuncName('my_obj'), 'init_func_my_obj');
      expect(udoDefaultTriggerFuncName('my_obj'), 'trigger_func_my_obj');
      expect(udoDefaultStructName('my_obj'), 'ARObjMyObj');
      expect(udoDefaultStructName('counter2'), 'ARObjCounter2');
      expect(udoDefName('my_obj'), '__arobj_my_obj_h__');
    });

    test('class name and symbol validation follows ARNameVerifier', () {
      expect(isValidUdoClassName('my_obj2'), isTrue);
      expect(isValidUdoClassName('MyObj'), isFalse);
      expect(isValidUdoClassName('2obj'), isFalse);
      expect(isValidUdoClassName(''), isFalse);
      expect(isValidUdoClassName('arobj_foo'), isFalse);
      expect(isValidUdoSymbol('_bang'), isTrue);
      expect(isValidUdoSymbol('Bang'), isFalse);
    });

    test('arg types parse and format round-trip', () {
      expect(parseUdoArgTypes('int|float, symbol, string'), ['if', 's', 'S']);
      expect(parseUdoArgTypes('if, s'), ['if', 's']);
      expect(parseUdoArgTypes(''), isEmpty);
      expect(formatUdoArgTypes(['if', 's', 'S']), 'int|float, symbol, string');
      expect(
        () => parseUdoArgTypes('int, banana'),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => parseUdoArgTypes('int,,float'),
        throwsA(isA<FormatException>()),
      );
    });

    test('symbols parse', () {
      expect(parseUdoSymbols('bang, done'), ['bang', 'done']);
      expect(parseUdoSymbols('  '), isEmpty);
      expect(() => parseUdoSymbols('bang,'), throwsA(isA<FormatException>()));
      expect(() => parseUdoSymbols('Bang'), throwsA(isA<FormatException>()));
    });
  });

  group('UDO templates', () {
    final info = ArClassInfo(
      className: 'my_obj',
      headerFilename: 'arobj_my_obj.hpp',
      cppFilename: 'arobj_my_obj.cpp',
      funcNameInit: 'init_func_my_obj',
      funcNameTrigger: 'trigger_func_my_obj',
      structName: 'ARObjMyObj',
      isUserDefined: true,
    );
    final date = DateTime(2026, 12, 30, 4, 9, 17);

    test('header template matches the Java stub', () {
      final header = udoHeaderTemplate(info, generatedAt: date);
      expect(header, contains('// arobj_my_obj.hpp'));
      expect(header, contains('#ifndef __arobj_my_obj_h__'));
      expect(header, contains('#define __arobj_my_obj_h__'));
      expect(header, contains('} ARObjMyObj;'));
      expect(header, contains('void init_func_my_obj('));
      expect(header, contains('void trigger_func_my_obj('));
      expect(header.trimRight(), endsWith('#endif'));
    });

    test('cpp template matches the Java stub', () {
      final cpp = udoCppTemplate(info, generatedAt: date);
      expect(cpp, contains('// arobj_my_obj.cpp'));
      expect(cpp, contains('#include "ArdestanIDs.h"'));
      expect(cpp, contains('#include "Ardestan.h"'));
      expect(cpp, contains('#include "arobj_my_obj.hpp"'));
      expect(cpp, contains('ARObjMyObj* fields = (ARObjMyObj*)__fields__;'));
      expect(cpp, contains('void init_func_my_obj('));
      expect(cpp, contains('void trigger_func_my_obj('));
    });

    test('help patch JSON matches the Java stub', () {
      final decoded = asJsonObject(jsonDecode(udoHelpPatchJson(info)));
      expect(decoded['instances'], isEmpty);
      expect(decoded['connections'], isEmpty);
      final comments = decoded['comments'] as List<Object?>;
      expect(comments, hasLength(2));
      final title = asJsonObject(comments[0]);
      expect(title['x'], 1);
      expect(title['y'], 1);
      expect(title['comment'], 'my_obj');
      // Java's stub generator explicitly sets the Courier platform
      // default font on both comments, even though new comment
      // boxes default to Arial; the stub must not inherit Arial.
      expect(title['fontName'], 'Courier');
      expect(title['fontSize'], 30.0);
      final abstract = asJsonObject(comments[1]);
      expect(abstract['x'], 3);
      expect(abstract['y'], 40);
      expect(
        abstract['comment'],
        'This is a stab help file for the user-defined object: my_obj',
      );
      expect(abstract['fontName'], 'Courier');
      expect(abstract['fontSize'], 12.0);
      // Tab-indented like Gson.
      expect(udoHelpPatchJson(info), contains('\n\t"instances"'));
    });

    test('templates derive missing names from the class name', () {
      final bare = ArClassInfo(className: 'counter2');
      expect(
        udoHeaderTemplate(bare, generatedAt: date),
        contains('// arobj_counter2.hpp'),
      );
      expect(
        udoCppTemplate(bare, generatedAt: date),
        contains('#include "arobj_counter2.hpp"'),
      );
    });
  });

  group('showUdoWizardDialog', () {
    Future<({Future<ArClassInfo?> result})> openWizard(
      WidgetTester tester, {
      ArClassInfo? initial,
      bool isUpdate = false,
    }) async {
      tester.view.physicalSize = const Size(1000, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final completer = Completer<ArClassInfo?>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  showUdoWizardDialog(
                    context,
                    initial: initial,
                    isUpdate: isUpdate,
                  ).then(completer.complete);
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('User-defined Object Wizard'), findsOneWidget);
      // A record wrapping the future, so awaiting openWizard itself
      // does not wait for the dialog to close.
      return (result: completer.future);
    }

    Finder field(String label) => find.widgetWithText(TextField, label);

    testWidgets('creating auto-fills derived names and returns info', (
      tester,
    ) async {
      final future = (await openWizard(tester)).result;
      await tester.enterText(field('class name'), 'my_obj');
      await tester.pump();
      expect(find.text('arobj_my_obj.hpp'), findsOneWidget);
      expect(find.text('arobj_my_obj.cpp'), findsOneWidget);
      expect(find.text('init_func_my_obj'), findsOneWidget);
      expect(find.text('trigger_func_my_obj'), findsOneWidget);
      expect(find.text('ARObjMyObj'), findsOneWidget);

      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      final info = await future;
      expect(info, isNotNull);
      expect(info!.className, 'my_obj');
      expect(info.headerFilename, 'arobj_my_obj.hpp');
      expect(info.cppFilename, 'arobj_my_obj.cpp');
      expect(info.funcNameInit, 'init_func_my_obj');
      expect(info.funcNameTrigger, 'trigger_func_my_obj');
      expect(info.structName, 'ARObjMyObj');
      expect(info.behaviorType, 'normal');
      // Java wizard defaults: 0 inlets / 0 outlets.
      expect(info.numOfInlets.jsonValue, 0); // canonical numeric (C1)
      expect(info.numOfOutlets.jsonValue, 0);
      expect(info.onlyLeftmostInletIsHot, isTrue);
      expect(info.alwaysIncludeInBuild, isFalse);
      expect(info.isUserDefined, isTrue);
    });

    testWidgets('invalid class name shows a message and disables OK', (
      tester,
    ) async {
      final future = (await openWizard(tester)).result;
      await tester.enterText(field('class name'), 'MyObj');
      await tester.pump();
      expect(find.textContaining('lowercase letter'), findsWidgets);
      final ok = tester.widget<TextButton>(
        find.widgetWithText(TextButton, 'OK'),
      );
      expect(ok.onPressed, isNull);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(await future, isNull);
    });

    testWidgets('update starts from initial and keeps custom names', (
      tester,
    ) async {
      final initial = ArClassInfo(
        className: 'counter2',
        headerFilename: 'custom.h',
        cppFilename: 'custom.cpp',
        funcNameInit: 'my_init',
        funcNameTrigger: 'my_trigger',
        structName: 'MyStruct',
        numOfInlets: PortCountSpec.rule(PortCountRule.firstArgPlusOne),
        numOfOutlets: const PortCountSpec.fixed(2),
        behaviorType: 'requirePolling',
        alwaysIncludeInBuild: true,
        minArgNum: 1,
        maxArgNum: 2,
        onlyLeftmostInletIsHot: false,
        argTypes: ['i', 'fs'],
        requiredSymbolIDs: ['bang', 'done'],
        isUserDefined: true,
        sourceFilePath: '/tmp/counter2/counter2.aud',
      );
      final future = (await openWizard(
        tester,
        initial: initial,
        isUpdate: true,
      )).result;
      expect(find.text('counter2'), findsOneWidget);
      expect(find.text('custom.h'), findsOneWidget);
      expect(find.text('require polling'), findsOneWidget);
      expect(find.text('first_arg plus one (max:5)'), findsOneWidget);
      expect(find.text('int, float|symbol'), findsOneWidget);
      expect(find.text('bang, done'), findsOneWidget);

      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      final info = await future;
      expect(info, isNotNull);
      expect(info!.headerFilename, 'custom.h');
      expect(info.behaviorType, 'requirePolling');
      expect(info.numOfInlets.jsonValue, 'first_arg_plus_one');
      expect(info.numOfOutlets.jsonValue, 2); // canonical numeric (C1)
      expect(info.minArgNum, 1);
      expect(info.maxArgNum, 2);
      expect(info.argTypes, ['i', 'fs']);
      expect(info.requiredSymbolIDs, ['bang', 'done']);
      expect(info.alwaysIncludeInBuild, isTrue);
      expect(info.onlyLeftmostInletIsHot, isFalse);
      expect(info.sourceFilePath, '/tmp/counter2/counter2.aud');
    });

    testWidgets('arg type count must match max arg num', (tester) async {
      final initial = ArClassInfo(
        className: 'counter2',
        minArgNum: 0,
        maxArgNum: 2,
        argTypes: ['i'],
      );
      final future = (await openWizard(
        tester,
        initial: initial,
        isUpdate: true,
      )).result;
      expect(find.textContaining('Give a type for each'), findsOneWidget);
      final ok = tester.widget<TextButton>(
        find.widgetWithText(TextButton, 'OK'),
      );
      expect(ok.onPressed, isNull);

      await tester.enterText(field('argument types'), 'int, banana');
      await tester.pump();
      expect(find.textContaining('not an argument type'), findsOneWidget);

      await tester.enterText(field('argument types'), 'int, float|symbol');
      await tester.pump();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      final info = await future;
      expect(info!.argTypes, ['i', 'fs']);
    });
  });
}
