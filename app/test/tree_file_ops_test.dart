// SPEC-DIVERGENCES-20261231 rows 1-2: tree Duplicate/Rename
// aligned with Java FileTreePanel.
import 'dart:convert';
import 'dart:io';

import 'package:ardestan/ardestan.dart';
import 'package:ardestan_app/src/tree_file_ops.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('validatedNewFilename (Java FileTreePanel)', () {
    test('bare object name gets the source extension', () {
      expect(validatedNewFilename('foo_2', 'foo.ard'), 'foo_2.ard');
      expect(validatedNewFilename('foo_2', 'foo.arh'), 'foo_2.arh');
    });
    test('full filename of the same kind is accepted', () {
      expect(validatedNewFilename('bar.ard', 'foo.ard'), 'bar.ard');
      expect(validatedNewFilename('bar.arh', 'foo.arh'), 'bar.arh');
    });
    test('rejects uppercase, spaces, separators, .., wrong ext', () {
      for (final bad in [
        'Foo.ard',
        'fooCopy.ard',
        'foo bar.ard',
        '../foo.ard',
        'a/foo.ard',
        r'a\foo.ard',
        'foo.txt',
        'foo.arh', // wrong kind for a .ard source
        'foo.ard', // wrong kind checked below for .arh source
        '',
        '2foo.ard',
      ]) {
        final src = bad == 'foo.ard' ? 'x.arh' : 'x.ard';
        expect(validatedNewFilename(bad, src), isNull, reason: bad);
      }
    });
    test('non-patch source accepts nothing', () {
      expect(validatedNewFilename('foo', 'notes.txt'), isNull);
      expect(validatedNewFilename('foo.ard', 'notes.txt'), isNull);
    });
  });

  group('duplicateCandidateName (Java DuplicateFileDialog)', () {
    late Directory tmp;
    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('ardestan_dup_');
    });
    tearDown(() async {
      await tmp.delete(recursive: true);
    });

    test('candidate is <stem>_2, then _3 when taken', () async {
      expect(
        duplicateCandidateName(tmp.path, 'metro.ard', isDirectory: false),
        'metro_2.ard',
      );
      await File('${tmp.path}/metro_2.ard').writeAsString('x');
      expect(
        duplicateCandidateName(tmp.path, 'metro.ard', isDirectory: false),
        'metro_3.ard',
      );
    });

    test('UDO directory candidate is a bare valid class name', () async {
      final candidate = duplicateCandidateName(
        tmp.path,
        'mycounter',
        isDirectory: true,
      );
      expect(candidate, 'mycounter_2');
    });
  });

  group('duplicateUdoDirectory (Java duplicateUserDefinedObjectDirectory)', () {
    late Directory tmp;
    late Directory srcDir;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('ardestan_udo_');
      srcDir = Directory('${tmp.path}/mycounter');
      await srcDir.create();
      final info = ArClassInfo(
        className: 'mycounter',
        headerFilename: 'arobj_mycounter.hpp',
        cppFilename: 'arobj_mycounter.cpp',
        funcNameInit: 'init_func_mycounter',
        funcNameTrigger: 'trigger_func_mycounter',
        structName: 'ARObjMycounter',
        numOfInlets: const PortCountSpec.fixed(2),
        numOfOutlets: const PortCountSpec.fixed(1),
        minArgNum: 0,
        maxArgNum: 1,
        argTypes: ['i'],
        requiredSymbolIDs: ['bang', 'reset'],
        isUserDefined: true,
      );
      await File(
        '${srcDir.path}/mycounter.aud',
      ).writeAsString(encodeJsonLikeGson(info.toJson()));
      await File('${srcDir.path}/arobj_mycounter.hpp').writeAsString(
        '#ifndef __arobj_mycounter_h__\n'
        '#define __arobj_mycounter_h__\n'
        'struct ARObjMycounter { int count; };\n'
        'void init_func_mycounter();\n'
        'void trigger_func_mycounter();\n'
        '#endif\n',
      );
      await File('${srcDir.path}/arobj_mycounter.cpp').writeAsString(
        '#include "arobj_mycounter.hpp"\n'
        'void init_func_mycounter() {}\n'
        'void trigger_func_mycounter() {}\n',
      );
      final help = ArProgram(
        instances: [
          ArInstance(
            instanceName: 'mycounter_0',
            className: 'mycounter',
            boxText: 'mycounter 10',
            valid: true,
          ),
        ],
        comments: [ArComment(comment: 'mycounter help')],
      );
      await help.saveFile('${srcDir.path}/mycounter.arh');
    });

    tearDown(() async {
      await tmp.delete(recursive: true);
    });

    test('fresh .aud, renamed cpp/header/help, new class registers', () async {
      final dup = await duplicateUdoDirectory(srcDir, tmp.path, 'mycounter_2');
      final aud = File('${dup.path}/mycounter_2.aud');
      expect(await aud.exists(), isTrue);
      final info = ArClassInfo.fromJsonString(await aud.readAsString());
      expect(info.className, 'mycounter_2');
      expect(info.headerFilename, 'arobj_mycounter_2.hpp');
      expect(info.cppFilename, 'arobj_mycounter_2.cpp');
      expect(info.funcNameInit, 'init_func_mycounter_2');
      expect(info.funcNameTrigger, 'trigger_func_mycounter_2');
      expect(info.structName, 'ARObjMycounter2');
      expect(info.numOfInlets.specString, '2');
      expect(info.requiredSymbolIDs, ['bang', 'reset']);

      final header = await File(
        '${dup.path}/arobj_mycounter_2.hpp',
      ).readAsString();
      expect(header, contains('__arobj_mycounter_2_h__'));
      expect(header, contains('struct ARObjMycounter2'));
      expect(header, isNot(contains('init_func_mycounter()')));
      final cpp = await File(
        '${dup.path}/arobj_mycounter_2.cpp',
      ).readAsString();
      expect(cpp, contains('#include "arobj_mycounter_2.hpp"'));
      expect(cpp, contains('trigger_func_mycounter_2'));

      final help = await ArProgram.loadFile('${dup.path}/mycounter_2.arh');
      expect(help.instances.single.boxText, 'mycounter_2 10');
      expect(help.instances.single.className, 'mycounter_2');
      expect(help.comments.single.comment, 'mycounter_2 help');

      // Original untouched.
      final orig =
          jsonDecode(await File('${srcDir.path}/mycounter.aud').readAsString())
              as Map;
      expect(orig['className'], 'mycounter');
    });

    test('existing target and missing .aud are reported', () async {
      await Directory('${tmp.path}/taken').create();
      expect(
        () => duplicateUdoDirectory(srcDir, tmp.path, 'taken'),
        throwsA(isA<ArdestanUserInputException>()),
      );
      final empty = Directory('${tmp.path}/empty_udo');
      await empty.create();
      expect(
        () => duplicateUdoDirectory(empty, tmp.path, 'empty_udo_2'),
        throwsA(isA<ArdestanUserInputException>()),
      );
    });
  });
}
