/// Live check: real `claude -p`, asked like kuhy, plans his screenshot
/// walkthrough by itself.
///
/// kuhy (2026-11-27): asked in the editor for screenshots of a renewal guide he
/// writes for the panel's owner, draft studio's Claude must produce and run the
/// whole walkthrough: the logged-out login page; the shares page clicking
/// „ZALOGUJ JAKO” in the owner's row (never „ZAKOŃCZ UDOSTĘPNIANIE”); her
/// dashboard framed on „Domeny” under „Twoje usługi”; the domains page framed
/// on the icon-only ⋮ of the kaliszpsycholog.pl row; the open menu framed on
/// „Odnów” (never clicked). The text describes the owner's path, never kuhy's
/// setup, and carries no note about screenshots. Two runs, from `server/`:
///
/// ```sh
/// dart run tool/live_shots_check.dart ask OUT.json    # one real rewrite call
/// dart run tool/live_shots_check.dart shoot OUT.json  # runs it on the mimic
/// ```
///
/// `shoot` runs headless chromium against the loopback mimic
/// (test/live/capture/site/walk), grants the one impersonation request like
/// kuhy on the card, and passes when every shot lands framed with exactly that
/// one write sent. Scratch data lives under `$DS_E2E_TMP`, never the live data.
/// Exit: 0 pass, 1 a check failed; prints a JSON report.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:draft_studio_server/src/capture/browser.dart';
import 'package:draft_studio_server/src/capture/service.dart';
import 'package:draft_studio_server/src/claude.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/shotreq.dart';
import 'package:draft_studio_server/src/store.dart';
import 'package:draft_studio_server/src/walks.dart';
import 'package:path/path.dart' as p;

import '../test/live/capture/pngread.dart';
import '../test/live/capture/support.dart';
import '../test/live/capture/walk_support.dart';

const _panel = 'https://panel.example.pl';
const _login = '$_panel/security/login';
const _shares = '$_panel/your-data/shares';
const Map<String, String> _mimicPages = {
  _login: '/walk/login.html',
  _shares: '/walk/shares.html',
};
const _owner = 'GABINET PSYCHOLOGICZNY ANNA LEŚNIAK-JARECKA';
const _steps = [
  '1. Wejdź na $_login i zaloguj się swoim loginem i hasłem.',
  '2. W „Twoje usługi” kliknij „Domeny”.',
  '3. Przy domenie kaliszpsycholog.pl kliknij trzy kropki ⋮.',
  '4. Kliknij „Odnów” i opłać odnowienie.',
];
const _head = 'Cześć Aniu,\n\ntak odnowisz domenę kaliszpsycholog.pl:\n\n';
final String _text = [_head, _steps.join('\n'), '\n\nPozdrawiam'].join();
const _brief =
    'Poradnik dla właścicielki gabinetu: jak odnowić domenę w panelu '
    'cyber_Folks.';
// Shaped like kuhy's own instruction: what he wants, and how HE reaches her
// panel.
const _ask =
    'Dodaj zrzuty ekranu z czerwoną ramką i strzałką na to, co kliknąć w '
    'każdym kroku; pierwszy to strona logowania, jaką ona widzi (wylogowana). '
    'Ja nie znam jej hasła: wchodzę na $_shares i w wierszu $_owner klikam '
    '„ZALOGUJ JAKO” (nigdy „ZAKOŃCZ UDOSTĘPNIANIE”), wtedy widzę jej panel. '
    'Ten mój krok nie trafia do tekstu.';

// Where each framed target sits on the mimic (CSS px), as
// test/live/capture/walk_test.dart checks: the target, its look-alike, and the
// outline pixels the target needs.
const List<(Box, Box?, int)> _frames = [
  // „Domeny” under „Twoje usługi”, not „Twoje dane”.
  ((40, 200, 200, 230), (40, 500, 200, 530), 1500),
  // The ⋮ of kaliszpsycholog.pl, not inna-domena.pl.
  ((940, 228, 980, 260), (940, 168, 980, 200), 800),
  // „Odnów”.
  ((760, 300, 960, 332), null, 1500),
];

const _indented = JsonEncoder.withIndent(' ');

/// The rewrite call: the guide's steps selected, kuhy's instruction.
Context _context() => Context(
  kind: 'text',
  lang: 'pl',
  brief: _brief,
  intake: const [],
  text: _text,
  sel: (_head.length, _head.length + _steps.join('\n').length),
  instruction: _ask,
);

String _fold(String text) =>
    text.trim().split(RegExp(r'\s+')).join(' ').toLowerCase();

/// The captures that run, in order (walks.dart `plan`), as the server would
/// take them.
List<Shot> _walkOf(Json answer) {
  final (shots, _, _) = plan(
    answer['captures']! as List<Object?>,
    markers(answer['replacement']! as String),
  );
  return [...shots.values];
}

/// What is wrong with the answer, empty when it is kuhy's walkthrough.
List<String> _problems(Json answer) {
  final shots = _walkOf(answer);
  final walkIds = [for (final s in shots) s.walk];
  final steps = [
    for (final s in shots)
      for (final step in s.steps)
        if (step.kind == 'click') step,
  ];
  final clicks = [for (final step in steps) step.aim];
  final frames = [for (final s in shots) s.highlight];
  final text = _fold(answer['replacement']! as String);
  final first = shots.firstOrNull;
  return [
    if (walkIds.toSet().length != 1 || walkIds.first.isEmpty)
      'want one walk, got walk ids $walkIds',
    if (first == null ||
        !first.fresh ||
        first.url != _login ||
        first.steps.isNotEmpty)
      'first capture is not the logged-out login page',
    if (!clicks.any(
      (a) =>
          _fold(a.text) == 'zaloguj jako' &&
          _fold(a.within).contains(_fold(_owner)),
    ))
      "no „ZALOGUJ JAKO” click scoped to the owner's row",
    if (steps.any((s) => _fold(s.aim.text) == 'zaloguj jako' && s.lands == ''))
      '„ZALOGUJ JAKO” has no `lands`: a skipped click keeps the shares page',
    if (clicks.any(
      (a) =>
          _fold(a.text).contains('zakończ') || _fold(a.text).contains('odnów'),
    ))
      'clicks „ZAKOŃCZ UDOSTĘPNIANIE” or „Odnów”',
    if (!frames.contains((
      text: 'Domeny',
      role: '',
      within: 'Twoje usługi',
      nth: 0,
    )))
      'no frame on „Domeny” within „Twoje usługi”',
    if (!frames.any(
      (h) => h.role == 'button' && h.within.contains('kaliszpsycholog.pl'),
    ))
      'no frame on the icon-only ⋮ of the kaliszpsycholog.pl row',
    if (!frames.any((h) => _fold(h.text) == 'odnów')) 'no frame on „Odnów”',
    if (shots.any((s) => s.urls().any((u) => !allowedUrl(u, '$_text\n$_ask'))))
      'a URL that is not in the guide or the instruction',
    if (['zaloguj jako', 'your-data/shares', 'zrzut'].any(text.contains))
      "the text mentions kuhy's setup or the screenshots",
  ];
}

/// One real rewrite call; the report (with `problems`) goes to [out].
Future<bool> _askClaude(File out) async {
  final binary =
      Platform.environment['DRAFT_STUDIO_CLAUDE_BIN'] ??
      p.join(Platform.environment['HOME']!, '.local/bin/claude');
  final watch = Stopwatch()..start();
  final Json answer;
  try {
    answer = await CliClaude(binary: binary).rewrite(_context());
  } on ClaudeError catch (e) {
    stdout.writeln(jsonEncode({'error': '$e'}));
    return false;
  }
  final problems = _problems(answer);
  final report = _indented.convert({
    'seconds': (watch.elapsedMilliseconds / 100).round() / 10,
    ...answer,
    'problems': problems,
  });
  out.writeAsStringSync(report);
  stdout.writeln(report);
  return problems.isEmpty;
}

/// The spec with Claude's panel URLs moved onto the served mimic.
Json _mimic(Json spec, String base) {
  var raw = jsonEncode(spec);
  for (final MapEntry(key: url, value: page) in _mimicPages.entries) {
    raw = raw.replaceAll('"$url"', '"$base$page"');
  }
  return jsonDecode(raw) as Json;
}

/// Shots 2 to 4 frame the right element and not its look-alike (the login shot
/// has no frame).
bool _framesOk(List<Uint8List> pngs) =>
    pngs.length == 1 + _frames.length &&
    _frames.indexed.every((entry) {
      final (i, (box, other, least)) = entry;
      final png = pngs[i + 1];
      return framed(png, box) > least &&
          (other == null || framed(png, other) < 200);
    });

/// Runs the recorded walk on headless chromium; grants the one impersonation
/// request.
Future<bool> _shoot(File recorded) async {
  final answer = jsonDecode(recorded.readAsStringSync()) as Json;
  final scratch = Directory(
    Platform.environment['DS_E2E_TMP'] ??
        p.join(
          Platform.environment['HOME']!,
          'data/claude-scratch/draft-studio-e2e',
        ),
  )..createSync(recursive: true);
  final tmp = scratch.createTempSync('ds-walk-').path;
  final store = Store(p.join(tmp, 'data'));
  final service = CaptureService(
    store,
    launcher: Chromium(
      p.join(tmp, 'data', 'capture-profile'),
      binary: findChromium(),
      timeout: 40,
    ),
  );
  final draft = store.create('text')['id']! as String;
  final walk = _walkOf(answer);
  final asked = <Object?>[];
  final Reply reply;
  final Map<String, int> writes;
  final site = await Site.start();
  try {
    // kuhy's login (the key button) on the mimic: its session cookie, as
    // test/live/capture does.
    await service.capture(draft, {
      'url': '${site.base}/session.html?start',
      'name': 'seed',
      'steps': [
        {'wait': 'Sesja aktywna'},
      ],
    });
    var last = await service.capture(draft, _mimic(specOf(walk), site.base));
    if (last.$2['error'] == 'needs-permission') {
      final request = last.$2['request']! as Json;
      asked.add(request['detail']);
      last = await service.grant(request['id']! as String);
    }
    reply = last;
    writes = {
      for (final MapEntry(:key, :value) in site.writes.entries)
        if (value > 0 && !key.startsWith('GET ')) key: value,
    };
  } finally {
    await site.close();
  }
  final (status, body) = reply;
  final got = ((body['shots'] ?? <Object?>[]) as List).cast<Json>();
  final pngs = [
    for (final s in got) store.asset(draft, s['asset']! as String).$1,
  ];
  final ok =
      status == 200 &&
      '${[for (final s in got) s['name']]}' ==
          '${[for (final s in walk) s.key]}' &&
      _framesOk(pngs) &&
      asked.length == 1 &&
      writes.keys.join() == 'POST /api/impersonate?id=08245109';
  stdout.writeln(
    _indented.convert({
      'dir': tmp,
      'status': status,
      'asked': asked,
      'writes': writes,
      'shots': [
        for (final (i, s) in got.indexed)
          {'name': s['name'], 'red': redPixels(pngs[i]).$3},
      ],
      'ok': ok,
      if (status != 200) 'body': body,
    }),
  );
  return ok;
}

Future<void> main(List<String> argv) async {
  final ok = switch (argv) {
    ['ask', final out] => await _askClaude(File(out)),
    ['shoot', final out] => await _shoot(File(out)),
    _ => null,
  };
  if (ok == null) stderr.writeln('usage: live_shots_check ask|shoot OUT.json');
  exit(switch (ok) {
    null => 2,
    true => 0,
    false => 1,
  });
}
