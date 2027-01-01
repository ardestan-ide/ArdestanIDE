import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:ardestan/ardestan.dart';

/// Image import for Put > Insert Image, using only dart:ui
/// (the app has no image package, and none is needed):
/// the platform codec decodes PNG/JPEG/GIF/WebP, downscales,
/// and re-encodes to PNG.
///
/// Storage policy (what lands in the `.ard` `imageData`):
///  * JPEG/PNG whose long edge is at most [maxStoredEdge] and
///    which needs no rotation is stored byte-for-byte as-is
///    (a JPEG photo stays a compact JPEG, not a huge PNG);
///  * anything larger is downscaled so its long edge is
///    [maxStoredEdge] and stored as PNG (dart:ui has no JPEG
///    encoder, so a downscaled photo becomes a PNG -- larger,
///    but bounded by the 1600px cap);
///  * GIF/WebP are always converted to PNG (first frame of an
///    animation), so the stored form is one the PDF exporter
///    embeds and every platform renders identically;
///  * a JPEG with EXIF orientation is re-encoded to PNG with
///    the orientation applied, so canvas and PDF agree.
class ImportedImage {
  const ImportedImage({
    required this.data,
    required this.pixelWidth,
    required this.pixelHeight,
    required this.displayWidth,
    required this.displayHeight,
    required this.downscaled,
    required this.reEncoded,
  });

  /// Embedded form to store in the patch.
  final ArImageData data;

  /// Pixel size of the stored image.
  final int pixelWidth;
  final int pixelHeight;

  /// Initial placement size in patch units: natural size,
  /// capped so the long edge is at most [maxDisplayEdge].
  final int displayWidth;
  final int displayHeight;

  /// The stored image is smaller than the source.
  final bool downscaled;

  /// The stored bytes are a re-encode, not the source bytes.
  final bool reEncoded;
}

/// Longest stored edge, in pixels.
const int maxStoredEdge = 1600;

/// Longest initial placement edge, in patch units.
const int maxDisplayEdge = 400;

class ImageImportException implements Exception {
  const ImageImportException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Sniff the image format from magic bytes (the file name /
/// extension is not trusted). Null when not PNG/JPEG/GIF/WebP.
String? sniffImageMime(Uint8List bytes) {
  bool starts(List<int> prefix, [int offset = 0]) {
    if (bytes.length < offset + prefix.length) return false;
    for (var i = 0; i < prefix.length; i++) {
      if (bytes[offset + i] != prefix[i]) return false;
    }
    return true;
  }

  if (starts(const [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])) {
    return 'image/png';
  }
  if (starts(const [0xff, 0xd8])) return 'image/jpeg';
  if (starts('GIF87a'.codeUnits) || starts('GIF89a'.codeUnits)) {
    return 'image/gif';
  }
  if (starts('RIFF'.codeUnits) && starts('WEBP'.codeUnits, 8)) {
    return 'image/webp';
  }
  return null;
}

/// EXIF orientation (1-8) of a JPEG, or 1 when absent /
/// unparseable. Only the APP1/Exif IFD0 Orientation tag is
/// read; that is all the import policy needs.
int jpegExifOrientation(Uint8List bytes) {
  try {
    var i = 2;
    while (i + 4 <= bytes.length && bytes[i] == 0xff) {
      final marker = bytes[i + 1];
      if (marker == 0xda || marker == 0xd9) break;
      final length = (bytes[i + 2] << 8) | bytes[i + 3];
      if (length < 2 || i + 2 + length > bytes.length) return 1;
      if (marker == 0xe1 &&
          length >= 8 &&
          String.fromCharCodes(bytes.sublist(i + 4, i + 10)) ==
              'Exif\x00\x00') {
        final tiff = i + 10;
        final littleEndian =
            bytes[tiff] == 0x49 && bytes[tiff + 1] == 0x49; // 'II'
        int u16(int offset) => littleEndian
            ? bytes[offset] | (bytes[offset + 1] << 8)
            : (bytes[offset] << 8) | bytes[offset + 1];
        int u32(int offset) => littleEndian
            ? bytes[offset] |
                  (bytes[offset + 1] << 8) |
                  (bytes[offset + 2] << 16) |
                  (bytes[offset + 3] << 24)
            : (bytes[offset] << 24) |
                  (bytes[offset + 1] << 16) |
                  (bytes[offset + 2] << 8) |
                  bytes[offset + 3];
        if (u16(tiff + 2) != 42) return 1;
        final ifd = tiff + u32(tiff + 4);
        if (ifd + 2 > bytes.length) return 1;
        final entries = u16(ifd);
        for (var e = 0; e < entries; e++) {
          final entry = ifd + 2 + e * 12;
          if (entry + 12 > bytes.length) return 1;
          if (u16(entry) == 0x0112 && u16(entry + 2) == 3) {
            final value = u16(entry + 8);
            return (value >= 1 && value <= 8) ? value : 1;
          }
        }
        return 1;
      }
      i += 2 + length;
    }
  } catch (_) {
    return 1;
  }
  return 1;
}

/// Import [bytes] as a patch image (see the storage policy
/// above). Throws [ImageImportException] for unsupported or
/// undecodable data; nothing is mutated on failure.
Future<ImportedImage> importImageBytes(Uint8List bytes) async {
  final mime = sniffImageMime(bytes);
  if (mime == null) {
    throw const ImageImportException(
      'Unsupported image format. Insert a PNG, JPEG, GIF or WebP image.',
    );
  }
  final orientation = mime == 'image/jpeg' ? jpegExifOrientation(bytes) : 1;

  final ui.ImageDescriptor descriptor;
  try {
    descriptor = await ui.ImageDescriptor.encoded(
      await ui.ImmutableBuffer.fromUint8List(bytes),
    );
  } catch (e) {
    throw ImageImportException('Could not decode the image: $e');
  }
  try {
    // Oriented size: ImageDescriptor already reports the
    // EXIF-oriented dimensions (and the codec produces the
    // rotated pixels), so no width/height swap here.
    final sourceW = descriptor.width;
    final sourceH = descriptor.height;
    if (sourceW <= 0 || sourceH <= 0) {
      throw const ImageImportException('Could not decode the image.');
    }
    final longEdge = sourceW > sourceH ? sourceW : sourceH;
    final downscaled = longEdge > maxStoredEdge;
    final keepOriginal =
        !downscaled &&
        orientation == 1 &&
        (mime == 'image/png' || mime == 'image/jpeg');

    final int storedW;
    final int storedH;
    final ArImageData data;
    if (keepOriginal) {
      storedW = sourceW;
      storedH = sourceH;
      data = ArImageData(mime: mime, base64: base64Encode(bytes));
    } else {
      // Target size in oriented space; the codec applies the
      // EXIF orientation and scales in one decode.
      final scale = downscaled ? maxStoredEdge / longEdge : 1.0;
      final targetW = (sourceW * scale).round().clamp(1, maxStoredEdge);
      final targetH = (sourceH * scale).round().clamp(1, maxStoredEdge);
      final codec = await descriptor.instantiateCodec(
        targetWidth: targetW,
        targetHeight: targetH,
      );
      try {
        final frame = await codec.getNextFrame();
        final image = frame.image;
        try {
          storedW = image.width;
          storedH = image.height;
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          if (png == null) {
            throw const ImageImportException(
              'Could not re-encode the image as PNG.',
            );
          }
          data = ArImageData(
            mime: 'image/png',
            base64: base64Encode(png.buffer.asUint8List()),
          );
        } finally {
          image.dispose();
        }
      } finally {
        codec.dispose();
      }
    }

    final displayScale =
        (storedW > storedH ? storedW : storedH) > maxDisplayEdge
        ? maxDisplayEdge / (storedW > storedH ? storedW : storedH)
        : 1.0;
    return ImportedImage(
      data: data,
      pixelWidth: storedW,
      pixelHeight: storedH,
      displayWidth: (storedW * displayScale).round().clamp(1, maxDisplayEdge),
      displayHeight: (storedH * displayScale).round().clamp(1, maxDisplayEdge),
      downscaled: downscaled,
      reEncoded: !keepOriginal,
    );
  } on ImageImportException {
    rethrow;
  } catch (e) {
    throw ImageImportException('Could not decode the image: $e');
  } finally {
    descriptor.dispose();
  }
}
