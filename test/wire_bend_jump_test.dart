import 'dart:convert';
import 'dart:io';

import 'package:ardestan/ardestan.dart';
import 'package:test/test.dart';

/// Bent wires + jump symbol: the optional display-only
/// `points` / `jump` connection fields, their JSON round-trip
/// and tolerant loading, the shared wire geometry, PDF
/// polyline/hop drawing, and the generator ignoring both.

String contentStreamOf(List<int> pdf) {
  final text = latin1.decode(pdf);
  final start = text.indexOf('stream\n') + 'stream\n'.length;
  final end = text.indexOf('\nendstream');
  return utf8.decode(ZLibDecoder().convert(pdf.sublist(start, end)));
}

ArInstance box(String name, String className, int x, int y) => ArInstance(
      instanceName: name,
      className: className,
      x: x,
      y: y,
      w: 64,
      h: 16,
      numOfInlets: 1,
      numOfOutlets: 1,
      boxText: className,
    );

void main() {
  group('connection points/jump JSON', () {
    test('round-trips points and jump, in canonical key order', () {
      final program = ArProgram(
        connections: [
          ArConnection(
            'a_0',
            0,
            'b_0',
            0,
            points: [ArWirePoint(10, 20.5), ArWirePoint(-3.25, 40)],
            jump: true,
          ),
        ],
      );
      final text = encodeJsonLikeGson(program.toJson());
      expect(text, contains('"points": ['));
      expect(text, contains('"jump": true'));
      // After inletNo, points before jump.
      expect(
        text.indexOf('"inletNo"') < text.indexOf('"points"') &&
            text.indexOf('"points"') < text.indexOf('"jump"'),
        isTrue,
      );
      final again = ArProgram.fromJsonString(text);
      expect(again.toJson(), program.toJson());
      expect(again.connections.single.points, [
        ArWirePoint(10, 20.5),
        ArWirePoint(-3.25, 40),
      ]);
      expect(again.connections.single.jump, isTrue);
      // The compact snapshot form (undo / dirty check) too.
      expect(
        ArProgram.fromJsonString(program.toJsonString()).toJson(),
        program.toJson(),
      );
    });

    test('omitted when empty/false, so straight cords are unchanged', () {
      final conn = ArConnection('a_0', 0, 'b_0', 0);
      expect(conn.toJson().keys, ['src', 'outletNo', 'dest', 'inletNo']);
      conn.points = [ArWirePoint(1, 2)];
      conn.points = [];
      expect(conn.toJson(), isNot(contains('points')));
      conn.jump = true;
      conn.jump = false;
      expect(conn.toJson(), isNot(contains('jump')));
    });

    test('old file without the fields loads straight, no jump', () {
      final program = ArProgram.fromJsonString(
        '{"instances":[],"connections":[{"src":"a_0","outletNo":0,'
        '"dest":"b_0","inletNo":0}],"comments":[]}',
      );
      expect(program.connections.single.points, isEmpty);
      expect(program.connections.single.jump, isFalse);
    });

    test('malformed points/jump do not crash the loader', () {
      ArConnection load(String extra) => ArProgram.fromJsonString(
            '{"instances":[],"connections":[{"src":"a_0","outletNo":0,'
            '"dest":"b_0","inletNo":0$extra}],"comments":[]}',
          ).connections.single;

      expect(load(',"points":"nope"').points, isEmpty);
      expect(load(',"points":42').points, isEmpty);
      expect(load(',"points":null').points, isEmpty);
      // Invalid entries dropped, valid ones kept, in order.
      expect(
        load(
          ',"points":[[1,2],"x",[3],[4,5,6],["6",7],[null,8],'
          '[9,10],[1e999,0],[0,-1e999]]',
        ).points,
        [ArWirePoint(1, 2), ArWirePoint(9, 10)],
      );
      expect(load(',"jump":"true"').jump, isFalse);
      expect(load(',"jump":1').jump, isFalse);
      expect(load(',"jump":null').jump, isFalse);
      expect(load(',"jump":false').jump, isFalse);
      expect(load(',"jump":true').jump, isTrue);
    });
  });

  group('wire geometry', () {
    test('orthogonal points: vertical, horizontal, vertical', () {
      expect(
        orthogonalWirePoints(ArWirePoint(10, 16), ArWirePoint(110, 100)),
        [ArWirePoint(10, 58), ArWirePoint(110, 58)],
      );
      // Already aligned: no bend points needed.
      expect(
        orthogonalWirePoints(ArWirePoint(10, 16), ArWirePoint(10, 100)),
        isEmpty,
      );
      // Destination above: exit straight down a stub, run
      // up a channel, enter the inlet from above.
      expect(
        orthogonalWirePoints(ArWirePoint(10, 100), ArWirePoint(110, 16)),
        [
          ArWirePoint(10, 116),
          ArWirePoint(60, 116),
          ArWirePoint(60, 0),
          ArWirePoint(110, 0),
        ],
      );
      // Level ports: same stub/channel route, no sideways
      // exit or entry.
      expect(
        orthogonalWirePoints(ArWirePoint(10, 50), ArWirePoint(110, 50)),
        [
          ArWirePoint(10, 66),
          ArWirePoint(60, 66),
          ArWirePoint(60, 34),
          ArWirePoint(110, 34),
        ],
      );
      // Aligned but destination above: channel offset to
      // the right instead of retracing the same vertical.
      expect(
        orthogonalWirePoints(ArWirePoint(10, 100), ArWirePoint(10, 16)),
        [
          ArWirePoint(10, 116),
          ArWirePoint(34, 116),
          ArWirePoint(34, 0),
          ArWirePoint(10, 0),
        ],
      );
    });

    test('distance and projection follow the polyline', () {
      final polyline = [
        ArWirePoint(0, 0),
        ArWirePoint(0, 50),
        ArWirePoint(100, 50),
      ];
      expect(wireDistanceToPolyline(ArWirePoint(3, 25), polyline), 3);
      expect(wireDistanceToPolyline(ArWirePoint(50, 44), polyline), 6);
      final hit = wireProjection(ArWirePoint(30, 60), polyline)!;
      expect(hit.segment, 1);
      expect(hit.point, ArWirePoint(30, 50));
    });

    test('jump crossings: proper intersections only', () {
      final horizontal = [ArWirePoint(0, 50), ArWirePoint(100, 50)];
      // Crossing in the middle of both segments.
      var crossings = wireJumpCrossings(horizontal, [
        [ArWirePoint(50, 0), ArWirePoint(50, 100)],
      ]);
      expect(crossings, hasLength(1));
      expect(crossings.single.center, ArWirePoint(50, 50));
      expect(crossings.single.radius, jumpSymbolRadius);

      // Shared endpoint (cords meeting at a port): no hop.
      crossings = wireJumpCrossings(horizontal, [
        [ArWirePoint(0, 50), ArWirePoint(0, 100)],
      ]);
      expect(crossings, isEmpty);
      // T-touch at the other cord's endpoint: no hop.
      crossings = wireJumpCrossings(horizontal, [
        [ArWirePoint(50, 50), ArWirePoint(50, 100)],
      ]);
      expect(crossings, isEmpty);
      // Collinear overlap: no hop.
      crossings = wireJumpCrossings(horizontal, [
        [ArWirePoint(20, 50), ArWirePoint(80, 50)],
      ]);
      expect(crossings, isEmpty);
      // Parallel, no crossing.
      crossings = wireJumpCrossings(horizontal, [
        [ArWirePoint(0, 60), ArWirePoint(100, 60)],
      ]);
      expect(crossings, isEmpty);
    });

    test('jump crossing near a bend shrinks, too near is dropped', () {
      final polyline = [
        ArWirePoint(0, 0),
        ArWirePoint(100, 0),
        ArWirePoint(100, 100),
      ];
      // 4 units from the bend: radius shrinks to 4.
      var crossings = wireJumpCrossings(polyline, [
        [ArWirePoint(96, -50), ArWirePoint(96, 50)],
      ]);
      expect(crossings.single.radius, 4);
      // 1 unit from the bend: no room, dropped.
      crossings = wireJumpCrossings(polyline, [
        [ArWirePoint(99, -50), ArWirePoint(99, 50)],
      ]);
      expect(crossings, isEmpty);
    });

    test('jump normal: always up (left if vertical), any direction', () {
      // Horizontal: up whichever way the cord runs -- the hop
      // must not bulge downward on a right-to-left cord.
      expect(wireJumpNormal(1, 0), ArWirePoint(0, -1));
      expect(wireJumpNormal(-1, 0), ArWirePoint(0, -1));
      // Vertical: left whichever way it runs.
      expect(wireJumpNormal(0, 1), ArWirePoint(-1, 0));
      expect(wireJumpNormal(0, -1), ArWirePoint(-1, 0));
      // Diagonal: the upward side, same for the reversed cord.
      const s = 0.7071067811865476;
      for (final (ux, uy) in [
        (s, s),
        (s, -s),
        (-s, s),
        (-s, -s),
        (0.6, 0.8),
        (-0.8, 0.6),
      ]) {
        final n = wireJumpNormal(ux, uy);
        expect(n.y, lessThan(0), reason: 'direction ($ux, $uy)');
        expect(wireJumpNormal(-ux, -uy), n,
            reason: 'reversed ($ux, $uy)');
      }
    });

    test('crossings come out in order along the cord, hops spaced', () {
      final horizontal = [ArWirePoint(0, 50), ArWirePoint(200, 50)];
      final crossings = wireJumpCrossings(horizontal, [
        [ArWirePoint(150, 0), ArWirePoint(150, 100)],
        [ArWirePoint(50, 0), ArWirePoint(50, 100)],
        // 4 units after the x=50 crossing: its hop would
        // overlap, so it is dropped.
        [ArWirePoint(54, 0), ArWirePoint(54, 100)],
      ]);
      expect(
        crossings.map((c) => c.center.x),
        [50, 150],
      );
    });
  });

  group('PDF export', () {
    // a (outlet centre x=4,y=16) -> b (inlet x=204,y=116),
    // crossed at (104, 66) by c -> d running the other way.
    ArProgram crossed({required bool jump, required bool bent}) => ArProgram(
          instances: [
            box('a_0', 'metro', 0, 0),
            box('b_0', 'toggle', 200, 116),
            box('c_0', 'metro', 200, 0),
            box('d_0', 'toggle', 0, 116),
          ],
          connections: [
            ArConnection(
              'a_0',
              0,
              'b_0',
              0,
              points: bent ? [ArWirePoint(4, 66), ArWirePoint(204, 66)] : [],
              jump: jump,
            ),
            ArConnection('c_0', 0, 'd_0', 0),
          ],
        );

    test('draws the polyline through bend points', () {
      final content = contentStreamOf(
        PatchPdfGenerator.generatePdf(crossed(jump: false, bent: true)),
      );
      expect(
          content,
          contains('4.00 16.00 m 4.00 66.00 l 204.00 66.00 l '
              '204.00 116.00 l S'));
    });

    test('jump cord hops over the crossing cord', () {
      final content = contentStreamOf(
        PatchPdfGenerator.generatePdf(crossed(jump: false, bent: false)),
      );
      // Straight cord, no arc operators in the connection paths.
      expect(content, isNot(contains(' c ')));
      final jumped = contentStreamOf(
        PatchPdfGenerator.generatePdf(crossed(jump: true, bent: false)),
      );
      // The hop: line breaks before the crossing at (104, 66)
      // and two cubic quarter-arcs carry it over.
      expect(jumped, contains(' c '));
      expect(' c '.allMatches(jumped), hasLength(2));
    });

    test('jump hop bulges up even on a right-to-left cord', () {
      // a (outlet 204,16) -> b (inlet 4,116) bent into a
      // right-to-left horizontal run at y=66, crossed at
      // (104, 66) by the vertical c -> d cord. The semicircle
      // apex must be above the wire, at (104, 60), not below
      // at (104, 72).
      final program = ArProgram(
        instances: [
          box('a_0', 'metro', 200, 0),
          box('b_0', 'toggle', 0, 116),
          box('c_0', 'metro', 100, 0),
          box('d_0', 'toggle', 100, 116),
        ],
        connections: [
          ArConnection(
            'a_0',
            0,
            'b_0',
            0,
            points: [ArWirePoint(204, 66), ArWirePoint(4, 66)],
            jump: true,
          ),
          ArConnection('c_0', 0, 'd_0', 0),
        ],
      );
      final content =
          contentStreamOf(PatchPdfGenerator.generatePdf(program));
      expect(content, contains('104.00 60.00 c'));
      expect(content, isNot(contains('104.00 72.00')));
    });

    test('bend points outside the boxes still fit the page', () {
      final program = ArProgram(
        instances: [box('a_0', 'metro', 0, 0), box('b_0', 'toggle', 0, 100)],
        connections: [
          ArConnection(
            'a_0',
            0,
            'b_0',
            0,
            points: [ArWirePoint(1000, 58)],
          ),
        ],
      );
      final content = contentStreamOf(PatchPdfGenerator.generatePdf(program));
      expect(content, contains('1000.00 58.00 l'));
      // Landscape, because the wire makes the patch wide.
      final pdf = latin1.decode(PatchPdfGenerator.generatePdf(program));
      expect(pdf, contains('/MediaBox [0 0 841.89 595.28]'));
    });
  });

  test('generator ignores points and jump', () async {
    final classDb = await ArClassDatabase.loadDefault();
    final gen = ArduinoSourceCodeGenerator(
      classDb: classDb,
      assetsDir: 'assets/arduino',
    );
    ArProgram program({required bool decorated}) => ArProgram(
          instances: [
            ArInstance(
              instanceName: 'loadbang_0',
              className: 'loadbang',
              boxText: 'loadbang',
            ),
            ArInstance(
              instanceName: 'dout_0',
              className: 'dout',
              args: [ArArg('INT', '13')],
              numOfOutlets: 0,
              boxText: 'dout 13',
            ),
          ],
          connections: [
            ArConnection(
              'loadbang_0',
              0,
              'dout_0',
              0,
              points:
                  decorated ? [ArWirePoint(10, 50), ArWirePoint(90, 50)] : [],
              jump: decorated,
            ),
          ],
        );
    final plain =
        await gen.generate(program(decorated: false), sketchName: 'blink');
    final decorated =
        await gen.generate(program(decorated: true), sketchName: 'blink');
    expect(decorated.files, plain.files);
  });
}
