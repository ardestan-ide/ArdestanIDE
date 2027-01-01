import 'dart:convert';
import 'dart:io';

import 'package:ardestan/ardestan.dart';
import 'package:test/test.dart';

/// Model JSON round-trips (refactor item 8/10): `.ard`/`.arp`/
/// `.aud`/class-DB formats, Gson tab-indent + HTML escaping, and
/// old-key reading. Byte compatibility is asserted on the encoded
/// text, not just on decoded values.
void main() {
  group('ArProgram (.ard)', () {
    ArProgram sample() => ArProgram(
          instances: [
            ArInstance(
              instanceName: 'metro_0',
              className: 'metro',
              x: 10,
              y: 20,
              w: 96,
              h: 16,
              numOfInlets: 2,
              numOfOutlets: 1,
              args: [ArArg('INT', '1000')],
              valid: true,
              boxText: 'metro 1000',
            ),
            ArInstance(
              instanceName: 'invalid_object_0',
              className: '',
              valid: false,
              boxText: 'nosuchclass <&>',
            ),
          ],
          connections: [ArConnection('metro_0', 0, 'toggle_0', 0)],
          comments: [
            ArComment(
              x: 1,
              y: 2,
              comment: "a<b> & c=d 'e'\u2028f",
              fontName: 'Courier',
              fontSize: 14,
              r: 1,
              g: 2,
              b: 3,
            ),
          ],
        );

    test('toJson/fromJson round-trips every field', () {
      final program = sample();
      final again = ArProgram.fromJson(
        asJsonObject(jsonDecode(jsonEncode(program.toJson()))),
      );
      expect(again.toJson(), program.toJson());
    });

    test('Gson encoding: tab indent and HTML escaping', () {
      final text = encodeJsonLikeGson(sample().toJson());
      expect(text, contains('\n\t"instances": ['));
      expect(text, contains(r'\u003c'));
      expect(text, contains(r'\u003e'));
      expect(text, contains(r'\u0026'));
      expect(text, contains(r'\u003d'));
      expect(text, contains(r'\u0027'));
      expect(text, contains(r'\u2028'));
      expect(text, isNot(contains('<')));
      // And it decodes back to the same program.
      expect(ArProgram.fromJsonString(text).toJson(), sample().toJson());
    });

    test('saveFile/loadFile round-trips byte-for-byte', () async {
      final dir = await Directory.systemTemp.createTemp('ardestan_json');
      addTearDown(() => dir.delete(recursive: true));
      final path = '${dir.path}/patch.ard';
      await sample().saveFile(path);
      final bytes1 = await File(path).readAsBytes();
      final loaded = await ArProgram.loadFile(path);
      expect(loaded.toJson(), sample().toJson());
      await loaded.saveFile(path);
      expect(await File(path).readAsBytes(), bytes1);
    });

    test('empty/null/missing lists load as empty program', () {
      expect(ArProgram.fromJsonString('').instances, isEmpty);
      expect(ArProgram.fromJsonString('  \n').comments, isEmpty);
      expect(ArProgram.fromJsonString('null').connections, isEmpty);
      expect(ArProgram.fromJson({}).toJson(), {
        'instances': <Object?>[],
        'connections': <Object?>[],
        'comments': <Object?>[],
      });
    });

    test('missing fields take defaults; numeric strings are errors', () {
      final program = ArProgram.fromJsonString(
        '{"instances":[{"instanceName":"a"}],'
        '"comments":[{"comment":"hi"}]}',
      );
      final instance = program.instances.single;
      expect(instance.w, 64);
      expect(instance.h, 16);
      expect(instance.numOfInlets, 1);
      expect(instance.valid, isTrue);
      expect(program.comments.single.fontSize, 14.0);
      expect(program.comments.single.fontName, 'Courier');
      // Strict field types (C6): no string->number coercion.
      expect(
        () => ArProgram.fromJsonString(
            '{"instances":[{"instanceName":"a","x":"5"}]}'),
        throwsFormatException,
      );
      expect(
        () => ArProgram.fromJsonString(
            '{"comments":[{"comment":"hi","fontSize":"20"}]}'),
        throwsFormatException,
      );
    });

    test('snapshot string round-trips (undo/dirty form)', () {
      final program = sample();
      expect(
        ArProgram.fromJsonString(program.toJsonString()).toJson(),
        program.toJson(),
      );
    });
  });

  group('ProjectSettings (.arp)', () {
    test('round-trips with Java key order', () {
      final setting = ProjectSettings(
        fqbn: 'arduino:avr:uno',
        portName: 'COM3',
        boardName: 'Arduino Uno',
        usePROGMEMforConnections: true,
      );
      final text = encodeJsonLikeGson(setting.toJson());
      expect(text, startsWith('{\n\t"fqbn": "arduino:avr:uno",'));
      final again = ProjectSettings.fromJsonString(text);
      expect(again.toJson(), setting.toJson());
    });

    test('empty/null text yields defaults; nulls written explicitly', () {
      expect(ProjectSettings.fromJsonString('').fqbn, isNull);
      expect(ProjectSettings.fromJsonString('null').boardName, isNull);
      expect(ProjectSettings().toJson(), {
        'fqbn': null,
        'portName': null,
        'boardName': null,
        'usePROGMEMforConnections': false,
        'usePROGMEMforOutlets': false,
      });
    });

    test('ArProject create/load round-trips the .arp file', () async {
      final dir = await Directory.systemTemp.createTemp('ardestan_proj');
      addTearDown(() => dir.delete(recursive: true));
      final project = await ArProject.create(
        '${dir.path}/Project01',
        setting: ProjectSettings(fqbn: 'arduino:avr:uno', boardName: 'Uno'),
      );
      final loaded = await ArProject.load(project.projectFile!.path);
      expect(loaded.setting.toJson(), project.setting.toJson());
      expect(loaded.projectName, 'Project01');
    });
  });

  group('ArClassInfo (.aud / class DB)', () {
    test('numeric-string spec dual-reads, migrates to number', () {
      final info = ArClassInfo.fromJsonString(
        '{"className":"gate","numOfInlets":"2",'
        '"numOfOutlets":"first_arg","minArgNum":1,"maxArgNum":1,'
        '"argTypes":["i"],"onlyLeftmostInletIsHot":true}',
      );
      expect(info.numOfInlets.jsonValue, 2); // canonical number
      expect(info.numOfInlets.fixedCount, 2);
      expect(info.numOfOutlets.jsonValue, 'first_arg');
      expect(info.numOfOutlets.rule, PortCountRule.firstArg);
      expect(info.numOfOutlets.fixedCount, isNull);
      final again = ArClassInfo.fromJson(
        asJsonObject(jsonDecode(jsonEncode(info.toJson()))),
      );
      expect(again.toJson(), info.toJson());
      expect(again.numOfInlets.jsonValue, isA<int>());

      final numeric = ArClassInfo.fromJsonString(
        '{"className":"metro","numOfInlets":2,"numOfOutlets":1}',
      );
      expect(numeric.numOfInlets.jsonValue, 2);
      expect(numeric.toJson()['numOfInlets'], 2);
    });

    test('missing spec becomes fixed 0', () {
      final info = ArClassInfo.fromJsonString('{"className":"x"}');
      expect(info.numOfInlets, const PortCountSpec.fixed(0));
      expect(info.numOfOutlets.jsonValue, 0);
    });

    test('old onlyLeftMostInletIsHot key: dual-read, corrected wins', () {
      // Old key only.
      var info = ArClassInfo.fromJson({'onlyLeftMostInletIsHot': true});
      expect(info.onlyLeftmostInletIsHot, isTrue);
      expect(info.toJson().containsKey('onlyLeftMostInletIsHot'), isFalse);
      expect(info.toJson()['onlyLeftmostInletIsHot'], isTrue);
      // Both keys: corrected wins.
      info = ArClassInfo.fromJson({
        'onlyLeftmostInletIsHot': false,
        'onlyLeftMostInletIsHot': true,
      });
      expect(info.onlyLeftmostInletIsHot, isFalse);
      // Corrected key explicit null: falls back to old key.
      info = ArClassInfo.fromJson({
        'onlyLeftmostInletIsHot': null,
        'onlyLeftMostInletIsHot': true,
      });
      expect(info.onlyLeftmostInletIsHot, isTrue);
      // Neither key.
      info = ArClassInfo.fromJson({});
      expect(info.onlyLeftmostInletIsHot, isFalse);
    });

    test('.aud file load/save round-trips', () async {
      final dir = await Directory.systemTemp.createTemp('ardestan_aud');
      addTearDown(() => dir.delete(recursive: true));
      final path = '${dir.path}/my_obj.aud';
      final info = ArClassInfo(
        className: 'my_obj',
        headerFilename: 'arobj_my_obj.hpp',
        cppFilename: 'arobj_my_obj.cpp',
        numOfInlets: PortCountSpec.parse('1'),
        numOfOutlets: PortCountSpec.rule(PortCountRule.numArgs),
        onlyLeftmostInletIsHot: false,
        argTypes: ['i'],
      );
      await File(
        path,
      ).writeAsString(
          const JsonEncoder.withIndent('\t').convert(info.toJson()));
      final loaded = await ArClassInfo.loadUserDefinedFile(path);
      expect(loaded.isUserDefined, isTrue);
      expect(loaded.sourceFilePath, path);
      expect(loaded.toJson(), info.toJson());
    });

    test('class DB array and single-object forms', () {
      final array = ArClassDatabase.fromJsonString(
        '[{"className":"a"},{"className":"b","numOfInlets":"first_arg"}]',
      );
      expect(array.classNames, ['a', 'b']);
      expect(array['b']!.numOfInlets.rule, PortCountRule.firstArg);
      final single = ArClassDatabase.fromJsonString('{"className":"only"}');
      expect(single.classNames, ['only']);
      expect(
        () => ArClassDatabase.fromJsonString('"nope"'),
        throwsFormatException,
      );
    });

    test('default class DB: every entry round-trips', () async {
      final db = await ArClassDatabase.loadDefault();
      for (final name in db.classNames) {
        final info = db[name]!;
        final again = ArClassInfo.fromJson(
          asJsonObject(jsonDecode(encodeJsonLikeGson(info.toJson()))),
        );
        expect(again.toJson(), info.toJson(), reason: name);
      }
    });
  });

  group('PortCountSpec.resolve', () {
    test('fixed counts are unclamped, rules clamp to max', () {
      expect(const PortCountSpec.fixed(100).resolve([], 8), 100);
      expect(PortCountSpec.parse('100').resolve([], 8), 100);
      expect(PortCountSpec.parse('first_arg').resolve(['100'], 8), 8);
      expect(PortCountSpec.parse('num_args').resolve(['a', 'b'], 8), 2);
      expect(PortCountSpec.parse('num_args_plus_one').resolve([], 8), 1);
      expect(
        PortCountSpec.parse('first_arg_plus_one').resolve(['2'], 5),
        3,
      );
      expect(
        PortCountSpec.parse('first_arg_plus_one').resolve(['-1'], 5),
        0,
      );
      expect(PortCountSpec.parse('first_arg').resolve(['x'], 5), 0);
      expect(PortCountSpec.parse('first_arg').resolve([], 5), 0);
    });

    test('whitespace around a spec is tolerated on dual-read', () {
      expect(PortCountSpec.parse(' 2').resolve([], 5), 2);
      // Rule string is trimmed before matching.
      expect(PortCountSpec.parse(' first_arg ').resolve(['3'], 5), 3);
      expect(PortCountSpec.parse(' 2').specString, '2');
    });
  });
}
