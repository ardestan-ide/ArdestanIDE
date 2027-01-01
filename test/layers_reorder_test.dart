// ArProgram.reorderLayers (the Layers tab's drag-and-drop):
// whole-order assignment front-to-back, z normalization to
// spaced values, no-op on drop-in-place, whole rejection of a
// stale/non-permutation list.
import 'package:ardestan/ardestan.dart';
import 'package:test/test.dart';

ArProgram mixedPatch() => ArProgram(
      instances: [
        ArInstance(
            instanceName: 'metro_0', className: 'metro', boxText: 'metro'),
        ArInstance(
          instanceName: 'toggle_0',
          className: 'toggle',
          boxText: 'toggle',
        ),
      ],
      connections: [ArConnection('metro_0', 0, 'toggle_0', 0)],
      comments: [ArComment(comment: 'hello')],
      images: [ArPatchImage(id: 'img_1', data: 'image_01')],
    );

List<String> frontToBack(ArProgram p) => [
      for (final item in p.layerOrder().reversed)
        '${item.kind.name}[${item.index}]',
    ];

void main() {
  group('reorderLayers', () {
    test('defaults list boxes/comments over image over wire', () {
      // Effective z: wire 0, image 100, comment/box 200; at
      // z 200 the kind tie-break puts boxes over the comment,
      // later list index in front.
      expect(frontToBack(mixedPatch()), [
        'instance[1]',
        'instance[0]',
        'comment[0]',
        'image[0]',
        'connection[0]',
      ]);
    });

    test('reorder normalizes z to 10, 20, ... back-to-front', () {
      final p = mixedPatch();
      final changed = p.reorderLayers([
        (kind: ArLayerKind.connection, index: 0),
        (kind: ArLayerKind.image, index: 0),
        (kind: ArLayerKind.comment, index: 0),
        (kind: ArLayerKind.instance, index: 0),
        (kind: ArLayerKind.instance, index: 1),
      ]);
      expect(changed, isTrue);
      expect(frontToBack(p), [
        'connection[0]',
        'image[0]',
        'comment[0]',
        'instance[0]',
        'instance[1]',
      ]);
      // Back-to-front: toggle 10, metro 20, comment 30,
      // image 40, wire 50 -- strictly increasing effective z,
      // no tie-breaks involved.
      expect(p.instances[1].z, 10);
      expect(p.instances[0].z, 20);
      expect(p.comments.single.z, 30);
      expect(p.images.single.z, 40);
      expect(p.connections.single.z, 50);
      final zs = [for (final item in p.layerOrder()) item.effectiveZ];
      expect(zs, [10, 20, 30, 40, 50]);
    });

    test('a normalized value on a kind default is stored unset', () {
      // 20 elements: the back-to-front 20th lands on z 200,
      // the comment/box default, and is stored as null while
      // keeping effective z 200. The 10th (z 100, the image
      // default) likewise.
      final p = ArProgram(
        instances: [
          for (var i = 0; i < 18; i++)
            ArInstance(instanceName: 'metro_$i', boxText: 'metro'),
        ],
        comments: [ArComment(comment: 'top')],
        images: [ArPatchImage(id: 'img_1', data: 'image_01')],
      );
      // Back-to-front: 9 boxes (z 10..90), the image (z 100,
      // its default), 9 more boxes (z 110..190), the comment
      // in front (z 200, its default).
      final backToFront = <ArLayerRef>[
        for (var i = 0; i < 9; i++) (kind: ArLayerKind.instance, index: i),
        (kind: ArLayerKind.image, index: 0),
        for (var i = 9; i < 18; i++) (kind: ArLayerKind.instance, index: i),
        (kind: ArLayerKind.comment, index: 0),
      ];
      final refs = backToFront.reversed.toList();
      expect(refs, hasLength(20));
      expect(p.reorderLayers(refs), isTrue);
      expect(p.comments.single.z, isNull);
      expect(p.comments.single.effectiveZ, 200);
      expect(p.images.single.z, isNull);
      expect(p.images.single.effectiveZ, 100);
      expect(
        [for (final item in p.layerOrder()) item.effectiveZ],
        [for (var i = 1; i <= 20; i++) i * 10.0],
      );
      expect(frontToBack(p).first, 'comment[0]');
    });

    test('drop back in place is a no-op, z untouched', () {
      final p = mixedPatch();
      p.images.single.z = 150; // non-normalized, still same order
      final before = p.toJsonString();
      final changed = p.reorderLayers([
        for (final item in p.layerOrder().reversed) item.ref,
      ]);
      expect(changed, isFalse);
      expect(p.toJsonString(), before);
      expect(p.images.single.z, 150);
    });

    test('non-permutation lists are rejected whole', () {
      final p = mixedPatch();
      final before = p.toJsonString();
      final all = [for (final item in p.layerOrder().reversed) item.ref];
      // Missing one element.
      expect(p.reorderLayers(all.sublist(1)), isFalse);
      // Duplicated element (and one missing).
      expect(p.reorderLayers([...all.sublist(1), all[1]]), isFalse);
      // Out-of-range index.
      expect(
        p.reorderLayers([
          (kind: ArLayerKind.instance, index: 99),
          ...all.sublist(1),
        ]),
        isFalse,
      );
      // Empty list on a non-empty patch.
      expect(p.reorderLayers(const []), isFalse);
      expect(p.toJsonString(), before);
    });

    test('empty patch: empty reorder is a no-op', () {
      expect(ArProgram().reorderLayers(const []), isFalse);
    });

    test('explicit z order is what the list shows', () {
      final p = mixedPatch();
      p.connections.single.z = 500; // wire in front of everything
      p.instances[0].z = -5; // metro behind the image
      expect(frontToBack(p), [
        'connection[0]',
        'instance[1]',
        'comment[0]',
        'image[0]',
        'instance[0]',
      ]);
    });
  });
}
