import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:ardestan/ardestan.dart';
import 'package:flutter/foundation.dart';

/// Decoded `ui.Image`s for placed patch images, keyed by the
/// embedded base64 content itself (identical content shared
/// by several placements -- or several patches -- decodes
/// once). Decoding is async: [imageFor] returns null while a
/// decode is in flight or after it failed, and listeners are
/// notified when a decode lands so the canvas repaints from
/// placeholder to image. Bounded: oldest entries are evicted
/// (and disposed) past [maxEntries].
class PatchImageCache extends ChangeNotifier {
  PatchImageCache._();

  /// The shared cache the canvas paints from.
  static final PatchImageCache instance = PatchImageCache._();

  static const int maxEntries = 64;

  // Insertion-ordered: first key is the oldest entry.
  final Map<String, ui.Image?> _images = <String, ui.Image?>{};
  final Set<String> _loading = <String>{};

  /// The decoded image for [data], or null when there is no
  /// data, the decode is still running, or it failed (the
  /// painter draws a placeholder then). Starts the decode on
  /// first ask.
  ui.Image? imageFor(ArImageData? data) {
    if (data == null || data.base64.isEmpty) return null;
    final key = data.base64;
    if (_images.containsKey(key)) {
      // Refresh recency so eviction drops truly stale images.
      final image = _images.remove(key);
      _images[key] = image;
      return image;
    }
    if (_loading.add(key)) {
      unawaited(_decode(key));
    }
    return null;
  }

  Future<void> _decode(String key) async {
    ui.Image? image;
    try {
      final bytes = base64Decode(key.replaceAll(RegExp(r'\s+'), ''));
      // Decode capped at 2048px long edge: app imports are
      // already <=1600, but a hand-written file could embed a
      // huge image and the canvas only needs display size.
      final descriptor = await ui.ImageDescriptor.encoded(
        await ui.ImmutableBuffer.fromUint8List(bytes),
      );
      try {
        final longEdge = descriptor.width > descriptor.height
            ? descriptor.width
            : descriptor.height;
        final scale = longEdge > 2048 ? 2048 / longEdge : 1.0;
        final codec = await descriptor.instantiateCodec(
          targetWidth: (descriptor.width * scale).round().clamp(1, 2048),
          targetHeight: (descriptor.height * scale).round().clamp(1, 2048),
        );
        try {
          final frame = await codec.getNextFrame();
          image = frame.image;
        } finally {
          codec.dispose();
        }
      } finally {
        descriptor.dispose();
      }
    } catch (_) {
      image = null; // placeholder; remembered so we do not retry per paint
    }
    _loading.remove(key);
    _images[key] = image;
    while (_images.length > maxEntries) {
      final oldest = _images.keys.first;
      _images.remove(oldest)?.dispose();
    }
    notifyListeners();
  }

  /// Test hook: drop every decoded image.
  @visibleForTesting
  void clear() {
    for (final image in _images.values) {
      image?.dispose();
    }
    _images.clear();
    _loading.clear();
  }
}
