/// The bare address of a `To` entry, as Python's `email.utils.parseaddr`
/// finds it, so both servers write to the same people.
library;

/// The address in [entry], or '' when it holds none, several or a broken one.
String addressOf(String entry) {
  if (!_balanced(entry)) return '';
  final found = _Parser(entry).list();
  if (found.length != 1 || found.first.contains('[')) return '';
  return found.first;
}

/// Each character with its index; an escaped one comes with its backslash.
Iterable<(int, String)> _escaped(String text) sync* {
  var escape = false;
  for (var i = 0; i < text.length; i++) {
    if (escape) {
      yield (i, '\\${text[i]}');
      escape = false;
    } else if (text[i] == r'\') {
      escape = true;
    } else {
      yield (i, text[i]);
    }
  }
  if (escape) yield (text.length - 1, r'\');
}

/// Whether the parentheses outside quoted names pair up.
bool _balanced(String entry) {
  final bare = StringBuffer();
  var start = 0;
  int? open;
  for (final (pos, char) in _escaped(entry)) {
    if (char != '"') continue;
    if (open == null) {
      open = pos;
    } else {
      bare.write(entry.substring(start, open));
      start = pos + 1;
      open = null;
    }
  }
  bare.write(entry.substring(start));
  var depth = 0;
  for (final (_, char) in _escaped(bare.toString())) {
    if (char == '(') depth++;
    if (char == ')' && --depth < 0) return false;
  }
  return depth == 0;
}

const _blank = ' \t';
const _space = ' \t\r\n';
const _atomEnds = '()<>@,:;."[] \t\r\n';
// A phrase may hold dots.
const _phraseEnds = '()<>@,:;"[] \t\r\n';

/// A port of `email._parseaddr.AddrlistClass` that keeps only the addresses.
class _Parser {
  new(this._text);

  final String _text;
  int _pos = 0;

  bool get _more => _pos < _text.length;

  bool _at(String chars) => _more && chars.contains(_text[_pos]);

  List<String> list() {
    final result = <String>[];
    while (_more) {
      final found = _address();
      result.addAll(found.isEmpty ? const [''] : found);
    }
    return result;
  }

  /// Skips blanks and comments and returns the spaces and tabs passed.
  String _next() {
    final blanks = StringBuffer();
    while (_more) {
      if (_at(_space)) {
        if (_at(_blank)) blanks.write(_text[_pos]);
        _pos++;
      } else if (_text[_pos] == '(') {
        _comment();
      } else {
        break;
      }
    }
    return blanks.toString();
  }

  List<String> _address() {
    _next();
    final start = _pos;
    final phrase = _phrase();
    _next();
    var result = <String>[];
    if (!_more) {
      if (phrase.isNotEmpty) result = [phrase.first];
    } else if (_at('.@')) {
      _pos = start;
      result = [_addrSpec()];
    } else if (_text[_pos] == ':') {
      _pos++;
      while (_more) {
        _next();
        if (_at(';')) {
          _pos++;
          break;
        }
        result.addAll(_address());
      }
    } else if (_text[_pos] == '<') {
      result = [_routeAddr()];
    } else if (phrase.isNotEmpty) {
      result = [phrase.first];
    } else if (_at(_atomEnds)) {
      _pos++;
    }
    _next();
    if (_at(',')) _pos++;
    return result;
  }

  String _routeAddr() {
    var route = false;
    _pos++;
    _next();
    var address = '';
    while (_more) {
      if (route) {
        _domain();
        route = false;
      } else if (_text[_pos] == '>') {
        _pos++;
        break;
      } else if (_text[_pos] == '@') {
        _pos++;
        route = true;
      } else if (_text[_pos] == ':') {
        _pos++;
      } else {
        address = _addrSpec();
        _pos++;
        break;
      }
      _next();
    }
    return address;
  }

  String _addrSpec() {
    final parts = <String>[];
    void dropBlank() {
      if (parts.isNotEmpty && parts.last.trim().isEmpty) parts.removeLast();
    }

    _next();
    while (_more) {
      var keepBlanks = true;
      if (_text[_pos] == '.') {
        dropBlank();
        parts.add('.');
        _pos++;
        keepBlanks = false;
      } else if (_text[_pos] == '"') {
        final quoted = _delimited('"\r', comments: false);
        parts.add('"${quoted.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"');
      } else if (_at(_atomEnds)) {
        dropBlank();
        break;
      } else {
        parts.add(_atom(_atomEnds));
      }
      final blanks = _next();
      if (keepBlanks && blanks.isNotEmpty) parts.add(blanks);
    }
    if (!_at('@')) return parts.join();
    _pos++;
    _next();
    final domain = _domain();
    return domain.isEmpty ? '' : '${parts.join()}@$domain';
  }

  String _domain() {
    final parts = StringBuffer();
    while (_more) {
      if (_at(_blank)) {
        _pos++;
      } else if (_text[_pos] == '(') {
        _comment();
      } else if (_text[_pos] == '[') {
        parts.write('[${_delimited(']\r', comments: false)}]');
      } else if (_text[_pos] == '.') {
        _pos++;
        parts.write('.');
      } else if (_text[_pos] == '@') {
        return '';
      } else if (_at(_atomEnds)) {
        break;
      } else {
        parts.write(_atom(_atomEnds));
      }
    }
    return parts.toString();
  }

  /// The text after the opening character up to one of [ends].
  String _delimited(String ends, {required bool comments}) {
    final out = StringBuffer();
    var quote = false;
    _pos++;
    while (_more) {
      if (quote) {
        out.write(_text[_pos]);
        quote = false;
      } else if (_at(ends)) {
        _pos++;
        break;
      } else if (comments && _text[_pos] == '(') {
        out.write(_comment());
        continue;
      } else if (_text[_pos] == r'\') {
        quote = true;
      } else {
        out.write(_text[_pos]);
      }
      _pos++;
    }
    return out.toString();
  }

  String _comment() => _delimited(')\r', comments: true);

  String _atom(String ends) {
    final start = _pos;
    while (_more && !_at(ends)) {
      _pos++;
    }
    return _text.substring(start, _pos);
  }

  List<String> _phrase() {
    final words = <String>[];
    while (_more) {
      if (_at(_space)) {
        _pos++;
      } else if (_text[_pos] == '"') {
        words.add(_delimited('"\r', comments: false));
      } else if (_text[_pos] == '(') {
        _comment();
      } else if (_at(_phraseEnds)) {
        break;
      } else {
        words.add(_atom(_phraseEnds));
      }
    }
    return words;
  }
}
