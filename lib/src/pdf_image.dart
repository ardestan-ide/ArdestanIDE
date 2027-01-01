/// Image decoding for PDF export, pure Dart (no image package
/// in the core package).
///
/// [decodeImageForPdf] turns one embedded [ArImageData] into a
/// PDF image XObject payload:
///
///  * JPEG is embedded as-is (`DCTDecode`) after reading its
///    frame header for size/components;
///  * PNG (all colour types and bit depths, interlaced or
///    not) and GIF (first frame) are decoded to 8-bit
///    DeviceRGB/DeviceGray samples, Flate-compressed, with
///    transparency split into an SMask alpha stream;
///  * anything else (WebP, corrupt data, absurd dimensions)
///    returns null and the exporter draws a placeholder box
///    instead of failing. WebP is not decoded here: writing a
///    VP8/VP8L decoder is out of scope, and the app converts
///    WebP/GIF imports to PNG when inserting, so only a
///    hand-written file can carry WebP into the exporter.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'model.dart';

/// A decoded image ready to become a PDF image XObject.
class PdfImagePayload {
  const PdfImagePayload({
    required this.width,
    required this.height,
    required this.colorSpace,
    required this.filter,
    required this.stream,
    this.decodeArray,
    this.alphaStream,
  });

  final int width;
  final int height;

  /// `DeviceRGB`, `DeviceGray` or `DeviceCMYK`.
  final String colorSpace;

  /// `FlateDecode` (decoded samples) or `DCTDecode` (JPEG).
  final String filter;

  /// The (already filtered) image stream bytes.
  final List<int> stream;

  /// Optional `/Decode` array (Adobe CMYK JPEGs are inverted).
  final List<double>? decodeArray;

  /// Optional SMask: Flate-compressed 8-bit DeviceGray alpha,
  /// same dimensions, or null when fully opaque.
  final List<int>? alphaStream;
}

/// Sanity caps: the app downscales imports to a 1600px long
/// edge, so anything near these caps is a hand-written file;
/// beyond them the exporter placeholders instead of trying to
/// allocate/embeds hundreds of megabytes.
const int _maxDimension = 20000;
const int _maxPixels = 40000000;

/// Decode [data] for PDF embedding, or null when unsupported
/// or corrupt. The format is sniffed from the magic bytes,
/// not trusted from [ArImageData.mime].
PdfImagePayload? decodeImageForPdf(ArImageData data) {
  final List<int> bytes;
  try {
    bytes = base64Decode(data.base64.replaceAll(RegExp(r'\s+'), ''));
  } catch (_) {
    return null;
  }
  try {
    if (_startsWith(
        bytes, const [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])) {
      return _decodePng(bytes);
    }
    if (_startsWith(bytes, const [0xff, 0xd8])) {
      return _decodeJpeg(bytes);
    }
    if (_startsWith(bytes, 'GIF87a'.codeUnits) ||
        _startsWith(bytes, 'GIF89a'.codeUnits)) {
      return _decodeGif(bytes);
    }
  } catch (_) {
    // Corrupt image data must not fail the whole export.
    return null;
  }
  return null;
}

bool _startsWith(List<int> bytes, List<int> prefix) {
  if (bytes.length < prefix.length) return false;
  for (var i = 0; i < prefix.length; i++) {
    if (bytes[i] != prefix[i]) return false;
  }
  return true;
}

bool _sizeOk(int width, int height) =>
    width > 0 &&
    height > 0 &&
    width <= _maxDimension &&
    height <= _maxDimension &&
    width * height <= _maxPixels;

PdfImagePayload _samplesPayload(
  int width,
  int height,
  String colorSpace,
  Uint8List samples,
  Uint8List? alpha,
) {
  List<int>? alphaStream;
  if (alpha != null && alpha.any((a) => a != 255)) {
    alphaStream = ZLibEncoder(level: 9).convert(alpha);
  }
  return PdfImagePayload(
    width: width,
    height: height,
    colorSpace: colorSpace,
    filter: 'FlateDecode',
    stream: ZLibEncoder(level: 9).convert(samples),
    alphaStream: alphaStream,
  );
}

// ---------------------------------------------------------------------------
// JPEG: embed as-is (DCTDecode)

PdfImagePayload? _decodeJpeg(List<int> bytes) {
  var i = 2; // past SOI
  var adobeTransform = -1;
  while (i + 4 <= bytes.length) {
    if (bytes[i] != 0xff) return null;
    var marker = bytes[i + 1];
    // Skip padding 0xff bytes.
    while (marker == 0xff && i + 2 < bytes.length) {
      i++;
      marker = bytes[i + 1];
    }
    if (marker == 0xd9 || marker == 0xda) break; // EOI / SOS
    if (marker >= 0xd0 && marker <= 0xd7) {
      i += 2; // RSTn, no payload
      continue;
    }
    final length = (bytes[i + 2] << 8) | bytes[i + 3];
    if (length < 2 || i + 2 + length > bytes.length) return null;
    final segment = i + 4;
    if (marker == 0xee && length >= 14) {
      // APP14 Adobe: transform byte is the last of the segment.
      if (String.fromCharCodes(bytes.sublist(segment, segment + 5)) ==
          'Adobe') {
        adobeTransform = bytes[i + 2 + length - 1];
      }
    }
    // SOF0/1/2 (baseline/extended/progressive). SOF3 (lossless)
    // and arithmetic-coded frames cannot be DCTDecode-embedded.
    if (marker == 0xc0 || marker == 0xc1 || marker == 0xc2) {
      final precision = bytes[segment];
      final height = (bytes[segment + 1] << 8) | bytes[segment + 2];
      final width = (bytes[segment + 3] << 8) | bytes[segment + 4];
      final components = bytes[segment + 5];
      if (precision != 8 || !_sizeOk(width, height)) return null;
      final (colorSpace, decode) = switch (components) {
        1 => ('DeviceGray', null),
        3 => ('DeviceRGB', null),
        // Adobe CMYK/YCCK samples are stored inverted; the
        // Decode array un-inverts them for PDF viewers.
        4 => (
            'DeviceCMYK',
            adobeTransform >= 0
                ? const [1.0, 0.0, 1.0, 0.0, 1.0, 0.0, 1.0, 0.0]
                : null
          ),
        _ => (null, null),
      };
      if (colorSpace == null) return null;
      return PdfImagePayload(
        width: width,
        height: height,
        colorSpace: colorSpace,
        filter: 'DCTDecode',
        stream: bytes,
        decodeArray: decode,
      );
    }
    i += 2 + length;
  }
  return null;
}

// ---------------------------------------------------------------------------
// PNG: full decode to 8-bit samples

PdfImagePayload? _decodePng(List<int> bytes) {
  var i = 8;
  int? width, height, bitDepth, colorType, interlace;
  List<int>? palette;
  List<int>? transparency;
  final idat = BytesBuilder();
  while (i + 8 <= bytes.length) {
    final length = _u32be(bytes, i);
    final type = String.fromCharCodes(bytes.sublist(i + 4, i + 8));
    final dataStart = i + 8;
    if (length < 0 || dataStart + length > bytes.length) return null;
    final data = bytes.sublist(dataStart, dataStart + length);
    switch (type) {
      case 'IHDR':
        if (length != 13) return null;
        width = _u32be(data, 0);
        height = _u32be(data, 4);
        bitDepth = data[8];
        colorType = data[9];
        interlace = data[12];
        if (data[10] != 0 || data[11] != 0) return null; // compression/filter
      case 'PLTE':
        palette = data;
      case 'tRNS':
        transparency = data;
      case 'IDAT':
        idat.add(data);
      case 'IEND':
        i = bytes.length;
        continue;
    }
    i = dataStart + length + 4; // skip CRC (not verified)
  }
  if (width == null ||
      height == null ||
      bitDepth == null ||
      colorType == null ||
      interlace == null ||
      !_sizeOk(width, height)) {
    return null;
  }
  final channels = switch (colorType) {
    0 => 1, // gray
    2 => 3, // RGB
    3 => 1, // palette index
    4 => 2, // gray + alpha
    6 => 4, // RGBA
    _ => -1,
  };
  if (channels < 0) return null;
  final depthOk = switch (colorType) {
    0 => const [1, 2, 4, 8, 16].contains(bitDepth),
    3 => const [1, 2, 4, 8].contains(bitDepth),
    _ => bitDepth == 8 || bitDepth == 16,
  };
  if (!depthOk || (interlace != 0 && interlace != 1)) return null;
  if (colorType == 3 && (palette == null || palette.length % 3 != 0)) {
    return null;
  }

  final raw = ZLibDecoder().convert(idat.toBytes());
  final isGray = colorType == 0 || colorType == 4;
  final outChannels = isGray ? 1 : 3;
  final samples = Uint8List(width * height * outChannels);
  final alpha = Uint8List(width * height)..fillRange(0, width * height, 255);

  // Pass geometry: one pass, or the seven Adam7 passes.
  const adam7 = [
    (0, 0, 8, 8),
    (4, 0, 8, 8),
    (0, 4, 4, 8),
    (2, 0, 4, 4),
    (0, 2, 2, 4),
    (1, 0, 2, 2),
    (0, 1, 1, 2),
  ];
  final passes = interlace == 1 ? adam7 : const [(0, 0, 1, 1)];
  final bitsPerPixel = channels * bitDepth;
  var offset = 0;
  for (final (xStart, yStart, xStep, yStep) in passes) {
    final passW = width > xStart ? ((width - xStart + xStep - 1) ~/ xStep) : 0;
    final passH =
        height > yStart ? ((height - yStart + yStep - 1) ~/ yStep) : 0;
    if (passW == 0 || passH == 0) continue;
    final rowBytes = (passW * bitsPerPixel + 7) ~/ 8;
    final bpp = (bitsPerPixel + 7) ~/ 8;
    var previous = Uint8List(rowBytes);
    for (var row = 0; row < passH; row++) {
      if (offset + 1 + rowBytes > raw.length) return null;
      final filter = raw[offset];
      final line =
          Uint8List.fromList(raw.sublist(offset + 1, offset + 1 + rowBytes));
      offset += 1 + rowBytes;
      _unfilterPngRow(filter, line, previous, bpp);
      previous = line;
      final y = yStart + row * yStep;
      for (var col = 0; col < passW; col++) {
        final x = xStart + col * xStep;
        final pixel = y * width + x;
        final values = _pngPixelSamples(line, col, channels, bitDepth);
        switch (colorType) {
          case 0: // gray (+ optional tRNS gray value)
            samples[pixel] = _scaleTo8(values[0], bitDepth);
            if (transparency != null &&
                transparency.length >= 2 &&
                values[0] == _u16be(transparency, 0)) {
              alpha[pixel] = 0;
            }
          case 2: // RGB (+ optional tRNS colour)
            for (var c = 0; c < 3; c++) {
              samples[pixel * 3 + c] = _scaleTo8(values[c], bitDepth);
            }
            if (transparency != null &&
                transparency.length >= 6 &&
                values[0] == _u16be(transparency, 0) &&
                values[1] == _u16be(transparency, 2) &&
                values[2] == _u16be(transparency, 4)) {
              alpha[pixel] = 0;
            }
          case 3: // palette index (+ optional tRNS alpha table)
            final index = values[0];
            if (index * 3 + 2 < palette!.length) {
              samples[pixel * 3] = palette[index * 3];
              samples[pixel * 3 + 1] = palette[index * 3 + 1];
              samples[pixel * 3 + 2] = palette[index * 3 + 2];
            }
            if (transparency != null && index < transparency.length) {
              alpha[pixel] = transparency[index];
            }
          case 4: // gray + alpha
            samples[pixel] = _scaleTo8(values[0], bitDepth);
            alpha[pixel] = _scaleTo8(values[1], bitDepth);
          case 6: // RGBA
            for (var c = 0; c < 3; c++) {
              samples[pixel * 3 + c] = _scaleTo8(values[c], bitDepth);
            }
            alpha[pixel] = _scaleTo8(values[3], bitDepth);
        }
      }
    }
  }
  return _samplesPayload(
      width, height, isGray ? 'DeviceGray' : 'DeviceRGB', samples, alpha);
}

int _u32be(List<int> bytes, int offset) =>
    (bytes[offset] << 24) |
    (bytes[offset + 1] << 16) |
    (bytes[offset + 2] << 8) |
    bytes[offset + 3];

int _u16be(List<int> bytes, int offset) =>
    (bytes[offset] << 8) | bytes[offset + 1];

int _scaleTo8(int value, int bitDepth) => switch (bitDepth) {
      1 => value * 255,
      2 => value * 85,
      4 => value * 17,
      8 => value,
      16 => value >> 8,
      _ => value,
    };

/// The channel samples of pixel [col] in an unfiltered PNG row.
List<int> _pngPixelSamples(
    Uint8List line, int col, int channels, int bitDepth) {
  if (bitDepth >= 8) {
    final bytesPerSample = bitDepth ~/ 8;
    final base = col * channels * bytesPerSample;
    return [
      for (var c = 0; c < channels; c++)
        bytesPerSample == 1
            ? line[base + c]
            : (line[base + c * 2] << 8) | line[base + c * 2 + 1],
    ];
  }
  // Sub-byte samples are single-channel (gray/palette), packed
  // most-significant-bit first.
  final bitPos = col * bitDepth;
  final byte = line[bitPos ~/ 8];
  final shift = 8 - bitDepth - (bitPos % 8);
  return [(byte >> shift) & ((1 << bitDepth) - 1)];
}

void _unfilterPngRow(int filter, Uint8List line, Uint8List previous, int bpp) {
  for (var i = 0; i < line.length; i++) {
    final left = i >= bpp ? line[i - bpp] : 0;
    final up = previous[i];
    final upLeft = i >= bpp ? previous[i - bpp] : 0;
    final predictor = switch (filter) {
      0 => 0,
      1 => left,
      2 => up,
      3 => (left + up) >> 1,
      4 => _paeth(left, up, upLeft),
      _ => 0,
    };
    line[i] = (line[i] + predictor) & 0xff;
  }
}

int _paeth(int a, int b, int c) {
  final p = a + b - c;
  final pa = (p - a).abs();
  final pb = (p - b).abs();
  final pc = (p - c).abs();
  if (pa <= pb && pa <= pc) return a;
  if (pb <= pc) return b;
  return c;
}

// ---------------------------------------------------------------------------
// GIF: first frame, LZW

PdfImagePayload? _decodeGif(List<int> bytes) {
  if (bytes.length < 13) return null;
  final width = bytes[6] | (bytes[7] << 8);
  final height = bytes[8] | (bytes[9] << 8);
  if (!_sizeOk(width, height)) return null;
  final packed = bytes[10];
  var i = 13;
  List<int>? globalPalette;
  if (packed & 0x80 != 0) {
    final size = 3 * (1 << ((packed & 0x07) + 1));
    if (i + size > bytes.length) return null;
    globalPalette = bytes.sublist(i, i + size);
    i += size;
  }
  int? transparentIndex;
  while (i < bytes.length) {
    final introducer = bytes[i++];
    if (introducer == 0x3b) break; // trailer
    if (introducer == 0x21) {
      // Extension: label, then data sub-blocks. The graphic
      // control extension (0xf9) carries the transparent index.
      if (i >= bytes.length) return null;
      final label = bytes[i++];
      var firstBlock = true;
      while (i < bytes.length) {
        final blockSize = bytes[i++];
        if (blockSize == 0) break;
        if (i + blockSize > bytes.length) return null;
        if (label == 0xf9 && firstBlock && blockSize >= 4) {
          final gcePacked = bytes[i];
          if (gcePacked & 0x01 != 0) transparentIndex = bytes[i + 3];
        }
        firstBlock = false;
        i += blockSize;
      }
      continue;
    }
    if (introducer != 0x2c) return null;
    // Image descriptor: first frame wins.
    if (i + 9 > bytes.length) return null;
    final left = bytes[i] | (bytes[i + 1] << 8);
    final top = bytes[i + 2] | (bytes[i + 3] << 8);
    final frameW = bytes[i + 4] | (bytes[i + 5] << 8);
    final frameH = bytes[i + 6] | (bytes[i + 7] << 8);
    final framePacked = bytes[i + 8];
    i += 9;
    var palette = globalPalette;
    if (framePacked & 0x80 != 0) {
      final size = 3 * (1 << ((framePacked & 0x07) + 1));
      if (i + size > bytes.length) return null;
      palette = bytes.sublist(i, i + size);
      i += size;
    }
    if (palette == null || frameW <= 0 || frameH <= 0) return null;
    if (i >= bytes.length) return null;
    final minCodeSize = bytes[i++];
    final compressed = BytesBuilder();
    while (i < bytes.length) {
      final blockSize = bytes[i++];
      if (blockSize == 0) break;
      if (i + blockSize > bytes.length) return null;
      compressed.add(bytes.sublist(i, i + blockSize));
      i += blockSize;
    }
    final indices =
        _gifLzwDecode(compressed.toBytes(), minCodeSize, frameW * frameH);
    if (indices == null) return null;
    final interlaced = framePacked & 0x40 != 0;
    // Row order of the stored frame.
    final rowOrder = <int>[
      if (!interlaced)
        for (var y = 0; y < frameH; y++) y
      else ...[
        for (var y = 0; y < frameH; y += 8) y,
        for (var y = 4; y < frameH; y += 8) y,
        for (var y = 2; y < frameH; y += 4) y,
        for (var y = 1; y < frameH; y += 2) y,
      ],
    ];
    final samples = Uint8List(width * height * 3);
    final alpha = Uint8List(width * height); // uncovered = transparent
    for (var storedRow = 0; storedRow < frameH; storedRow++) {
      final y = top + rowOrder[storedRow];
      if (y < 0 || y >= height) continue;
      for (var col = 0; col < frameW; col++) {
        final x = left + col;
        if (x < 0 || x >= width) continue;
        final index = indices[storedRow * frameW + col];
        if (index == transparentIndex) continue;
        if (index * 3 + 2 >= palette.length) continue;
        final pixel = y * width + x;
        samples[pixel * 3] = palette[index * 3];
        samples[pixel * 3 + 1] = palette[index * 3 + 1];
        samples[pixel * 3 + 2] = palette[index * 3 + 2];
        alpha[pixel] = 255;
      }
    }
    return _samplesPayload(width, height, 'DeviceRGB', samples, alpha);
  }
  return null;
}

/// GIF LZW: variable-width codes, LSB-first bit packing.
List<int>? _gifLzwDecode(List<int> data, int minCodeSize, int expected) {
  if (minCodeSize < 2 || minCodeSize > 8) return null;
  final clearCode = 1 << minCodeSize;
  final endCode = clearCode + 1;
  var dictionary = <List<int>>[];
  var codeSize = minCodeSize + 1;
  void reset() {
    dictionary = [
      for (var n = 0; n < clearCode; n++) [n],
      const [], // clear
      const [], // end
    ];
    codeSize = minCodeSize + 1;
  }

  reset();
  final output = <int>[];
  var bitPos = 0;
  int? readCode() {
    final bytePos = bitPos ~/ 8;
    if (bytePos >= data.length) return null;
    var value = 0;
    var bits = 0;
    var pos = bitPos;
    while (bits < codeSize) {
      final byteIndex = pos ~/ 8;
      if (byteIndex >= data.length) return null;
      final take =
          codeSize - bits < 8 - (pos % 8) ? codeSize - bits : 8 - (pos % 8);
      final chunk = (data[byteIndex] >> (pos % 8)) & ((1 << take) - 1);
      value |= chunk << bits;
      bits += take;
      pos += take;
    }
    bitPos = pos;
    return value;
  }

  List<int>? previous;
  while (output.length < expected) {
    final code = readCode();
    if (code == null) break;
    if (code == clearCode) {
      reset();
      previous = null;
      continue;
    }
    if (code == endCode) break;
    final List<int> entry;
    if (code < dictionary.length && dictionary[code].isNotEmpty) {
      entry = dictionary[code];
    } else if (code == dictionary.length && previous != null) {
      entry = [...previous, previous.first];
    } else {
      return null;
    }
    output.addAll(entry);
    if (previous != null && dictionary.length < 4096) {
      dictionary.add([...previous, entry.first]);
      if (dictionary.length == (1 << codeSize) && codeSize < 12) {
        codeSize++;
      }
    }
    previous = entry;
  }
  if (output.length < expected) return null;
  return output.sublist(0, expected);
}
