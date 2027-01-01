/// Minimal pure-Dart TrueType (`glyf`) outline extraction, used
/// only for non-ASCII glyphs in PDF export (see `pdf.dart`, which
/// turns the outlines returned here into PDF path operators).
///
/// Supports TTF and TTC (first face with a `glyf` table), cmap
/// formats 4, 6 and 12, loca short / long, simple glyphs and
/// composite glyphs (xy offsets, point matching, uniform / xy /
/// 2x2 scale). CFF-flavoured OpenType (`OTTO`) has no `glyf`
/// outlines and is rejected, as are variable-font deltas (`gvar`):
/// a variable font renders at its default instance, which is the
/// outline stored in `glyf`. Every parse failure is reported as
/// "no glyph" so the caller falls back to '?'.
///
/// [FontResolver] also owns font selection: the candidate list is
/// an explicit override path if set, else the `ARDESTAN_PDF_FONT`
/// environment variable, else [FontResolver.systemFontPaths]; an
/// override is authoritative (the only font tried).
library;

import 'dart:io';
import 'dart:typed_data';

import 'errors.dart';

/// One raw glyph point in font units, y up.
class GlyphPoint {
  final double x;
  final double y;
  final bool onCurve;
  const GlyphPoint(this.x, this.y, this.onCurve);
}

/// A glyph outline: raw contours (composite transforms already
/// applied) plus the font's units-per-em for scaling. An empty
/// [contours] list is a genuine blank glyph, distinct from a
/// missing glyph (which the resolver reports as null).
class GlyphOutline {
  final List<List<GlyphPoint>> contours;
  final int unitsPerEm;
  const GlyphOutline(this.contours, this.unitsPerEm);
}

/// Lazily loads candidate font files in order and answers glyph
/// lookups from the first font that has the character. Fonts are
/// only read when an earlier candidate misses a glyph, and parsed
/// fonts (and their glyphs) are cached in the resolver, and
/// [FontResolver.forOverride] caches the resolver itself across
/// exports.
class FontResolver {
  final List<String> _paths;
  final List<TrueTypeFont> _fonts = [];
  int _nextPath = 0;

  FontResolver(this._paths);

  static FontResolver? _cached;
  static String? _cachedKey;

  /// The (cached) resolver for non-ASCII glyph outlines. The
  /// candidate list is [fontPathOverride] if set, else the
  /// `ARDESTAN_PDF_FONT` environment variable if set, else the
  /// platform system fonts; an override is authoritative (the only
  /// font tried). The cache key includes each candidate's size and
  /// mtime so replacing a font file is picked up.
  static FontResolver forOverride(String? fontPathOverride) {
    final override =
        fontPathOverride ?? Platform.environment['ARDESTAN_PDF_FONT'];
    final paths = (override != null && override.isNotEmpty)
        ? [override]
        : systemFontPaths();
    final key = StringBuffer();
    for (final path in paths) {
      key.write(path);
      try {
        final stat = File(path).statSync();
        key.write(':${stat.size}:${stat.modified.millisecondsSinceEpoch}');
      } catch (_) {
        // Allowed silent catch (ERROR-HANDLING.md): a missing
        // candidate font is expected; it is recorded in the
        // cache key and simply skipped later.
        key.write(':missing');
      }
      key.write('\n');
    }
    if (_cached == null || _cachedKey != key.toString()) {
      _cached = FontResolver(paths);
      _cachedKey = key.toString();
    }
    return _cached!;
  }

  /// Candidate system fonts, in search order. Only files that
  /// exist and contain a `glyf` face are used; CFF (`OTTO`) faces
  /// are skipped, and the search continues to the next candidate
  /// when a font lacks a glyph, so e.g. DejaVu does not block a
  /// later CJK font and vice versa.
  static List<String> systemFontPaths() {
    if (Platform.isWindows) {
      return const [
        r'C:\Windows\Fonts\msgothic.ttc',
        r'C:\Windows\Fonts\meiryo.ttc',
        r'C:\Windows\Fonts\YuGothM.ttc',
        r'C:\Windows\Fonts\YuGothR.ttc',
        r'C:\Windows\Fonts\msmincho.ttc',
        r'C:\Windows\Fonts\segoeui.ttf',
        r'C:\Windows\Fonts\arial.ttf',
      ];
    }
    if (Platform.isMacOS) {
      return const [
        '/System/Library/Fonts/ヒラギノ角ゴシック W3.ttc',
        '/System/Library/Fonts/ヒラギノ角ゴシック W6.ttc',
        '/System/Library/Fonts/Hiragino Sans GB.ttc',
        '/System/Library/Fonts/Supplemental/Arial Unicode.ttf',
        '/Library/Fonts/Arial Unicode.ttf',
        '/System/Library/Fonts/AppleSDGothicNeo.ttc',
        '/System/Library/Fonts/SFNS.ttf',
      ];
    }
    // Linux and other Unix.
    return const [
      '/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc',
      '/usr/share/fonts/truetype/noto/NotoSansCJK-Regular.ttc',
      '/usr/share/fonts/truetype/noto-cjk/NotoSansCJK-Regular.ttc',
      '/usr/share/fonts/noto/NotoSansCJK-Regular.ttc',
      '/usr/share/fonts/truetype/noto/NotoSansJP-Regular.ttf',
      '/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf',
      '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',
      '/usr/share/fonts/TTF/DejaVuSans.ttf',
      '/usr/share/fonts/dejavu/DejaVuSans.ttf',
    ];
  }

  GlyphOutline? outlineFor(int rune) {
    for (final font in _fonts) {
      final outline = font.outlineFor(rune);
      if (outline != null) {
        return outline;
      }
    }
    while (_nextPath < _paths.length) {
      final path = _paths[_nextPath++];
      final font = TrueTypeFont.load(path);
      if (font == null) {
        continue;
      }
      _fonts.add(font);
      final outline = font.outlineFor(rune);
      if (outline != null) {
        return outline;
      }
    }
    return null;
  }
}

class _CmapSubtable {
  final int platformId;
  final int encodingId;
  final int format;

  /// Absolute offset of the subtable within the font file.
  final int offset;

  /// Absolute offset just past the subtable. All reads are
  /// bounded by this, not by the whole file: a malformed cmap
  /// used to read in-bounds-but-wrong data from neighbouring
  /// tables and draw a wrong glyph instead of '?' (audit S3).
  final int end;
  const _CmapSubtable(
      this.platformId, this.encodingId, this.format, this.offset, this.end);
}

class TrueTypeFont {
  final ByteData _data;
  final int unitsPerEm;
  final int _numGlyphs;
  final int _indexToLocFormat;
  final int _glyfOffset;
  final int _glyfLength;
  final int _locaOffset;
  final int _locaLength;
  final List<_CmapSubtable> _cmaps;

  final Map<int, int> _glyphIdCache = {};
  final Map<int, List<List<GlyphPoint>>> _contourCache = {};

  TrueTypeFont(
    this._data, {
    required this.unitsPerEm,
    required int numGlyphs,
    required int indexToLocFormat,
    required int glyfOffset,
    required int glyfLength,
    required int locaOffset,
    required int locaLength,
    required List<_CmapSubtable> cmaps,
  })  : _numGlyphs = numGlyphs,
        _indexToLocFormat = indexToLocFormat,
        _glyfOffset = glyfOffset,
        _glyfLength = glyfLength,
        _locaOffset = locaOffset,
        _locaLength = locaLength,
        _cmaps = cmaps;

  /// Loads [path] as a TTF, or as a TTC taking the first face that
  /// has a `glyf` table (CFF/OTTO faces are skipped). Returns null
  /// when the file is missing, unreadable, not TrueType-flavoured,
  /// or malformed in any way the outline code depends on.
  static TrueTypeFont? load(String path) {
    try {
      final file = File(path);
      if (!file.existsSync()) {
        return null;
      }
      final bytes = file.readAsBytesSync();
      if (bytes.length < 12) {
        return null;
      }
      final data = ByteData.sublistView(bytes);
      if (_tagAt(data, 0) == 'ttcf') {
        final numFonts = data.getUint32(8, Endian.big);
        if (numFonts > 64) {
          return null;
        }
        for (var i = 0; i < numFonts; i++) {
          final faceOffset = data.getUint32(12 + 4 * i, Endian.big);
          final font = _parseFace(data, bytes.length, faceOffset);
          if (font != null) {
            return font;
          }
        }
        return null;
      }
      return _parseFace(data, bytes.length, 0);
    } catch (e) {
      // Allowed fallback (ERROR-HANDLING.md): an unusable font
      // candidate is skipped and the next candidate / '?' glyph
      // fallback applies, with a one-time console note.
      _noteFontFailureOnce(path, e);
      return null;
    }
  }

  static bool _fontFailureNoted = false;

  static void _noteFontFailureOnce(String path, Object e) {
    if (_fontFailureNoted) return;
    _fontFailureNoted = true;
    stderr.writeln(
      'warning: ${describeError(e, action: 'Could not use font for PDF glyphs, falling back to another font or ?', path: path)}',
    );
  }

  static String _tagAt(ByteData data, int offset) => String.fromCharCodes([
        data.getUint8(offset),
        data.getUint8(offset + 1),
        data.getUint8(offset + 2),
        data.getUint8(offset + 3),
      ]);

  static TrueTypeFont? _parseFace(ByteData data, int length, int face) {
    try {
      if (face < 0 || face + 12 > length) {
        return null;
      }
      final sfntVersion = data.getUint32(face, Endian.big);
      // 0x00010000 = TrueType, 'true' / 'typ1' = legacy Mac.
      // 'OTTO' (CFF) and anything else: no glyf outlines to take.
      if (sfntVersion != 0x00010000 &&
          sfntVersion != 0x74727565 && // 'true'
          sfntVersion != 0x74797031) {
        // 'typ1'
        return null;
      }
      final numTables = data.getUint16(face + 4, Endian.big);
      if (face + 12 + numTables * 16 > length) {
        return null;
      }
      // Table offsets are absolute from the start of the file,
      // including inside a TTC.
      final tables = <String, (int, int)>{};
      for (var i = 0; i < numTables; i++) {
        final entry = face + 12 + i * 16;
        final tag = _tagAt(data, entry);
        final offset = data.getUint32(entry + 8, Endian.big);
        final tableLength = data.getUint32(entry + 12, Endian.big);
        if (offset > length || tableLength > length - offset) {
          return null;
        }
        tables[tag] = (offset, tableLength);
      }
      final head = tables['head'];
      final maxp = tables['maxp'];
      final cmap = tables['cmap'];
      final loca = tables['loca'];
      final glyf = tables['glyf'];
      if (head == null ||
          maxp == null ||
          cmap == null ||
          loca == null ||
          glyf == null ||
          head.$2 < 54 ||
          maxp.$2 < 6) {
        return null;
      }
      final unitsPerEm = data.getUint16(head.$1 + 18, Endian.big);
      final indexToLocFormat = data.getInt16(head.$1 + 50, Endian.big);
      final numGlyphs = data.getUint16(maxp.$1 + 4, Endian.big);
      if (unitsPerEm == 0 || numGlyphs == 0) {
        return null;
      }
      if (indexToLocFormat != 0 && indexToLocFormat != 1) {
        return null;
      }
      // loca must hold numGlyphs+1 offsets.
      final locaEntrySize = indexToLocFormat == 0 ? 2 : 4;
      if (loca.$2 < (numGlyphs + 1) * locaEntrySize) {
        return null;
      }
      final cmaps = _parseCmaps(data, cmap.$1, cmap.$2);
      if (cmaps.isEmpty) {
        return null;
      }
      return TrueTypeFont(
        data,
        unitsPerEm: unitsPerEm,
        numGlyphs: numGlyphs,
        indexToLocFormat: indexToLocFormat,
        glyfOffset: glyf.$1,
        glyfLength: glyf.$2,
        locaOffset: loca.$1,
        locaLength: loca.$2,
        cmaps: cmaps,
      );
    } catch (_) {
      // Allowed silent catch (ERROR-HANDLING.md): malformed font
      // data means "no glyph"; the caller falls back to '?'.
      // Noted once at font-load time, not per glyph.
      return null;
    }
  }

  static List<_CmapSubtable> _parseCmaps(
      ByteData data, int cmapOffset, int cmapLength) {
    final result = <_CmapSubtable>[];
    if (cmapLength < 4) {
      return result;
    }
    final numTables = data.getUint16(cmapOffset + 2, Endian.big);
    for (var i = 0; i < numTables; i++) {
      final record = cmapOffset + 4 + i * 8;
      if (record + 8 > cmapOffset + cmapLength) {
        break;
      }
      final platformId = data.getUint16(record, Endian.big);
      final encodingId = data.getUint16(record + 2, Endian.big);
      final subOffset = cmapOffset + data.getUint32(record + 4, Endian.big);
      if (subOffset + 2 > cmapOffset + cmapLength) {
        continue;
      }
      final format = data.getUint16(subOffset, Endian.big);
      if (format != 4 && format != 6 && format != 12) continue;
      // Subtable length: uint16 for formats 4/6, uint32 for 12.
      // It must cover the fixed header and stay inside the cmap
      // table; otherwise the subtable is malformed and skipped.
      final cmapEnd = cmapOffset + cmapLength;
      final int subLength;
      if (format == 12) {
        if (subOffset + 16 > cmapEnd) continue;
        subLength = data.getUint32(subOffset + 4, Endian.big);
        if (subLength < 16) continue;
      } else {
        if (subOffset + (format == 4 ? 14 : 10) > cmapEnd) continue;
        subLength = data.getUint16(subOffset + 2, Endian.big);
        if (subLength < (format == 4 ? 14 : 10)) continue;
      }
      if (subOffset + subLength > cmapEnd) continue;
      result.add(_CmapSubtable(
          platformId, encodingId, format, subOffset, subOffset + subLength));
    }
    // Prefer format 12 (full Unicode range), then 4, then 6;
    // within a format prefer Windows (3) / Unicode (0) platforms.
    int formatRank(int format) => format == 12 ? 0 : (format == 4 ? 1 : 2);
    int platformRank(int platform) =>
        platform == 3 ? 0 : (platform == 0 ? 1 : 2);
    result.sort((a, b) {
      final byFormat = formatRank(a.format) - formatRank(b.format);
      if (byFormat != 0) {
        return byFormat;
      }
      return platformRank(a.platformId) - platformRank(b.platformId);
    });
    return result;
  }

  int _u16(int offset) => _data.getUint16(offset, Endian.big);
  int _i16(int offset) => _data.getInt16(offset, Endian.big);
  int _u32(int offset) => _data.getUint32(offset, Endian.big);

  /// Outline for [rune], or null when this font has no glyph for
  /// it (cmap maps it to .notdef, or the glyph fails to parse).
  GlyphOutline? outlineFor(int rune) {
    try {
      final glyphId = _glyphIdFor(rune);
      if (glyphId == 0) {
        return null;
      }
      final contours = _glyphContours(glyphId, 0, <int>{});
      if (contours == null) {
        return null;
      }
      return GlyphOutline(contours, unitsPerEm);
    } catch (_) {
      // Allowed silent catch (ERROR-HANDLING.md): malformed font
      // data means "no glyph"; the caller falls back to '?'.
      // Noted once at font-load time, not per glyph.
      return null;
    }
  }

  int _glyphIdFor(int rune) {
    final cached = _glyphIdCache[rune];
    if (cached != null) {
      return cached;
    }
    var glyphId = 0;
    for (final cmap in _cmaps) {
      final id = switch (cmap.format) {
        4 => _cmapFormat4(cmap, rune),
        6 => _cmapFormat6(cmap, rune),
        12 => _cmapFormat12(cmap, rune),
        _ => 0,
      };
      if (id > 0 && id < _numGlyphs) {
        glyphId = id;
        break;
      }
    }
    _glyphIdCache[rune] = glyphId;
    return glyphId;
  }

  int _cmapFormat4(_CmapSubtable cmap, int rune) {
    final sub = cmap.offset;
    if (rune > 0xffff) {
      return 0;
    }
    final segCount = _u16(sub + 6) ~/ 2;
    if (segCount == 0) {
      return 0;
    }
    // The four segment arrays must fit inside the subtable.
    if (sub + 16 + 8 * segCount > cmap.end) {
      return 0;
    }
    final endCodes = sub + 14;
    final startCodes = endCodes + 2 * segCount + 2; // + reservedPad
    final idDeltas = startCodes + 2 * segCount;
    final idRangeOffsets = idDeltas + 2 * segCount;
    // Binary search: first segment whose endCode >= rune.
    var lo = 0;
    var hi = segCount - 1;
    var seg = -1;
    while (lo <= hi) {
      final mid = (lo + hi) ~/ 2;
      if (_u16(endCodes + 2 * mid) >= rune) {
        seg = mid;
        hi = mid - 1;
      } else {
        lo = mid + 1;
      }
    }
    if (seg < 0) {
      return 0;
    }
    final startCode = _u16(startCodes + 2 * seg);
    if (rune < startCode) {
      return 0;
    }
    final idDelta = _i16(idDeltas + 2 * seg);
    final idRangeOffset = _u16(idRangeOffsets + 2 * seg);
    if (idRangeOffset == 0) {
      return (rune + idDelta) & 0xffff;
    }
    final glyphIndexAddress =
        idRangeOffsets + 2 * seg + idRangeOffset + 2 * (rune - startCode);
    if (glyphIndexAddress < sub || glyphIndexAddress + 2 > cmap.end) {
      return 0;
    }
    final glyphId = _u16(glyphIndexAddress);
    if (glyphId == 0) {
      return 0;
    }
    return (glyphId + idDelta) & 0xffff;
  }

  int _cmapFormat6(_CmapSubtable cmap, int rune) {
    final sub = cmap.offset;
    final firstCode = _u16(sub + 6);
    final entryCount = _u16(sub + 8);
    if (rune < firstCode || rune >= firstCode + entryCount) {
      return 0;
    }
    final address = sub + 10 + 2 * (rune - firstCode);
    if (address + 2 > cmap.end) {
      return 0;
    }
    return _u16(address);
  }

  int _cmapFormat12(_CmapSubtable cmap, int rune) {
    final sub = cmap.offset;
    final numGroups = _u32(sub + 12);
    if (sub + 16 + numGroups * 12 > cmap.end) {
      return 0;
    }
    var lo = 0;
    var hi = numGroups - 1;
    while (lo <= hi) {
      final mid = (lo + hi) ~/ 2;
      final group = sub + 16 + mid * 12;
      final startChar = _u32(group);
      final endChar = _u32(group + 4);
      if (rune < startChar) {
        hi = mid - 1;
      } else if (rune > endChar) {
        lo = mid + 1;
      } else {
        return _u32(group + 8) + (rune - startChar);
      }
    }
    return 0;
  }

  int _locaOffsetOf(int glyphId) {
    final entrySize = _indexToLocFormat == 0 ? 2 : 4;
    if (glyphId < 0 ||
        _locaOffset + entrySize * (glyphId + 1) > _locaOffset + _locaLength) {
      throw const FormatException('loca offset out of bounds');
    }
    if (_indexToLocFormat == 0) {
      return _u16(_locaOffset + 2 * glyphId) * 2;
    }
    return _u32(_locaOffset + 4 * glyphId);
  }

  /// Raw contours of glyph [glyphId] with composite transforms
  /// applied, [] for a blank glyph, or null on any parse problem
  /// (including composite cycles and excessive nesting).
  List<List<GlyphPoint>>? _glyphContours(
      int glyphId, int depth, Set<int> stack) {
    final cached = _contourCache[glyphId];
    if (cached != null) {
      return cached;
    }
    if (depth > 10 || glyphId < 0 || glyphId >= _numGlyphs) {
      return null;
    }
    if (!stack.add(glyphId)) {
      return null; // composite cycle
    }
    try {
      final start = _locaOffsetOf(glyphId);
      final end = _locaOffsetOf(glyphId + 1);
      if (end < start || end > _glyfLength) {
        return null;
      }
      if (start == end) {
        const blank = <List<GlyphPoint>>[];
        _contourCache[glyphId] = blank;
        return blank;
      }
      final glyph = _glyfOffset + start;
      final glyphEnd = _glyfOffset + end;
      if (glyph + 10 > glyphEnd) {
        return null;
      }
      final numberOfContours = _i16(glyph);
      final contours = numberOfContours >= 0
          ? _simpleContours(glyph, glyphEnd, numberOfContours)
          : _compositeContours(glyph, glyphEnd, depth, stack);
      if (contours != null) {
        _contourCache[glyphId] = contours;
      }
      return contours;
    } catch (_) {
      // Allowed silent catch (ERROR-HANDLING.md): malformed font
      // data means "no glyph"; the caller falls back to '?'.
      // Noted once at font-load time, not per glyph.
      return null;
    } finally {
      stack.remove(glyphId);
    }
  }

  List<List<GlyphPoint>>? _simpleContours(
      int glyph, int glyphEnd, int numberOfContours) {
    // Every read stays inside this glyph's loca span; a
    // malformed glyph fails as "no glyph" ('?' fallback) instead
    // of reading neighbouring glyphs' data (audit S3).
    void ensure(int pos, int count) {
      if (pos < glyph || pos + count > glyphEnd) {
        throw const FormatException('glyph data out of bounds');
      }
    }

    if (numberOfContours == 0) {
      return const [];
    }
    ensure(glyph + 10, 2 * numberOfContours + 2);
    final endPts = [
      for (var i = 0; i < numberOfContours; i++) _u16(glyph + 10 + 2 * i),
    ];
    // Contour end points must strictly increase.
    for (var i = 1; i < endPts.length; i++) {
      if (endPts[i] <= endPts[i - 1]) return null;
    }
    final totalPoints = endPts.last + 1;
    var pos = glyph + 10 + 2 * numberOfContours;
    final instructionLength = _u16(pos);
    pos += 2 + instructionLength;
    ensure(pos, 0);

    final flags = <int>[];
    while (flags.length < totalPoints) {
      ensure(pos, 1);
      final flag = _data.getUint8(pos++);
      flags.add(flag);
      if (flag & 0x08 != 0) {
        // REPEAT_FLAG
        ensure(pos, 1);
        final repeat = _data.getUint8(pos++);
        for (var i = 0; i < repeat; i++) {
          flags.add(flag);
        }
      }
    }
    if (flags.length != totalPoints) {
      return null;
    }

    // X coordinates: deltas, short-vector / same-or-positive bits.
    final xs = List<double>.filled(totalPoints, 0);
    var x = 0;
    for (var i = 0; i < totalPoints; i++) {
      final flag = flags[i];
      if (flag & 0x02 != 0) {
        // X_SHORT_VECTOR
        ensure(pos, 1);
        final delta = _data.getUint8(pos++);
        x += flag & 0x10 != 0 ? delta : -delta;
      } else if (flag & 0x10 == 0) {
        ensure(pos, 2);
        x += _i16(pos);
        pos += 2;
      }
      xs[i] = x.toDouble();
    }
    final ys = List<double>.filled(totalPoints, 0);
    var y = 0;
    for (var i = 0; i < totalPoints; i++) {
      final flag = flags[i];
      if (flag & 0x04 != 0) {
        // Y_SHORT_VECTOR
        ensure(pos, 1);
        final delta = _data.getUint8(pos++);
        y += flag & 0x20 != 0 ? delta : -delta;
      } else if (flag & 0x20 == 0) {
        ensure(pos, 2);
        y += _i16(pos);
        pos += 2;
      }
      ys[i] = y.toDouble();
    }

    final contours = <List<GlyphPoint>>[];
    var first = 0;
    for (final endPt in endPts) {
      contours.add([
        for (var i = first; i <= endPt; i++)
          GlyphPoint(xs[i], ys[i], flags[i] & 0x01 != 0),
      ]);
      first = endPt + 1;
    }
    return contours;
  }

  List<List<GlyphPoint>>? _compositeContours(
      int glyph, int glyphEnd, int depth, Set<int> stack) {
    void ensure(int pos, int count) {
      if (pos < glyph || pos + count > glyphEnd) {
        throw const FormatException('glyph data out of bounds');
      }
    }

    var pos = glyph + 10;
    final contours = <List<GlyphPoint>>[];
    // Transformed points of the components so far, in order, for
    // point matching. Phantom points are not modelled, so a
    // component matched against a phantom point index fails the
    // glyph (caller falls back to '?'); xy-offset composites,
    // which CJK fonts overwhelmingly use, are unaffected.
    final placedPoints = <GlyphPoint>[];

    for (var component = 0; component < 64; component++) {
      ensure(pos, 4);
      final flags = _u16(pos);
      final componentGlyphId = _u16(pos + 2);
      pos += 4;
      final int arg1;
      final int arg2;
      ensure(pos, flags & 0x0001 != 0 ? 4 : 2);
      if (flags & 0x0001 != 0) {
        // ARG_1_AND_2_ARE_WORDS
        if (flags & 0x0002 != 0) {
          arg1 = _i16(pos);
          arg2 = _i16(pos + 2);
        } else {
          arg1 = _u16(pos);
          arg2 = _u16(pos + 2);
        }
        pos += 4;
      } else {
        if (flags & 0x0002 != 0) {
          arg1 = _data.getInt8(pos);
          arg2 = _data.getInt8(pos + 1);
        } else {
          arg1 = _data.getUint8(pos);
          arg2 = _data.getUint8(pos + 1);
        }
        pos += 2;
      }

      var xScale = 1.0;
      var scale01 = 0.0;
      var scale10 = 0.0;
      var yScale = 1.0;
      double f2dot14() {
        ensure(pos, 2);
        final value = _i16(pos) / 16384.0;
        pos += 2;
        return value;
      }

      if (flags & 0x0008 != 0) {
        // WE_HAVE_A_SCALE
        xScale = yScale = f2dot14();
      } else if (flags & 0x0040 != 0) {
        // WE_HAVE_AN_X_AND_Y_SCALE
        xScale = f2dot14();
        yScale = f2dot14();
      } else if (flags & 0x0080 != 0) {
        // WE_HAVE_A_TWO_BY_TWO
        xScale = f2dot14();
        scale01 = f2dot14();
        scale10 = f2dot14();
        yScale = f2dot14();
      }

      final componentContours =
          _glyphContours(componentGlyphId, depth + 1, stack);
      if (componentContours == null) {
        return null;
      }
      (double, double) transform(GlyphPoint p) => (
            xScale * p.x + scale01 * p.y,
            scale10 * p.x + yScale * p.y,
          );

      final double dx;
      final double dy;
      if (flags & 0x0002 != 0) {
        // ARGS_ARE_XY_VALUES
        if (flags & 0x0800 != 0) {
          // SCALED_COMPONENT_OFFSET: offset goes through the
          // component transform. (Unscaled is the default taken
          // here when neither scaled nor unscaled flag is set.)
          dx = xScale * arg1 + scale01 * arg2;
          dy = scale10 * arg1 + yScale * arg2;
        } else {
          dx = arg1.toDouble();
          dy = arg2.toDouble();
        }
      } else {
        // Point matching: align component point arg2 onto the
        // already-placed point arg1.
        final componentPoints = [
          for (final contour in componentContours) ...contour,
        ];
        if (arg1 < 0 ||
            arg1 >= placedPoints.length ||
            arg2 < 0 ||
            arg2 >= componentPoints.length) {
          return null;
        }
        final anchor = transform(componentPoints[arg2]);
        dx = placedPoints[arg1].x - anchor.$1;
        dy = placedPoints[arg1].y - anchor.$2;
      }

      for (final contour in componentContours) {
        final placed = [
          for (final p in contour)
            () {
              final t = transform(p);
              return GlyphPoint(t.$1 + dx, t.$2 + dy, p.onCurve);
            }(),
        ];
        contours.add(placed);
        placedPoints.addAll(placed);
      }

      if (flags & 0x0020 == 0) {
        // No MORE_COMPONENTS.
        return contours;
      }
    }
    return null; // implausibly many components
  }
}
