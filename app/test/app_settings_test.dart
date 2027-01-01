import 'dart:convert';
import 'dart:io';

import 'package:ardestan_app/src/app_settings.dart';
import 'package:flutter_test/flutter_test.dart';

/// Typed AppSettings round-trips (refactor item 8/10): known keys
/// as fields, unknown keys and key order preserved.
void main() {
  test('defaults when nothing is stored', () {
    final settings = AppSettings.inMemory();
    expect(settings.lastDialogFolder, isNull);
    expect(settings.lastProjectPath, isNull);
    expect(settings.arduinoCliPath, isNull);
    expect(settings.additionalUrls, isEmpty);
    expect(settings.recentProjects, isEmpty);
    expect(settings.firstRunDone, isFalse);
    expect(settings.dialogSizes, isEmpty);
    expect(settings.explorerWidth, 200);
    expect(settings.infoHeight, 250);
    expect(settings.toJson(), isEmpty);
  });

  test('seeded values load into typed fields', () {
    final settings = AppSettings.inMemory({
      'arduinoCliPath': '/opt/arduino-cli',
      'additionalUrls': ['https://example.com/a.json', 42],
      'firstRunDone': true,
      'explorerWidth': 320,
      'infoHeight': 180.5,
      'dialogSizes': {
        'board': [640, 480],
      },
    });
    expect(settings.arduinoCliPath, '/opt/arduino-cli');
    // Non-strings are dropped, as the old whereType getter did.
    expect(settings.additionalUrls, ['https://example.com/a.json']);
    expect(settings.firstRunDone, isTrue);
    expect(settings.explorerWidth, 320.0);
    expect(settings.infoHeight, 180.5);
    expect(settings.dialogSizes['board'], [640.0, 480.0]);
  });

  test('unknown keys and key order survive a round-trip', () {
    final settings = AppSettings.inMemory({
      'futureKey': {'nested': true},
      'explorerWidth': 300,
      'anotherFutureKey': [1, 2],
    });
    settings.infoHeight = 200;
    final json = settings.toJson();
    expect(json.keys.toList(), [
      'futureKey',
      'explorerWidth',
      'anotherFutureKey',
      'infoHeight',
    ]);
    expect(json['futureKey'], {'nested': true});
    expect(json['anotherFutureKey'], [1, 2]);

    final again = AppSettings.inMemory(json);
    expect(again.toJson(), json);
    expect(again.explorerWidth, 300);
  });

  test('setter semantics match the old map behaviour', () {
    final settings = AppSettings.inMemory();
    // arduinoCliPath = null writes an explicit null.
    settings.arduinoCliPath = '/bin/cli';
    settings.arduinoCliPath = null;
    expect(settings.arduinoCliPath, isNull);
    expect(settings.toJson().containsKey('arduinoCliPath'), isTrue);
    expect(settings.toJson()['arduinoCliPath'], isNull);

    // lastProjectPath = null removes the key.
    settings.lastProjectPath = '/tmp/P/P.arp';
    expect(settings.lastProjectPath, '/tmp/P/P.arp');
    settings.lastProjectPath = null;
    expect(settings.toJson().containsKey('lastProjectPath'), isFalse);

    // lastDialogFolder ignores null/empty.
    settings.lastDialogFolder = null;
    settings.lastDialogFolder = '';
    expect(settings.toJson().containsKey('lastDialogFolder'), isFalse);
  });

  test('recent projects: newest first, deduped, max 5', () {
    final settings = AppSettings.inMemory();
    for (var i = 0; i < 7; i++) {
      settings.addRecentProject('/tmp/P$i/P$i.arp');
    }
    expect(settings.recentProjects, hasLength(5));
    expect(settings.recentProjects.first, '/tmp/P6/P6.arp');
    expect(settings.lastProjectPath, '/tmp/P6/P6.arp');
    settings.addRecentProject('/tmp/P3/P3.arp');
    expect(settings.recentProjects.first, '/tmp/P3/P3.arp');
    expect(
      settings.recentProjects.where((p) => p == '/tmp/P3/P3.arp'),
      hasLength(1),
    );
  });

  test('recent projects fall back to lastProjectPath', () {
    final settings = AppSettings.inMemory({'lastProjectPath': '/tmp/P/P.arp'});
    expect(settings.recentProjects, ['/tmp/P/P.arp']);
  });

  test('dialog sizes round-trip', () {
    final settings = AppSettings.inMemory();
    settings.setDialogSize('board', 640, 480);
    settings.setDialogSize('library', 800, 600);
    final again = AppSettings.inMemory(settings.toJson());
    expect(again.dialogSizes['board'], [640.0, 480.0]);
    expect(again.dialogSizes['library'], [800.0, 600.0]);
  });

  test('file-backed save is atomic: no temp left, content written', () async {
    final dir = await Directory.systemTemp.createTemp('ardestan_settings');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/settings.json');
    file.writeAsStringSync('{"explorerWidth": 200}');
    final settings = AppSettings.forFile(file);
    settings.explorerWidth = 320;
    settings.infoHeight = 180;
    final decoded = jsonDecode(file.readAsStringSync()) as Map;
    expect(decoded['explorerWidth'], 320);
    expect(decoded['infoHeight'], 180);
    final leftovers = dir
        .listSync()
        .where((e) => e.path.contains('.tmp'))
        .toList();
    expect(leftovers, isEmpty);
  });

  test('failed settings save keeps the old file and leaves no temp', () async {
    final dir = await Directory.systemTemp.createTemp('ardestan_settings');
    addTearDown(() => dir.delete(recursive: true));
    // A directory where settings.json belongs: the rename fails,
    // the save is best-effort (no throw), nothing is destroyed.
    final file = File('${dir.path}/settings.json');
    Directory(file.path).createSync();
    final settings = AppSettings.forFile(file);
    settings.explorerWidth = 320;
    expect(Directory(file.path).existsSync(), isTrue);
    final leftovers = dir
        .listSync()
        .where((e) => e.path.contains('.tmp'))
        .toList();
    expect(leftovers, isEmpty);
  });
}
