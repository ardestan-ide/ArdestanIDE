import 'dart:io';

import 'package:ardestan/ardestan.dart';
import 'package:ardestan_app/src/assets.dart';
import 'package:ardestan_app/src/bundled_assets.dart';
import 'package:ardestan_app/src/editor_state.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Examples menu lists the 17 tutorial + 13 ARDX projects, bundled', () {
    final categories = ArdestanAssets.exampleProjectCategories;
    expect(categories.keys, ['Basic Tutorials', 'ARDX Compatible']);
    expect(categories['Basic Tutorials'], hasLength(17));
    expect(
      categories['Basic Tutorials']!.keys.first,
      '01 Hello Serial Monitor',
    );
    expect(categories['Basic Tutorials']!.keys.last, '17 Stepper Motor');
    expect(categories['ARDX Compatible'], hasLength(13));
    expect(
      categories['ARDX Compatible']!.keys.first,
      'ARDX CIRC-01 Blinking LED',
    );
    expect(categories['ARDX Compatible']!.keys.last, 'ARDX CIRC-13 Vibration');
    final examples = ArdestanAssets.exampleProjects;
    expect(examples, hasLength(30));
    expect(examples.keys.first, '01 Hello Serial Monitor');
    expect(examples.keys.last, 'ARDX CIRC-13 Vibration');
    // The flattened list is exactly the categories in order.
    expect(examples.keys, [
      ...categories['Basic Tutorials']!.keys,
      ...categories['ARDX Compatible']!.keys,
    ]);
    expect(examples.values.toSet(), hasLength(30));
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
