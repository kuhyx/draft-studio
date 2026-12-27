import 'dart:async';
import 'dart:convert';

import 'package:draft_studio/src/draft_api.dart';
import 'package:draft_studio/src/edits.dart';
import 'package:draft_studio/src/models.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:relay_http_flutter/relay_http_flutter.dart';

/// Draft Studio's server for one draft, with the rules of the Python one.
class FakeServer {
  int version = -1;
  String text = '';
  List<Range> claude = [];
  String to = '';
  String subject = '';
  bool approved = false;
  String phase = 'editing';
  String lang = '';
  String brief = '';
  List<Json> intake = [];

  /// The pictures by name.
  Map<String, List<int>> assets = {};

  /// What waits for the owner, what came since, and what he decided.
  List<Json> held = [];
  List<Json> released = [];
  final List<(String, Json)> decided = [];
  final List<Object?> logins = [];
  void Function() onRetry = () {};

  /// The list, and what Claude does with a brief or with answers.
  List<Json> drafts = [];
  Json Function(FakeServer server) start = (server) {
    server.phase = 'editing';
    server.write('First text.', claude: [(0, 11)]);
    return {'text': server.text, 'state': server.state};
  };
  List<Json> proposals = [];
  Map<int, String> gone = {};
  List<Json> asks = [];
  List<Json> history = [];
  int _seq = 1;

  /// Every path that was asked for, without `/api/`.
  final List<String> calls = [];

  /// Every save as it came in.
  final List<Json> saves = [];

  /// Runs before a call; may throw or answer in its place.
  FutureOr<http.Response?> Function(String path, Json body)? before;

  /// Runs after a call took effect; may throw: the answer got lost.
  FutureOr<void> Function(String path)? after;

  /// What Claude writes for a span.
  String Function(Json request) rewrite = (_) => '';

  http.Client get client => MockClient((request) async {
    final path = request.url.path.replaceFirst('/api/', '');
    calls.add(path);
    final body = request.body.isEmpty
        ? <String, Object?>{}
        : jsonDecode(request.body) as Json;
    final instead = await before?.call(path, body);
    if (instead != null) return instead;
    final answer = path.contains('/assets/')
        ? _asset(path)
        : path.startsWith('captures/')
        ? _capture(path, body)
        : path.contains('/proposals/')
        ? _resolve(path, body)
        : _answer(path.split('/').last, body);
    await after?.call(path);
    return answer;
  });

  DraftApi get api => DraftApi(client);

  Json get state => {
    'meta': {
      'id': 'd1',
      'version': version,
      'to': to,
      'subject': subject,
      'lang': lang,
      'phase': phase,
      'brief': brief,
      'intake': intake,
      'asks': asks,
      'by': ?by,
    },
    'text': text,
    'claude': [
      for (final (from, to) in claude) [from, to],
    ],
    'approved': approved,
    'proposals': proposals,
    'gone': {for (final e in gone.entries) '${e.key}': e.value},
  };

  http.Response _asset(String path) => switch (assets[path.split('/').last]) {
    null => reply({'error': 'not-found'}, 404),
    final bytes => http.Response.bytes(bytes, 200),
  };

  /// Accepts or rejects a part of one proposal; the rest goes on waiting.
  http.Response _resolve(String path, Json body) {
    final [..., id, action] = path.split('/');
    final one = proposals.firstWhere((p) => '${p['id']}' == id);
    if (one['rev'] != body['rev']) {
      return reply({'error': 'stale', 'state': state}, 409);
    }
    final next = {...one, 'rev': (one['rev']! as int) + 1};
    proposals = [...proposals]..remove(one);
    if (action == 'reject') {
      proposals.add({...next, 'replacement': body['replacement']});
    } else {
      final (from, to) = (one['from']! as int, one['to']! as int);
      final words = body['text']! as String;
      write(text.replaceRange(from, to, words));
      proposals.add({...next, 'to': from + words.length});
    }
    return reply(state);
  }

  http.Response _capture(String path, Json body) {
    if (path.endsWith('/shot')) return _asset('shot');
    decided.add((path, body));
    held = [];
    return reply({'asset': 'x.png'});
  }

  http.Response _held(Json body) {
    if (body['retry'] != null) onRetry();
    if (body['collect'] case final List<Object?> ids) {
      held.removeWhere((one) => ids.contains(one['id']));
      released.removeWhere((one) => ids.contains(one['id']));
      return reply({'collected': ids.length});
    }
    return reply({'held': held, 'released': released});
  }

  /// Who on the phone wrote the first text.
  String? by;

  /// What the phone brought, by its job.
  final Set<String> landed = {};

  /// What the route for the phone answers; a test can change it.
  String phoneOutcome = 'ok';

  http.Response _phone(Json body) {
    final job = body['job']! as String;
    if (landed.contains(job)) {
      return reply({'outcome': 'known', 'proposal': null, 'state': state});
    }
    int? number;
    switch (body['kind']! as String) {
      case 'ask':
        asks.add({
          'span': (body['text']! as String).substring(
            body['from']! as int,
            body['to']! as int,
          ),
          'question': body['question'],
          'answer': body['answer'],
          'by': body['by'],
        });
      case 'proposal':
        number = _seq++;
        final revised = body['revises']! as List<Object?>;
        proposals
          ..removeWhere((proposal) => revised.contains(proposal['id']))
          ..add({
            'id': number,
            'rev': 1,
            'from': body['from'],
            'to': body['to'],
            'replacement': body['replacement'],
            'by': body['by'],
          });
      case 'start':
        brief = body['brief']! as String;
        intake = [...(body['intake']! as List<Object?>).cast<Json>()];
        final first = body['text']! as String;
        if (text.isNotEmpty) {
          number = _seq++;
          proposals.add({
            'id': number,
            'rev': 1,
            'from': 0,
            'to': text.length,
            'replacement': first,
            'by': body['by'],
          });
        } else if (first.isEmpty) {
          phase = 'intake';
          lang = body['lang']! as String;
          version++;
        } else {
          phase = 'editing';
          lang = body['lang']! as String;
          subject = body['subject']! as String;
          text = first;
          claude = [(0, first.length)];
          by = body['by']! as String;
          version++;
        }
    }
    landed.add(job);
    return reply({'outcome': phoneOutcome, 'proposal': number, 'state': state});
  }

  http.Response _answer(String action, Json body) {
    switch (action) {
      case 'held':
        return _held(body);
      case 'login':
        logins.add(body['origin']);
        return reply({'started': true}, 202);
      case 'assets':
        final name = 'new-${body['name']}';
        assets[name] = base64Decode(body['data']! as String);
        return reply({'name': name});
      case 'drafts':
        if (body.isEmpty) return reply({'drafts': drafts});
        drafts.insert(0, item(kind: body['kind']! as String));
        return reply(drafts.first);
      case 'delete':
        drafts.removeAt(0);
        return reply({'ok': true});
      case 'phone':
        return _phone(body);
      case 'brief':
        brief = body['brief']! as String;
        return reply(start(this));
      case 'intake':
        final answers = [...body['answers']! as List<Object?>];
        for (final question in intake) {
          question['a'] ??= answers.removeAt(0);
        }
        return reply(start(this));
      case 'open' when body['id'] != null:
        if (version < 0) version = 0;
      case 'open':
        if (version < 0) {
          to = body['to']! as String;
          subject = body['subject']! as String;
          final first = body['text']! as String;
          write(first, claude: normalize([(0, first.length)]));
        }
      case 'save':
        if (body['base'] != version) {
          return reply({'error': 'stale', 'state': state}, 409);
        }
        saves.add(body);
        to = body['to'] as String? ?? to;
        subject = body['subject'] as String? ?? subject;
        lang = body['lang'] as String? ?? lang;
        write(
          body['text']! as String,
          claude: readRanges(body['claude']! as List<Object?>),
        );
        _revive((body['revive'] ?? const <Object?>[]) as List<Object?>);
        for (final id in (body['drop'] ?? const <Object?>[]) as List<Object?>) {
          proposals.removeWhere((p) => p['id'] == id);
          gone[id! as int] = 'rejected';
        }
      case 'history':
        return reply({'versions': history});
      case 'ask':
        asks.add({
          'span': (body['text']! as String).substring(
            body['from']! as int,
            body['to']! as int,
          ),
          'question': body['question'],
          'answer': 'Because.',
        });
        return reply(asks.last);
      case 'propose':
        return reply(_propose(body));
      case 'approve':
        if (body['text'] != text) return reply({'error': 'stale'}, 409);
        approved = true;
      case 'unapprove':
        approved = false;
      case 'gmail':
        if (!approved) return reply({'error': 'not-approved'}, 409);
        return reply({'id': 'g1'});
    }
    return reply({
      ...state,
      if (action == 'open')
        'holds': [for (final one in held.followedBy(released)) one['id']],
    });
  }

  /// Another device writes [now].
  void write(String now, {List<Range>? claude}) {
    final splices = diffChars(text, now);
    this.claude = claude ?? carryRanges(this.claude, splices);
    final left = <Json>[];
    for (final p in proposals) {
      final span = carrySpan((p['from']! as int, p['to']! as int), splices);
      if (span == null) {
        gone[p['id']! as int] = 'stale';
      } else {
        left.add({...p, 'from': span.$1, 'to': span.$2});
      }
    }
    proposals = left;
    approved = approved && now == text;
    text = now;
    version++;
    history.add({
      'v': version,
      'ts': 1798000000 + version * 60,
      'type': 'save',
      'text': text,
      'claude': state['claude'],
    });
  }

  /// Claude proposes [replacement] for [from] to [to].
  int propose(int from, int to, String replacement, {int? id, int rev = 1}) {
    final own = id ?? _seq++;
    proposals
      ..add({
        'id': own,
        'rev': rev,
        'from': from,
        'to': to,
        'replacement': replacement,
      })
      ..sort((a, b) => (a['from']! as int).compareTo(b['from']! as int));
    return own;
  }

  Json _propose(Json body) {
    final asked = body['text']! as String;
    final span = carrySpan((
      body['from']! as int,
      body['to']! as int,
    ), diffChars(asked, text));
    if (span == null) return {'outcome': 'stale', 'proposal': null};
    final revises = (body['revises']! as List<Object?>).cast<int>();
    final had = {for (final p in proposals) p['id']};
    if (!had.containsAll(revises)) return {'outcome': 'gone', 'proposal': null};
    proposals.removeWhere((p) => revises.contains(p['id']));
    final words = rewrite(body);
    if (words == text.substring(span.$1, span.$2)) {
      return {'outcome': 'ok', 'proposal': null};
    }
    final id = propose(
      span.$1,
      span.$2,
      words,
      id: revises.firstOrNull,
      rev: revises.isEmpty ? 1 : 2,
    );
    return {'outcome': 'ok', 'proposal': id};
  }

  void _revive(List<Object?> items) {
    for (final item in items.cast<Json>()) {
      final id = item['id']! as int;
      if (gone[id] != 'stale' && gone[id] != 'rejected') continue;
      gone.remove(id);
      propose(
        item['from']! as int,
        item['to']! as int,
        item['replacement']! as String,
        id: id,
        rev: (item['rev']! as int) + 1,
      );
    }
  }
}

/// A line of the list.
Json item({
  String id = 'd1',
  String kind = 'mail',
  String subject = '',
  String brief = '',
  String? preview,
  String? key,
}) => {
  'id': id,
  'kind': kind,
  'subject': subject,
  'brief': brief,
  'updated': 1798000000.25,
  'preview': ?preview,
  'key': ?key,
};

http.Response reply(Object? json, [int status = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(json)), status);

/// The PC did not answer.
final off = PcException('off');

/// The answer got lost on the way.
final lost = PcException('lost', mayHaveRun: true);
