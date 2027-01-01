import 'dart:io';

import 'package:ardestan/ardestan.dart';
import 'package:ardestan_app/src/app_settings.dart';
import 'package:ardestan_app/src/app_state.dart';
import 'package:ardestan_app/src/editor_state.dart';
import 'package:ardestan_app/src/main_window.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Main-window flow tests (refactor item 10): menus, Close
/// Project Save/Don't Save/Cancel, tab-close dirty prompt, quit
/// prompt, and opening a project over a dirty one. State is
/// injected as an [AppState] with in-memory settings, so no real
/// settings.json is touched.
ArClassDatabase testDb() => ArClassDatabase.fromJsonString('''
[
  {"className": "metro", "numOfInlets": 2, "numOfOutlets": 1,
   "minArgNum": 0, "maxArgNum": 1, "argTypes": ["if"]},
  {"className": "toggle", "numOfInlets": 1, "numOfOutlets": 1,
   "minArgNum": 0, "maxArgNum": 0, "argTypes": []}
]
''');

class Harness {
  Harness(this.controller, this.settings, this.appState);
  final EditorController controller;
  final AppSettings settings;
  final AppState appState;
}

Future<Harness> pumpWindow(WidgetTester tester, {AppSettings? settings}) async {
  tester.view.physicalSize = const Size(1400, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final controller = EditorController(db: testDb());
  final effectiveSettings = settings ?? AppSettings.inMemory();
  final appState = AppState(
    editor: controller,
    settings: effectiveSettings,
    helpNames: const ['metro'],
  );
  await tester.pumpWidget(MaterialApp(home: MainWindow(appState: appState)));
  await tester.pump();
  return Harness(controller, effectiveSettings, appState);
}

/// Lets real file IO (save/load) complete inside a widget test.
Future<void> settleIo(WidgetTester tester) async {
  // Each awaited IO step in the fake-async zone needs a real
  // event-loop turn; cycle a few times, then settle frames.
  for (var i = 0; i < 20; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

Future<void> tapMenu(WidgetTester tester, String menu, String item) async {
  await tester.tap(find.text(menu));
  await tester.pumpAndSettle();
  await tester.tap(find.text(item));
  await tester.pumpAndSettle();
}

/// Creates a temp project directory with a `.arp` and a main
/// patch; returns (projectDir, arpPath, patchPath).
(Directory, String, String) makeProject(String name) {
  final root = Directory.systemTemp.createTempSync('ardestan_flow');
  addTearDown(() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  });
  final dir = Directory('${root.path}/$name')..createSync();
  final arpPath = '${dir.path}/$name.arp';
  File(arpPath).writeAsStringSync(
    encodeJsonLikeGson(ProjectSettings(boardName: 'Uno').toJson()),
  );
  final patchPath = '${dir.path}/main.ard';
  File(patchPath).writeAsStringSync(
    encodeJsonLikeGson(
      ArProgram(
        instances: [
          ArInstance(
            instanceName: 'metro_0',
            className: 'metro',
            numOfInlets: 2,
            args: [ArArg('INT', '1000')],
            boxText: 'metro 1000',
          ),
        ],
      ).toJson(),
    ),
  );
  return (dir, arpPath, patchPath);
}

/// Adopts [dir] as the open project with main.ard open and dirty.
Future<void> openDirtyProject(
  WidgetTester tester,
  Harness h,
  Directory dir,
  String patchPath,
) async {
  h.controller.setProject(
    ArProject(
      dir: dir,
      setting: ProjectSettings(boardName: 'Uno'),
    ),
    [patchPath],
  );
  h.controller.loadProgram(
    ArProgram.fromJsonString(File(patchPath).readAsStringSync()),
    patchPath,
  );
  await tester.pump();
  h.controller.addObject('toggle', const Offset(10, 80));
  await tester.pump();
  expect(h.controller.anyDirty, isTrue);
}

void main() {
  testWidgets('menus present with their items', (tester) async {
    final h = await pumpWindow(tester);
    for (final menu in ['File', 'Edit', 'Put', 'Project', 'Tools', 'Help']) {
      expect(find.text(menu), findsOneWidget, reason: '$menu menu');
    }

    await tester.tap(find.text('File'));
    await tester.pumpAndSettle();
    for (final item in [
      'New Patch',
      'Recent Projects',
      'Examples',
      'Save',
      'Save As',
      'Export as PDF...',
      'Close',
      'Close All',
      'Preferences',
      'Quit',
    ]) {
      expect(find.text(item), findsOneWidget, reason: 'File > $item');
    }
    await tester.tap(find.text('File'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Project'));
    await tester.pumpAndSettle();
    for (final item in [
      'New Project',
      'Open Project',
      'Close Project',
      'Project Settings',
    ]) {
      expect(find.text(item), findsOneWidget, reason: 'Project > $item');
    }
    // Recent Projects / Examples live in File, not Project.
    expect(find.text('Recent Projects'), findsNothing);
    expect(find.text('Examples'), findsNothing);
    // Close Project is disabled with no project open.
    final closeProject = tester.widget<MenuItemButton>(
      find.ancestor(
        of: find.text('Close Project'),
        matching: find.byType(MenuItemButton),
      ),
    );
    expect(closeProject.onPressed, isNull);
    expect(h.controller.project, isNull);
  });

  testWidgets('Examples are grouped into category submenus', (tester) async {
    await pumpWindow(tester);
    await tester.tap(find.text('File'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Examples'));
    await tester.pumpAndSettle();
    // Only the two categories show at this level, not the
    // 30 projects as one flat list.
    expect(find.text('Basic Tutorials'), findsOneWidget);
    expect(find.text('ARDX Compatible'), findsOneWidget);
    expect(find.text('01 Hello Serial Monitor'), findsNothing);
    expect(find.text('ARDX CIRC-01 Blinking LED'), findsNothing);

    await tester.tap(find.text('Basic Tutorials'));
    await tester.pumpAndSettle();
    expect(find.text('01 Hello Serial Monitor'), findsOneWidget);
    expect(find.text('17 Stepper Motor'), findsOneWidget);

    await tester.tap(find.text('ARDX Compatible'));
    await tester.pumpAndSettle();
    expect(find.text('ARDX CIRC-01 Blinking LED'), findsOneWidget);
    expect(find.text('ARDX CIRC-13 Vibration'), findsOneWidget);
  });

  testWidgets('Close Project: Save writes the dirty patch and closes', (
    tester,
  ) async {
    final (dir, arpPath, patchPath) = makeProject('Project01');
    final settings = AppSettings.inMemory({'lastProjectPath': arpPath});
    final h = await pumpWindow(tester, settings: settings);
    await openDirtyProject(tester, h, dir, patchPath);

    await tapMenu(tester, 'Project', 'Close Project');
    // The 3-way dialog lists the dirty file.
    expect(find.text('Unsaved changes'), findsOneWidget);
    expect(find.textContaining('main.ard'), findsWidgets);
    expect(find.text('Save'), findsOneWidget);
    expect(find.text("Don't Save"), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);

    await tester.tap(find.text('Save'));
    await settleIo(tester);

    expect(h.controller.project, isNull);
    expect(h.controller.documents, isEmpty);
    expect(settings.lastProjectPath, isNull);
    final saved = ArProgram.fromJsonString(File(patchPath).readAsStringSync());
    expect(saved.instances.map((i) => i.className), ['metro', 'toggle']);
  });

  testWidgets("Close Project: Cancel keeps, Don't Save discards", (
    tester,
  ) async {
    final (dir, _, patchPath) = makeProject('Project01');
    final h = await pumpWindow(tester);
    await openDirtyProject(tester, h, dir, patchPath);

    await tapMenu(tester, 'Project', 'Close Project');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(h.controller.project, isNotNull);
    expect(h.controller.documents, hasLength(1));
    expect(h.controller.anyDirty, isTrue);

    await tapMenu(tester, 'Project', 'Close Project');
    await tester.tap(find.text("Don't Save"));
    await tester.pumpAndSettle();
    expect(h.controller.project, isNull);
    expect(h.controller.documents, isEmpty);
    // Discarded: the file still has only the metro.
    final onDisk = ArProgram.fromJsonString(File(patchPath).readAsStringSync());
    expect(onDisk.instances, hasLength(1));
  });

  testWidgets('tab close: dirty prompt, Cancel keeps, Don\'t Save closes', (
    tester,
  ) async {
    final (dir, _, patchPath) = makeProject('Project01');
    final h = await pumpWindow(tester);
    await openDirtyProject(tester, h, dir, patchPath);
    // A second, clean tab.
    h.controller.loadHelpProgram(ArProgram(), 'metro');
    await tester.pump();
    expect(h.controller.documents, hasLength(2));

    // Close the dirty tab (first close icon) -> prompt.
    await tester.tap(find.byIcon(Icons.close).first);
    await tester.pumpAndSettle();
    expect(find.text('Unsaved changes'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(h.controller.documents, hasLength(2));

    await tester.tap(find.byIcon(Icons.close).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text("Don't Save"));
    await tester.pumpAndSettle();
    expect(h.controller.documents, hasLength(1));
    expect(h.controller.project, isNotNull);

    // The clean help tab closes with no prompt.
    await tester.tap(find.byIcon(Icons.close).first);
    await tester.pumpAndSettle();
    expect(find.text('Unsaved changes'), findsNothing);
    expect(h.controller.documents, isEmpty);
  });

  testWidgets('quit prompt: dirty Cancel aborts, clean asks Confirm Exit', (
    tester,
  ) async {
    final (dir, _, patchPath) = makeProject('Project01');
    final h = await pumpWindow(tester);
    await openDirtyProject(tester, h, dir, patchPath);

    // Dirty: Quit first asks about unsaved changes; Cancel aborts
    // the quit (no Confirm Exit dialog).
    await tapMenu(tester, 'File', 'Quit');
    expect(find.text('Unsaved changes'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Confirm Exit'), findsNothing);
    expect(h.controller.documents, hasLength(1));

    // Clean (undo the toggle): Quit asks Confirm Exit; Cancel
    // keeps the app open. (Yes would exit(0), so it is not tapped.)
    h.controller.undo();
    await tester.pump();
    expect(h.controller.anyDirty, isFalse);
    await tapMenu(tester, 'File', 'Quit');
    expect(find.text('Confirm Exit'), findsOneWidget);
    expect(find.text('Do you want to exit the Ardestan IDE?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Confirm Exit'), findsNothing);
    expect(h.controller.documents, hasLength(1));
    expect(h.controller.project, isNotNull);
  });

  testWidgets('open project over dirty: Cancel keeps, Don\'t Save opens', (
    tester,
  ) async {
    final (dirA, _, patchA) = makeProject('ProjectA');
    final (_, arpB, _) = makeProject('ProjectB');
    final h = await pumpWindow(tester);
    await openDirtyProject(tester, h, dirA, patchA);

    Future<void> openProjectB() async {
      await tapMenu(tester, 'Project', 'Open Project');
      // Non-Windows fallback: path text entry.
      expect(find.text('Open Project'), findsWidgets);
      await tester.enterText(find.byType(TextField), arpB);
      await tester.tap(find.text('Open'));
      await settleIo(tester);
    }

    await openProjectB();
    expect(find.text('Unsaved changes'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(h.controller.project!.projectName, 'ProjectA');
    expect(h.controller.documents, hasLength(1));
    expect(h.controller.anyDirty, isTrue);

    await openProjectB();
    expect(find.text('Unsaved changes'), findsOneWidget);
    await tester.tap(find.text("Don't Save"));
    await settleIo(tester);
    expect(h.controller.project!.projectName, 'ProjectB');
    expect(h.controller.documents, isEmpty);
    expect(h.settings.lastProjectPath, arpB);
    expect(h.settings.recentProjects.first, arpB);
  });
}
