/// Heading hierarchy inside comment boxes.
///
/// A comment line that starts with `# `, `## ` or `### ` is a
/// heading: the marker is not drawn, the line is drawn bold at
/// [ArCommentLine.scale] times the comment's font size. Every
/// other line is body text at the stored size. `\#` at the start
/// of a line escapes the marker and draws a literal `#`.
///
/// This is display-only markup in the stored comment text, so
/// the `.ard` format does not change: older versions simply
/// show the markers. The Examples use it for their title
/// (`# ...`) and their Goal / Wiring / How it works / Try this
/// sections (`## ...`), with a blank line between sections.
///
/// The Java version implements the same rules in
/// `org.ardestan.gui.visual.CommentBox` (keep the scales and
/// the marker syntax in sync).
library;

/// One display line of a comment box.
class ArCommentLine {
  const ArCommentLine(this.text, this.level);

  /// The text to draw, with any heading marker removed.
  final String text;

  /// 0 = body, 1 = `#` title, 2 = `##` heading, 3 = `###`
  /// sub-heading.
  final int level;

  bool get isHeading => level > 0;

  /// Font-size multiplier over the comment's stored size.
  double get scale => switch (level) {
        1 => 1.7,
        2 => 1.35,
        3 => 1.15,
        _ => 1.0,
      };

  /// Headings are bold; body text is not.
  bool get bold => isHeading;

  /// Effective font size for a comment stored at [baseSize].
  double fontSize(double baseSize) => baseSize * scale;

  @override
  String toString() => 'ArCommentLine(level $level, "$text")';
}

final RegExp _headingMarker = RegExp(r'^(#{1,3})[ \t]+(\S.*)$');

/// Splits [comment] into display lines: CRLF/CR are line
/// breaks, tabs expand to four spaces (as the PDF exporter
/// always did), heading markers are recognised and removed,
/// and a leading `\#` becomes a literal `#`.
List<ArCommentLine> parseCommentLines(String comment) {
  return [
    for (final raw in comment.split(RegExp(r'\r\n|\r|\n')))
      _parseLine(raw.replaceAll('\t', '    ')),
  ];
}

ArCommentLine _parseLine(String line) {
  if (line.startsWith(r'\#')) {
    return ArCommentLine(line.substring(1), 0);
  }
  final match = _headingMarker.firstMatch(line);
  if (match == null) return ArCommentLine(line, 0);
  return ArCommentLine(match.group(2)!.trimRight(), match.group(1)!.length);
}
