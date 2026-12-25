/// Live Gmail check through the real server route, one step per call (each
/// under a minute).
///
/// Start a scratch server first: scratch data dir, fake Claude, real Gmail
/// connector (from `server/`):
///
///     dart compile exe bin/draft_studio.dart -o /tmp/ds-live
///     systemd-run --user --collect --unit ds-live-gmail \
///       --setenv DRAFT_STUDIO_DATA=$HOME/data/claude-scratch/ds-live/data \
///       --setenv DRAFT_STUDIO_CLAUDE=fake --setenv DRAFT_STUDIO_GMAIL=cli \
///       /tmp/ds-live --port 18796
///
/// Then:
/// ```sh
/// dart run tool/gmail_live_check.dart setup --to <your own address>
/// dart run tool/gmail_live_check.dart press <id>
/// dart run tool/gmail_live_check.dart refused <id>
/// ```
///
/// `setup` makes an approved mail with one inline PNG; `press` is the Gmail
/// button and prints `{"id", "created"}`; `refused` edits the text, and the
/// press must then be refused (409). The mail goes only to the address you name
/// (yours: the connector attaches files only to a mail with a recipient) and is
/// never sent. Check the Gmail draft (attachment present: get_draft
/// FULL_CONTENT), then delete it. Exit 0 pass, 1 fail.
library;

import 'dart:convert';
import 'dart:io';

import 'package:draft_studio_server/src/json.dart';

const _subject = 'draft-studio test draft (safe to delete)';

/// A 16x16 solid PNG, built in code.
List<int> _png() {
  List<int> word(int n) => [for (var s = 24; s >= 0; s -= 8) (n >> s) & 0xff];
  int crc(List<int> data) {
    var c = 0xffffffff;
    for (final byte in data) {
      c ^= byte;
      for (var k = 0; k < 8; k++) {
        c = c.isOdd ? 0xedb88320 ^ (c >> 1) : c >> 1;
      }
    }
    return c ^ 0xffffffff;
  }

  List<int> chunk(String kind, List<int> data) {
    final body = [...ascii.encode(kind), ...data];
    return [...word(data.length), ...body, ...word(crc(body))];
  }

  final rows = [
    for (var y = 0; y < 16; y++) ...[
      0,
      for (var x = 0; x < 16; x++) ...[30, 140, 200],
    ],
  ];
  return [
    ...[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a],
    ...chunk('IHDR', [...word(16), ...word(16), 8, 2, 0, 0, 0]),
    ...chunk('IDAT', zlib.encode(rows)),
    ...chunk('IEND', const []),
  ];
}

final class _Server {
  new(this.base);

  final String base;
  final HttpClient _client = HttpClient();

  /// The status and the JSON answer; [raw] is sent as a PNG.
  Future<(int, Json)> call(
    String method,
    String path, {
    Object? body,
    List<int>? raw,
  }) async {
    final request = await _client.openUrl(method, Uri.parse('$base$path'));
    request.headers.contentType = raw == null
        ? ContentType.json
        : ContentType('image', 'png');
    final data = raw ?? (body == null ? null : utf8.encode(jsonEncode(body)));
    if (data != null) {
      request
        ..contentLength = data.length
        ..add(data);
    }
    final response = await request.close();
    final text = await utf8.decodeStream(response);
    return (response.statusCode, jsonDecode(text) as Json);
  }

  void close() => _client.close(force: true);
}

Future<int> _setup(_Server server, String to) async {
  final (_, draft) = await server.call(
    'POST',
    '/api/drafts',
    body: {'kind': 'mail'},
  );
  final id = draft['id']! as String;
  final (_, asset) = await server.call(
    'POST',
    '/api/drafts/$id/assets?name=dot.png',
    raw: _png(),
  );
  final text = 'Inline image check:\n\n![dot](assets/${asset['name']})\n\nEnd.';
  await server.call(
    'PUT',
    '/api/drafts/$id',
    body: {'text': text, 'to': to, 'subject': _subject, 'phase': 'editing'},
  );
  final (status, _) = await server.call(
    'POST',
    '/api/drafts/$id/approve',
    body: {'text': text},
  );
  stdout.writeln(jsonEncode({'draft': id, 'approve': status}));
  return status == 200 ? 0 : 1;
}

Future<int> _press(_Server server, String id, {int want = 200}) async {
  final (status, out) = await server.call(
    'POST',
    '/api/drafts/$id/gmail',
    body: <String, Object?>{},
  );
  stdout.writeln(jsonEncode({'status': status, 'out': out}));
  return status == want ? 0 : 1;
}

Future<int> _refused(_Server server, String id) async {
  final (_, state) = await server.call('GET', '/api/drafts/$id');
  await server.call(
    'PUT',
    '/api/drafts/$id',
    body: {'text': '${state['text']} Edited.'},
  );
  return await _press(server, id, want: 409);
}

Never _usage(String why) {
  stderr.writeln(
    'gmail_live_check: $why\nusage: gmail_live_check setup|press|refused '
    '[<id>] [--base URL] [--to ADDRESS]',
  );
  exit(2);
}

Future<void> main(List<String> argv) async {
  final rest = <String>[];
  final options = {'--base': 'http://127.0.0.1:18796', '--to': ''};
  for (var i = 0; i < argv.length; i++) {
    if (!options.containsKey(argv[i])) {
      rest.add(argv[i]);
    } else if (i + 1 < argv.length) {
      options[argv[i]] = argv[++i];
    } else {
      _usage('${argv[i]} needs a value');
    }
  }
  final server = _Server(options['--base']!);
  final to = options['--to']!;
  final int code;
  switch (rest) {
    case ['setup'] when to.isNotEmpty:
      code = await _setup(server, to);
    case ['setup']:
      _usage('setup needs --to <your own address>');
    case ['press', final id]:
      code = await _press(server, id);
    case ['refused', final id]:
      code = await _refused(server, id);
    default:
      _usage('bad arguments');
  }
  server.close();
  exit(code);
}
