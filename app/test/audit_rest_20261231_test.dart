// Regression tests for the 2026-12-31 rest-of-Ardestan audit
// (editor core): paste connection caps, markSaved removing the
// active duplicate tab, transaction document binding.
import 'package:ardestan/ardestan.dart';
import 'package:ardestan_app/src/editor_state.dart';
import 'package:flutter_test/flutter_test.dart';

ArClassDatabase testDb() => ArClassDatabase.fromJsonString('''
[
  {"className": "metro", "numOfInlets": 2, "numOfOutlets": 1,
   "minArgNum": 0, "maxArgNum": 1, "argTypes": ["if"]},
  {"className": "toggle", "numOfInlets": 1, "numOfOutlets": 1,
   "minArgNum": 0, "maxArgNum": 0, "argTypes": []}
]
''');

ArInstance inst(String name, String cls) =>
    ArInstance(instanceName: name, className: cls, boxText: cls);

void main() {
  test('paste respects the 1024-connection cap', () {
    final c = EditorController(db: testDb())..newPatch();
    c.program.instances.addAll([
      inst('metro_0', 'metro'),
      inst('toggle_0', 'toggle'),
    ]);
    for (var i = 0; i < 600; i++) {
      c.program.connections.add(ArConnection('metro_0', 0, 'toggle_0', 0));
    }
    c.selectAll();
    expect(c.copySelected(), isTrue);
    c.paste(); // would reach 1200 connections
    expect(c.program.connections, hasLength(600));
    expect(c.program.instances, hasLength(2));
    expect(c.consoleLines.join('\n'), contains('paste not done'));
  });

  test('paste respects the 63-cords-per-object cap', () {
    final c = EditorController(db: testDb())..newPatch();
    c.program.instances.addAll([
      inst('metro_0', 'metro'),
      inst('toggle_0', 'toggle'),
    ]);
    for (var i = 0; i < 64; i++) {
      c.program.connections.add(ArConnection('metro_0', 0, 'toggle_0', 0));
    }
    c.selectAll();
    c.copySelected();
    // Remove the originals so only the per-object cap can bite.
    c.program.connections.clear();
    c.paste();
    expect(c.program.connections, isEmpty);
    expect(c.program.instances, hasLength(2));
  });

  test('ordinary paste still works', () {
    final c = EditorController(db: testDb())..newPatch();
    c.addObject('metro 100', const Offset(0, 0));
    c.addObject('toggle', const Offset(100, 0));
    c.addConnection('metro_0', 0, 'toggle_0', 0);
    c.selectAll();
    c.copySelected();
    c.paste();
    expect(c.program.instances, hasLength(4));
    expect(c.program.connections, hasLength(2));
  });

  test('markSaved removing the active duplicate keeps a valid active tab', () {
    final c = EditorController(db: testDb());
    c.loadProgram(ArProgram(), '/tmp/a.ard');
    c.loadProgram(ArProgram(), '/tmp/b.ard'); // active, last, clean
    c.markSaved('/tmp/b.ard', document: c.documents[0]);
    expect(c.documents, hasLength(1));
    expect(c.active.patchPath, '/tmp/b.ard'); // must not RangeError
  });

  test('transaction ended on another tab rolls back its own tab', () {
    final c = EditorController(db: testDb())..newPatch();
    c.addObject('metro 100', const Offset(0, 0));
    final depthBefore = c.active.undoStack.length;
    c.beginTransaction(); // drag starts, no movement
    c.newPatch(); // tab switch mid-drag
    c.addObject('toggle', const Offset(0, 0));
    c.endTransaction();
    c.activateDocument(0);
    // The no-op transaction entry was rolled back on tab 1, so
    // one undo undoes the metro add (not a phantom step).
    expect(c.active.undoStack, hasLength(depthBefore));
    c.undo();
    expect(c.program.instances, isEmpty);
  });

  test('nested begin with no change pushes one undo entry', () {
    final c = EditorController(db: testDb())..newPatch();
    c.addObject('metro 100', const Offset(0, 0));
    final depthBefore = c.active.undoStack.length;
    c.beginTransaction();
    c.beginTransaction();
    c.moveSelectedBy(const Offset(10, 0));
    c.endTransaction();
    c.endTransaction();
    expect(c.active.undoStack, hasLength(depthBefore + 1));
    c.undo();
    expect(c.program.instances.single.x, 0);
  });
}
