import 'dart:convert';
import 'dart:io';

import 'package:ardestan/src/class_database.dart';
import 'package:ardestan/src/json_codec.dart';
import 'package:ardestan/src/model.dart';
import 'package:ardestan/src/project.dart';
import 'package:test/test.dart';

void main() {
  group('ArClassDatabase.loadDefault', () {
    late ArClassDatabase db;

    setUpAll(() async {
      db = await ArClassDatabase.loadDefault();
    });

    test('loads the 53 default classes', () {
      expect(db.length, 53);
      expect(db.classNames, containsAll(['counter', 'range_counter']));
      // Bitwise operators (AI-generated addition, 2027-01-02).
      expect(db.classNames, containsAll(['&', '|', '^', '<<', '>>']));
      expect(db.classNames, containsAll(['metro', 'gate', '==', 'inlet']));
      // classNames is sorted.
      final sorted = [...db.classNames]..sort();
      expect(db.classNames, sorted);
    });

    test('metro has 2 inlets, 1 outlet, requires scheduling', () {
      final metro = db['metro']!;
      expect(metro.numInletsFor(['1000']), 2);
      expect(metro.numInletsFor([]), 2);
      expect(metro.numOutletsFor(['1000']), 1);
      expect(metro.requireScheduling, isTrue);
      expect(metro.requirePolling, isFalse);
      expect(metro.isNormal, isFalse);
      expect(db['poll']!.requirePolling, isTrue);
      expect(db['loadbang']!.requireLoadBang, isTrue);
      expect(db['bang']!.isNormal, isTrue);
    });

    test('dynamic inlet/outlet rules', () {
      // gate: numOfOutlets is "first_arg", numOfInlets is "2".
      final gate = db['gate']!;
      expect(gate.numInletsFor(['3']), 2);
      expect(gate.numOutletsFor(['3']), 3);
      expect(gate.numOutletsFor([]), 0);
      expect(gate.numOutletsFor(['0']), 0);
      expect(gate.numOutletsFor(['-1']), 0);
      expect(gate.numOutletsFor(['100']), ArClassInfo.maxNumOfOutlets);
      expect(gate.numOutletsFor(['x']), 0);

      // trigger: numOfOutlets is "num_args".
      final trigger = db['trigger']!;
      expect(trigger.numOutletsFor(['b', 'i', 'f']), 3);
      expect(trigger.numOutletsFor([]), 0);

      // Synthetic rules not present in the default database.
      final plusOne = ArClassInfo(
        className: 'synthetic',
        numOfInlets: PortCountSpec.rule(PortCountRule.firstArgPlusOne),
        numOfOutlets: PortCountSpec.rule(PortCountRule.numArgsPlusOne),
      );
      expect(plusOne.numInletsFor(['2']), 3);
      expect(plusOne.numInletsFor(['-1']), 0);
      expect(plusOne.numInletsFor([]), 0);
      expect(plusOne.numOutletsFor(['a', 'b']), 3);
      expect(plusOne.numOutletsFor([]), 1);
    });

    test('checkArguments / errorFor', () {
      final metro = db['metro']!;
      expect(metro.checkArguments([]), isTrue);
      expect(metro.checkArguments(['1000']), isTrue);
      expect(metro.checkArguments(['1000', '2000']), isFalse);
      expect(metro.checkArguments(['start']), isFalse);
      expect(metro.errorFor(['1000']), isNull);
      expect(metro.errorFor(['1000', '2000']),
          'The number of arguments must be between 0 and 1.');
      expect(metro.errorFor(['start']), 'SYM_ID is not valid for argument #0.');

      // An int is acceptable where a float is expected, not vice versa.
      // (Both int and float declare argTypes ["if"], so both accept
      // either; metro declares ["i"] and rejects a float.)
      final floatObj = db['float']!;
      expect(floatObj.checkArguments(['1']), isTrue);
      expect(floatObj.checkArguments(['1.5']), isTrue);
      expect(db['int']!.checkArguments(['1.5']), isTrue);
      expect(metro.checkArguments(['1.5']), isFalse);

      // String and symbol arguments.
      expect(db['string']!.checkArguments(['"bang!"']), isTrue);
      expect(db['string']!.checkArguments(['bang']), isFalse);
      expect(db['symbol']!.checkArguments(['start']), isTrue);
      expect(db['symbol']!.checkArguments(['"start"']), isFalse);

      // $n parameters pass any position.
      expect(metro.checkArguments([r'$1']), isTrue);

      // Unterminated string literal.
      expect(db['string']!.errorFor(['"bang']),
          contains('unterminated string literal'));
    });

    test('class info JSON round-trips', () {
      for (final name in db.classNames) {
        final info = db[name]!;
        final again = ArClassInfo.fromJson(
            asJsonObject(jsonDecode(jsonEncode(info.toJson()))));
        expect(again.toJson(), info.toJson(), reason: name);
      }
    });

    test('legacy onlyLeftMostInletIsHot key still loads', () {
      final info = ArClassInfo.fromJson(<String, Object?>{
        'className': 'legacy',
        'onlyLeftMostInletIsHot': true,
      });
      expect(info.onlyLeftmostInletIsHot, isTrue);
      // Writer emits only the corrected key.
      expect(info.toJson()['onlyLeftmostInletIsHot'], isTrue);
      expect(info.toJson().containsKey('onlyLeftMostInletIsHot'), isFalse);
    });
  });

  group('metro.arh', () {
    late ArProgram program;
    late JsonObject rawJson;

    setUpAll(() async {
      program = await ArProgram.loadFile('assets/help/metro.arh');
      rawJson = asJsonObject(
          jsonDecode(await File('assets/help/metro.arh').readAsString()));
    });

    test('parses instances, connections and comments', () {
      expect(program.instances, hasLength(9));
      expect(program.connections, hasLength(7));
      expect(program.comments, hasLength(8));

      final metro = program.instanceByName('metro_0')!;
      expect(metro.className, 'metro');
      expect(metro.numOfInlets, 2);
      expect(metro.numOfOutlets, 1);
      expect(metro.valid, isTrue);
      expect(metro.boxText, 'metro 1000');
      expect(metro.argValues, ['1000']);
      expect(metro.args.single.type, 'INT');

      final string = program.instanceByName('string_0')!;
      expect(string.args.single.type, 'STRING');
      expect(string.args.single.value, '"bang!"');

      expect(program.comments.first.comment, 'metro\n');
      expect(program.comments.first.fontName, 'Courier');
      expect(program.comments.first.fontSize, 30.0);

      expect(program.instanceByName('nope'), isNull);
    });

    test('JSON round-trip preserves key fields exactly', () {
      final roundTripped = jsonDecode(encodeJsonLikeGson(program.toJson()));
      expect(roundTripped, rawJson);
    });

    test('saveFile / loadFile round-trip', () async {
      final tmp = await Directory.systemTemp.createTemp('ardestan_test');
      addTearDown(() => tmp.delete(recursive: true));
      final path = '${tmp.path}/metro_copy.arh';
      await program.saveFile(path);
      // Gson style: tab indent.
      final text = await File(path).readAsString();
      expect(text, contains('\n\t"instances"'));
      final loaded = await ArProgram.loadFile(path);
      expect(loaded.toJson(), program.toJson());
    });
  });

  group('argTypeOf', () {
    test('classifies like ArgType.getArgumentTypeString', () {
      expect(argTypeOf('0'), 'INT');
      expect(argTypeOf('9600'), 'INT');
      expect(argTypeOf('-42'), 'INT');
      expect(argTypeOf('1.5'), 'FLOAT');
      expect(argTypeOf('-0.25'), 'FLOAT');
      expect(argTypeOf('.5'), 'FLOAT');
      expect(argTypeOf('5.'), 'FLOAT');
      expect(argTypeOf('start'), 'SYM_ID');
      expect(argTypeOf('serial_println'), 'SYM_ID');
      expect(argTypeOf('1a'), 'SYM_ID');
      expect(argTypeOf('"bang!"'), 'STRING');
      // Unterminated still counts as STRING here (Java behaviour).
      expect(argTypeOf('"bang'), 'STRING');
      expect(argTypeOf(r'$1'), 'Parameter');
      expect(argTypeOf(r'$12'), 'Parameter');
      expect(argTypeOf(''), 'INVALID');
      expect(argTypeOf('-'), 'INVALID');
      expect(argTypeOf('.'), 'INVALID');
      expect(argTypeOf('1.2.3'), 'INVALID');
      expect(argTypeOf('=='), 'INVALID');
      expect(argTypeOf(r'$'), 'INVALID');
      expect(argTypeOf(r'$x'), 'INVALID');
    });
  });

  group('parseBoxText / instanceFromBoxText', () {
    late ArClassDatabase db;

    setUpAll(() async {
      db = await ArClassDatabase.loadDefault();
    });

    test('tokenises respecting quoted strings', () {
      expect(parseBoxText('metro 1000'), ['metro', '1000']);
      expect(parseBoxText('  metro   1000  '), ['metro', '1000']);
      expect(parseBoxText('string "bang! now"'), ['string', '"bang! now"']);
      expect(parseBoxText(r'string "a \"b\" c"'), ['string', '"a "b" c"']);
      expect(parseBoxText(''), isEmpty);
      expect(parseBoxText('   '), isEmpty);
      expect(parseBoxText('=='), ['==']);
    });

    test('valid instance', () {
      final metro = instanceFromBoxText('metro 1000', db, x: 10, y: 20);
      expect(metro.valid, isTrue);
      expect(metro.className, 'metro');
      expect(metro.instanceName, 'metro_0');
      expect(metro.x, 10);
      expect(metro.y, 20);
      expect(metro.numOfInlets, 2);
      expect(metro.numOfOutlets, 1);
      expect(metro.argValues, ['1000']);
      expect(metro.args.single.type, 'INT');
      expect(metro.boxText, 'metro 1000');

      final gate = instanceFromBoxText('gate 3', db);
      expect(gate.valid, isTrue);
      expect(gate.numOfInlets, 2);
      expect(gate.numOfOutlets, 3);
    });

    test('invalid class and invalid arguments', () {
      final unknown = instanceFromBoxText('nosuchobject 1 2', db);
      expect(unknown.valid, isFalse);
      expect(unknown.className, 'nosuchobject');
      expect(unknown.argValues, ['1', '2']);

      final badArgs = instanceFromBoxText('metro start', db);
      expect(badArgs.valid, isFalse);
      expect(badArgs.className, 'metro');
      expect(badArgs.numOfInlets, 2);

      final empty = instanceFromBoxText('', db);
      expect(empty.valid, isFalse);
      expect(empty.className, '');
      expect(empty.instanceName, 'invalid_object_0');
    });

    test('generateInstanceName is unique within the program', () {
      final program = ArProgram(instances: [
        ArInstance(instanceName: 'metro_0', className: 'metro'),
        ArInstance(instanceName: 'metro_2', className: 'metro'),
        ArInstance(instanceName: 'bang_0', className: 'bang'),
      ]);
      expect(generateInstanceName(program, 'metro'), 'metro_1');
      expect(generateInstanceName(program, 'bang'), 'bang_1');
      expect(generateInstanceName(program, 'delay'), 'delay_0');
    });
  });

  group('subpatch class info', () {
    test('counts inlets/outlets from inlet/outlet objects', () {
      final program = ArProgram(instances: [
        ArInstance(
          instanceName: 'inlet_0',
          className: 'inlet',
          args: [ArArg('INT', '0')],
          boxText: 'inlet 0',
        ),
        ArInstance(
          instanceName: 'inlet_1',
          className: 'inlet',
          args: [ArArg('INT', '1')],
          boxText: 'inlet 1',
        ),
        ArInstance(
          instanceName: 'outlet_0',
          className: 'outlet',
          args: [ArArg('INT', '0')],
          boxText: 'outlet 0',
        ),
      ]);
      final info = ArClassInfo.subpatch(className: 'mysub', program: program);
      expect(info.isSubpatch, isTrue);
      expect(info.numInletsFor([]), 2);
      expect(info.numOutletsFor([]), 1);
      // Subpatch arguments are not checked.
      expect(info.checkArguments(['anything', '1', '"s"']), isTrue);
      expect(info.errorFor(['anything']), isNull);
      expect(info.subpatchProgram, same(program));
    });
  });

  group('ProjectSettings / ArProject', () {
    test('ProjectSettings JSON round-trip with exact Java keys', () {
      final setting = ProjectSettings(
        fqbn: 'arduino:avr:uno',
        portName: '/dev/ttyACM0',
        boardName: 'Arduino Uno',
        usePROGMEMforConnections: true,
      );
      final json = setting.toJson();
      expect(json.keys.toList(), [
        'fqbn',
        'portName',
        'boardName',
        'usePROGMEMforConnections',
        'usePROGMEMforOutlets',
      ]);
      final again =
          ProjectSettings.fromJson(asJsonObject(jsonDecode(jsonEncode(json))));
      expect(again.fqbn, 'arduino:avr:uno');
      expect(again.portName, '/dev/ttyACM0');
      expect(again.boardName, 'Arduino Uno');
      expect(again.usePROGMEMforConnections, isTrue);
      expect(again.usePROGMEMforOutlets, isFalse);

      // Defaults / missing keys.
      final empty = ProjectSettings.fromJson({});
      expect(empty.fqbn, isNull);
      expect(empty.portName, isNull);
      expect(empty.boardName, isNull);
      expect(empty.usePROGMEMforConnections, isFalse);
      expect(empty.usePROGMEMforOutlets, isFalse);
    });

    test('ArProject create / load / save / listPatches', () async {
      final tmp = await Directory.systemTemp.createTemp('ardestan_proj');
      addTearDown(() => tmp.delete(recursive: true));
      final dirPath = '${tmp.path}/MyProject';

      final project = await ArProject.create(
        dirPath,
        setting: ProjectSettings(fqbn: 'arduino:avr:uno'),
      );
      expect(project.projectName, 'MyProject');
      expect(project.arduinoProjectDirectory.path, '$dirPath/MyProject');
      expect(await File('$dirPath/MyProject.arp').exists(), isTrue);

      await File('$dirPath/main.ard').writeAsString('{}');
      await File('$dirPath/sub.ard').writeAsString('{}');
      await File('$dirPath/notes.txt').writeAsString('hi');
      final patches = await project.listPatches();
      expect(patches.map((p) => p.split('/').last), ['main.ard', 'sub.ard']);

      project.setting.portName = 'COM3';
      await project.save();

      final loaded = await ArProject.load('$dirPath/MyProject.arp');
      expect(loaded.dir.path, dirPath);
      expect(loaded.setting.fqbn, 'arduino:avr:uno');
      expect(loaded.setting.portName, 'COM3');
    });
  });
}
