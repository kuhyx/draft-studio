/// The stretches of HTML in a Markdown text, comments among them: how they
/// begin, and which line ends them.
library;

/// An empty line ends the HTML.
final blankLine = RegExp(r'^[ \t]*$');

const _blockTags =
    'address|article|aside|base|basefont|blockquote|body|caption|center|col|'
    'colgroup|dd|details|dialog|dir|div|dl|dt|fieldset|figcaption|figure|'
    'footer|form|frame|frameset|h1|h2|h3|h4|h5|h6|head|header|hr|html|iframe|'
    'legend|li|link|main|menu|menuitem|nav|noframes|ol|optgroup|option|p|'
    'param|section|source|summary|table|tbody|td|tfoot|th|thead|title|tr|'
    'track|ul';
const _attribute =
    r'''\s+[a-z:_][\w-.]*(?:\s*=\s*(?:[^\s"'=<>`]+|'[^']*'|"[^"]*"))?''';

RegExp _any(String source) => RegExp(source, caseSensitive: false);

final List<(RegExp, RegExp)> _kinds = [
  (
    _any(r'<(?:script|pre|style|textarea)(?:\s|>|$)'),
    _any('</(?:script|pre|style|textarea)>'),
  ),
  (RegExp('<!--'), RegExp('-->')),
  (RegExp(r'<\?'), RegExp(r'\?>')),
  (RegExp('<![A-Z]'), RegExp('>')),
  (RegExp(r'<!\[CDATA\['), RegExp(r'\]\]>')),
  (
    _any(
      '</?(?:$_blockTags)'
      r'(?:\s|/?>|$)',
    ),
    blankLine,
  ),
  (
    _any(
      r'(?:</[a-z][\w-]*\s*>|<[a-z][\w-]*(?:'
      '$_attribute'
      r')*\s*>)\s*$',
    ),
    blankLine,
  ),
];

/// What the last line of the HTML that begins at [pos] of [line] looks like;
/// null when none begins there. A tag of any name cannot follow a line of
/// plain words, so [isBehindWords] leaves it out.
RegExp? htmlEnd(String line, int pos, {bool isBehindWords = false}) {
  for (final (start, end) in _kinds.take(
    _kinds.length - (isBehindWords ? 1 : 0),
  )) {
    if (start.matchAsPrefix(line, pos) != null) return end;
  }
  return null;
}
