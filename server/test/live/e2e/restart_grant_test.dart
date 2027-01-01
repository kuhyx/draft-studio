/// `tests/e2e/test_restart_grant.py`: a deploy while a granted capture runs
/// (kuhy: "deploy at ANY TIME, nothing in progress breaks"). The site holds the
/// granted write, the server is stopped like a deploy stops it; the new one
/// finds the grant's job file, runs the capture again and the answer lands in
/// the open tab, with one write only.
@Tags(['live'])
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../capture/support.dart' show Site;
import 'cardenv.dart';

/// Waits until [check] holds.
Future<void> until(
  FutureOr<bool> Function() check,
  String what, {
  int seconds = 40,
}) async {
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (!await check()) {
    if (DateTime.now().isAfter(end)) fail(what);
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

/// The JSON files right in [folder], or named [name] one folder below it.
List<Draft> files(String folder, [String? name]) => [
  for (final entry in Directory(folder).listSync())
    if (name == null && entry is File && entry.path.endsWith('.json'))
      jsonDecode(entry.readAsStringSync()) as Draft
    else if (name != null && File(p.join(entry.path, name)).existsSync())
      jsonDecode(File(p.join(entry.path, name)).readAsStringSync()) as Draft,
];

/// The one grant among the job files of [data].
Draft grantJob(String data) => files(
  p.join(data, 'jobs'),
  'job.json',
).singleWhere((job) => job['op'] == 'grant');

/// What the unit's cgroup does at a stop: the capture's chromium (a group of
/// its own) goes with it. Chromium rewrites its command line with spaces
/// between the arguments, so nothing may be expected after the folder.
Future<void> endChromium(String profile) async {
  bool runsOn(FileSystemEntity proc) {
    try {
      final line = File('${proc.path}/cmdline').readAsBytesSync();
      return utf8
          .decode(line, allowMalformed: true)
          .contains('--user-data-dir=$profile');
    } on FileSystemException {
      return false;
    }
  }

  final mine = [
    for (final proc in Directory('/proc').listSync(followLinks: false))
      if (int.tryParse(p.basename(proc.path)) case final pid?)
        if (runsOn(proc)) pid,
  ]..forEach(Process.killPid);
  await until(
    () => !mine.any((pid) => Directory('/proc/$pid').existsSync()),
    'chromium did not end',
    seconds: 10,
  );
}

void main() {
  // Job files like the live service, Claude in-process (no systemd).
  final env = useEnv(extra: {'DRAFT_STUDIO_JOBS': 'files'});
  late Site site;
  setUpAll(() async => site = await Site.start());
  tearDownAll(() async => await site.close());

  test('a grant cut by a deploy lands after it', () async {
    final e = env();
    final Env(:b, :server) = e;
    final text = 'Otworzyć ${site.base}/index.html i kliknąć „Zapisz”.';
    final made = await server.post('/api/drafts', {'kind': 'text'});
    final id = (made! as Draft)['id']! as String;
    await server.post('/api/drafts/$id/brief', {'brief': 'Poradnik [noq]'});
    await server.post('/api/drafts/$id', {
      'text': text,
      'claude': <Object?>[],
      'to': '',
      'subject': '',
    }, method: 'PUT');
    await b.goto('${e.base}/d/?id=$id');
    final asked = await server.post('/api/drafts/$id/propose', {
      'text': text,
      'from': 0,
      'to': text.length,
      'instruction': '[shot]',
    });
    final held = (asked! as Draft)['held']! as Draft;
    final [request as Draft] = held['requests']! as List<Object?>;
    final rid = request['id']! as String;

    // The granted write waits at the site: the capture is cut in flight.
    final gate = site.gate = Completer<void>();
    final sent = site.count('POST /api/save');
    // The server goes away under this call: the point of the test.
    final clicked = server
        .post('/api/captures/$rid/grant', <String, Object?>{})
        .then<void>((_) {}, onError: (Object _) {});
    await until(
      () => site.count('POST /api/save') == sent + 1,
      'the granted write never reached the site',
    );
    final data = server.data;
    final waiting = jsonDecode(
      File(p.join(data, 'captures', '$rid.json')).readAsStringSync(),
    ) as Draft;
    final [record] = files(p.join(data, 'drafts', id, 'held'));
    expect(
      (grantJob(data)['status'], waiting['status']),
      ('running', 'granted'),
    );
    // Nothing landed yet.
    expect(
      [
        for (final shot in (record['shots']! as Draft).values)
          (shot! as Draft)['state'],
      ],
      ['pending'],
    );

    await server.stop(ProcessSignal.sigterm);
    await endChromium(p.join(data, 'capture-profile'));
    gate.complete();
    site.gate = null;
    await clicked;
    await server.start();
    await until(
      () async => ((await e.draft(id))['proposals']! as List).length == 1,
      'the proposal never landed',
    );
    final listing = (await server.get('/api/drafts/$id/held'))! as Draft;
    expect(listing.keys, unorderedEquals(['held', 'released']));
    expect(listing['held'], isEmpty);
    // The open tab shows it, and forgets it at the server once it has: so it may
    // be gone from `released` already.
    await e.hunkCount(1);
    expect((await e.inserts()).single, contains('(assets/shot-1-'));
    // One grant, one write: the run after the stop never sends it again.
    expect(site.count('POST /api/save'), sent + 1);
    expect(grantJob(data)['status'], 'done');
  });
}
