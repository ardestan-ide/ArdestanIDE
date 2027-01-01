import 'dart:io';

import 'package:ardestan/ardestan.dart';
import 'package:ardestan_app/src/assets.dart';
import 'package:ardestan_app/src/bundled_assets.dart';
import 'package:ardestan_app/src/editor_state.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Examples menu lists the 17 per-tutorial projects, bundled', () {
    final examples = ArdestanAssets.exampleProjects;
    expect(examples, hasLength(17));
    expect(examples.keys.first, '01 Hello Serial Monitor');
    expect(examples.keys.last, '17 Stepper Motor');
    expect(examples.values.toSet(), hasLength(17));
    for (final dir in examples.values) {
      expect(
        bundledAssetKeys,
        containsAll(<String>[
          'assets/examples/$dir/$dir.arp',
          'assets/examples/$dir/$dir.ard',
        ]),
        reason: dir,
      );
    }
    // The retired combined tutorial project stays on disk but is
    // no longer bundled or offered in the menu.
    expect(
      bundledAssetKeys.where((k) => k.contains('ArdestanTutorialProject')),
      isEmpty,
    );
  });

  test('extractExampleProject yields read-only tutorial copy', () async {
    final example = await ArdestanAssets.extractExampleProject(
      '01 Hello Serial Monitor',
    );
    addTearDown(() => example.project.dir.parent.delete(recursive: true));
    expect(example.project.readOnly, isTrue);
    expect(example.project.projectName, '01_hello_serial');
    expect(example.firstPatch, endsWith('01_hello_serial.ard'));
    final patches = await example.project.listPatches();
    expect(patches.length, 1);
    await expectLater(
      example.project.save(),
      throwsA(isA<ArdestanException>()),
    );
  });

  test('read-only document becomes writable after Save As', () async {
    final tmp = await Directory.systemTemp.createTemp('ardestan-saveas-');
    addTearDown(() => tmp.delete(recursive: true));
    final controller = EditorController(
      db: ArClassDatabase.fromJsonString('[]'),
    );
    controller.loadProgram(ArProgram(), '/tmp/example.ard', readOnly: true);
    expect(controller.active.readOnly, isTrue);
    final target = '${tmp.path}/copy.ard';
    await controller.active.program.saveFile(target);
    controller.markSaved(target);
    expect(controller.active.readOnly, isFalse);
    expect(controller.active.patchPath, target);
  });
}
