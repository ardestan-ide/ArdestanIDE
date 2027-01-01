import 'dart:io';

import 'package:ardestan/ardestan.dart';
import 'package:test/test.dart';

/// Format compatibility C1-C11 (2026-12-30): canonical form and
/// dual-read of old Java/Dart files. The Java side asserts the
/// same canonical bytes in ArdestanTestMain; cross round-trips
/// are verified in the integration run.
void main() {
  group('C1/C2 .aud canonical order, numeric counts, explicit nulls', () {
    test(
        'old Java .aud (inheritance order, string counts, omitted '
        'nulls) loads and migrates', () {
      const oldJava = '{"headerFilename":"arobj_my.h",'
          '"cppFilename":"arobj_my.cpp","funcNameInit":"init_my",'
          '"funcNameTrigger":"trigger_my","numOfInlets":"2",'
          '"numOfOutlets":"first_arg","className":"my",'
          '"behaviorType":"normal","alwaysIncludeInBuild":false,'
          '"minArgNum":0,"maxArgNum":1,"onlyLeftmostInletIsHot":true,'
          '"argTypes":["i"],"requiredSymbolIDs":[]}';
      final info = ArClassInfo.fromJsonString(oldJava);
      expect(info.numOfInlets.jsonValue, 2);
      expect(info.numOfOutlets.jsonValue, 'first_arg');
      expect(info.structName, isNull);
      final text = encodeJsonLikeGson(info.toJson());
      expect(text, startsWith('{\n\t"className": "my",'));
      expect(text, contains('"structName": null'));
      expect(text, contains('"numOfInlets": 2'));
      expect(text, contains('"numOfOutlets": "first_arg"'));
      // Canonical form round-trips byte-for-byte.
      expect(
        encodeJsonLikeGson(ArClassInfo.fromJsonString(text).toJson()),
        text,
      );
    });
  });

  group('C2 .arp explicit nulls; old omitted nulls dual-read', () {
    test('canonical bytes', () {
      final text = encodeJsonLikeGson(ProjectSettings().toJson());
      expect(
        text,
        '{\n\t"fqbn": null,\n\t"portName": null,\n'
        '\t"boardName": null,\n'
        '\t"usePROGMEMforConnections": false,\n'
        '\t"usePROGMEMforOutlets": false\n}',
      );
      final old =
          ProjectSettings.fromJsonString('{"usePROGMEMforConnections":true}');
      expect(old.fqbn, isNull);
      expect(old.usePROGMEMforConnections, isTrue);
    });
  });

  group('C3 Java double spelling', () {
    test('formatJavaDouble matches Double.toString', () {
      final cases = <(double, String)>[
        (14.0, '14.0'),
        (12.5, '12.5'),
        (0.0, '0.0'),
        (-0.0, '-0.0'),
        (0.001, '0.001'),
        (0.0001, '1.0E-4'),
        (0.00001, '1.0E-5'),
        (1e21, '1.0E21'),
        (1234567.0, '1234567.0'),
        (12345678.0, '1.2345678E7'),
        (9999999.0, '9999999.0'),
        (10000000.0, '1.0E7'),
        (-2.5e-10, '-2.5E-10'),
        (3.4028234663852886e38, '3.4028234663852886E38'),
      ];
      for (final (d, s) in cases) {
        expect(formatJavaDouble(d), s, reason: '$d');
      }
      expect(() => formatJavaDouble(double.nan), throwsArgumentError);
    });

    test('fontSize exponent form in .ard, old spellings load', () {
      final program =
          ArProgram(comments: [ArComment(comment: 'x', fontSize: 1e21)]);
      final text = encodeJsonLikeGson(program.toJson());
      expect(text, contains('"fontSize": 1.0E21'));
      for (final old in ['1e+21', '1.0E21', '1000000000000000000000.0']) {
        final loaded = ArProgram.fromJsonString(
            '{"comments":[{"comment":"x","fontSize":$old}]}');
        expect(loaded.comments.single.fontSize, 1e21);
      }
    });
  });

  group('C4 missing-field defaults', () {
    test('instance/comment/class defaults', () {
      final program = ArProgram.fromJsonString(
          '{"instances":[{}],"comments":[{}],"connections":[{}]}');
      final i = program.instances.single;
      expect([i.w, i.h, i.numOfInlets, i.numOfOutlets], [64, 16, 1, 1]);
      expect(i.valid, isTrue);
      expect(i.className, '');
      final c = program.comments.single;
      expect(c.fontName, 'Courier');
      expect(c.fontSize, 14.0);
      final info = ArClassInfo.fromJsonString('{"className":"x"}');
      expect(info.numOfInlets.jsonValue, 0);
      expect(info.behaviorType, '');
      expect(info.onlyLeftmostInletIsHot, isFalse);
      expect(info.argTypes, isEmpty);
    });

    test('explicit nulls take defaults, nullable stay null', () {
      final program = ArProgram.fromJsonString(
          '{"instances":[{"className":null,"valid":null,"args":null,'
          '"boxText":null}],"comments":[{"fontName":null,'
          '"fontSize":null}]}');
      expect(program.instances.single.className, '');
      expect(program.instances.single.valid, isTrue);
      expect(program.comments.single.fontName, 'Courier');
      expect(program.comments.single.fontSize, 14.0);
    });
  });

  group('C5/C6 strict JSON and field types', () {
    test('lenient Gson forms are rejected', () {
      for (final bad in [
        '{instances:[]}',
        '{"comments":[{"fontSize":NaN}]}',
        '{"instances":[{"x":1.9}]}',
        '{"instances":[{"x":"5"}]}',
        '{"instances":[{"valid":"true"}]}',
        '{"instances":[{"args":[{"type":"INT","value":5}]}]}',
      ]) {
        expect(() => ArProgram.fromJsonString(bad), throwsFormatException,
            reason: bad);
      }
      expect(
        () => ProjectSettings.fromJsonString('{"fqbn":5}'),
        throwsFormatException,
      );
      expect(
        () => ArClassInfo.fromJsonString('{"className":"x","minArgNum":"1"}'),
        throwsFormatException,
      );
    });
  });

  group('C7 old key', () {
    test('corrected key wins regardless of order', () {
      for (final text in [
        '{"className":"x","onlyLeftmostInletIsHot":false,'
            '"onlyLeftMostInletIsHot":true}',
        '{"className":"x","onlyLeftMostInletIsHot":true,'
            '"onlyLeftmostInletIsHot":false}',
      ]) {
        expect(
            ArClassInfo.fromJsonString(text).onlyLeftmostInletIsHot, isFalse);
      }
    });
  });

  group('C8 comment font name', () {
    test('OS default names store as Courier', () {
      for (final name in ['Courier', 'Courier NEW', 'Monospaced', '']) {
        final program = ArProgram.fromJsonString(
            '{"comments":[{"comment":"x","fontName":"$name"}]}');
        expect(program.comments.single.fontName, 'Courier', reason: name);
        expect(encodeJsonLikeGson(program.toJson()),
            contains('"fontName": "Courier"'));
      }
      final other =
          ArProgram(comments: [ArComment(comment: 'x', fontName: 'Helvetica')]);
      expect(encodeJsonLikeGson(other.toJson()),
          contains('"fontName": "Helvetica"'));
    });
  });

  group('C9/C10/C11 sketch, assets, PDF title', () {
    test('help patches (40) load and round-trip canonically', () async {
      final dir = Directory('assets/help');
      final files = dir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.arh'))
          .toList();
      expect(files.length, 40);
      for (final f in files) {
        final program = ArProgram.fromJsonString(await f.readAsString());
        final text = encodeJsonLikeGson(program.toJson());
        expect(
          encodeJsonLikeGson(ArProgram.fromJsonString(text).toJson()),
          text,
          reason: f.path,
        );
      }
    });

    test('metro.ard round-trips byte-for-byte', () async {
      final text = await File('examples/metro.ard').readAsString();
      final program = ArProgram.fromJsonString(text);
      expect(encodeJsonLikeGson(program.toJson()), text.trimRight());
    });
  });
}
