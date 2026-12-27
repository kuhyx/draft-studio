part of 'working_copy.dart';

/// What one save carries.
@immutable
class DraftPatch {
  const new _(
    this._base,
    this.body,
    this._to,
    this._subject,
    this._lang,
    this._revived,
    this._dropped,
  );

  final DraftState _base;
  final String _to;
  final String _subject;
  final String _lang;
  final List<Proposal> _revived;
  final Set<int> _dropped;

  /// The text it brings.
  final Tinted body;

  /// The body of a save.
  Json toJson() => {
    'base': _base.version,
    'text': body.text,
    'claude': _pairs(body.claude),
    if (_to != _base.to) ...{'to': _to, 'toAuthor': 'you'},
    if (_subject != _base.subject) ...{
      'subject': _subject,
      'subjectAuthor': 'you',
    },
    if (_lang != _base.lang) 'lang': _lang,
    if (_revived.isNotEmpty) 'revive': _revived,
    if (_dropped.isNotEmpty) 'drop': [..._dropped],
  };
}

List<List<int>> _pairs(List<Range> ranges) => [
  for (final (from, to) in ranges) [from, to],
];
