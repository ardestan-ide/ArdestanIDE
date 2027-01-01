import 'package:ardestan_app/src/geometry.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('heading lines measure larger than body lines', () {
    final body = PatchGeometry.commentSizeForText(
      'Goal\nbody',
      fontName: 'Arial',
    );
    final heading = PatchGeometry.commentSizeForText(
      '## Goal\nbody',
      fontName: 'Arial',
    );
    expect(heading.height, greaterThan(body.height));
    // The marker takes no width: '## Goal' measures as bold
    // 'Goal' at 1.35x, wider than plain 'Goal' at 1x.
    expect(heading.width, greaterThan(body.width));
  });

  test('sans comment fonts fall back to sans, mono to Courier', () {
    expect(PatchGeometry.fontFallbackFor('Arial'), contains('Liberation Sans'));
    expect(PatchGeometry.fontFallbackFor('Courier'), contains('Courier'));
  });
}
