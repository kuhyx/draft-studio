/// The permission card's harness, `tests/e2e/cardenv.py`: the real page in
/// headless chromium against an in-process server whose capture browser and
/// login window are fakes. No test here starts a headed browser.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:draft_studio_server/src/api.dart';
import 'package:draft_studio_server/src/capture/service.dart';
import 'package:draft_studio_server/src/claude_fake.dart';
import 'package:draft_studio_server/src/env.dart';
import 'package:draft_studio_server/src/gmail.dart';
import 'package:draft_studio_server/src/server.dart';
import 'package:draft_studio_server/src/store.dart';
import 'package:path/path.dart' as p;

import '../../support/held_rig.dart';
import '../../support/imgdata.dart';
import '../../support/login_fakes.dart';
import 'build.dart';
import 'editor.dart';
import 'env.dart';

export '../../support/held_rig.dart' show FakeLauncher;
export '../../support/login_fakes.dart' show FakeSpawn;
export 'editor.dart';
export 'env.dart';

/// Desktop and phone.
const sizes = [(1920, 1080, false), (390, 844, true)];

/// A fake tab whose screenshot is screen-sized, so the card's thumbnail looks
/// like one.
class BigShot extends ShotPage {
  /// A page showing the texts given.
  new(super.texts);

  @override
  Future<Uint8List> screenshot() async =>
      png(width: 1280, height: 800, rgb: const [226, 232, 240]);
}

/// A tab showing a login form.
BigShot loginTab() => BigShot(['Zapisz'])..password = true;

/// The page on a server of this process.
final class CardEnv {
  new _(this.env, this.server, this.launcher, this.spawn);

  /// Starts the server and the browser; [close] ends both.
  static Future<CardEnv> start() async {
    final dist = await buildPage();
    final root = scratchDir('ds-card-').path;
    final data = p.join(root, 'data');
    final before = environment['DRAFT_STUDIO_DATA'];
    environment['DRAFT_STUDIO_DATA'] = data;
    final store = Store(data);
    final deps = Deps(
      store: store,
      claude: FakeClaude(),
      gmail: FakeGmail(p.join(data, 'gmail-fake.json')),
      dist: dist,
      locales: p.join(repo, 'locales'),
      build: 'e2e',
    );
    final launcher = FakeLauncher(() => BigShot(['Zapisz']));
    final spawn = FakeSpawn();
    final server = await makeServer(
      deps,
      0,
      captures: CaptureService(store, launcher: launcher),
      spawn: spawn.call,
    );
    addTearDown(() {
      if (before == null) {
        environment.remove('DRAFT_STUDIO_DATA');
      } else {
        environment['DRAFT_STUDIO_DATA'] = before;
      }
    });
    final env = Env(AppServer.attach(server.port, root), await Browser.start());
    return CardEnv._(env, server, launcher, spawn);
  }

  /// The page and the browser.
  final Env env;

  /// The server itself.
  final Server server;

  /// Its capture browser.
  final FakeLauncher launcher;

  /// Its login windows.
  final FakeSpawn spawn;

  /// Fails on a page error, then ends everything.
  Future<void> close() async {
    try {
      await env.close();
    } finally {
      await server.close(force: true);
    }
  }
}

/// Waits until the server opened [count] login windows: the button spins at the
/// click, before the POST lands.
Future<void> windowsOpened(
  FakeSpawn spawn,
  int count, {
  Duration timeout = const Duration(seconds: 10),
}) async {
  final until = DateTime.now().add(timeout);
  while (spawn.windows.length < count) {
    if (DateTime.now().isAfter(until)) {
      fail('login window $count never opened (${spawn.calls})');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

/// A text draft in editing holding [text], opened in the page, with the change
/// [ask] asked on it.
Future<String> heldDraft(Env env, String text, [String ask = '[shot]']) async {
  final made = await env.server.post('/api/drafts', {'kind': 'text'});
  final id = (made! as Draft)['id']! as String;
  await env.server.post('/api/drafts/$id/brief', {'brief': 'Poradnik [noq]'});
  await env.server.post('/api/drafts/$id', {
    'text': '$text\n\nKoniec.',
    'claude': <Object?>[],
    'to': '',
    'subject': '',
  }, method: 'PUT');
  await env.b.goto('${env.base}/d/?id=$id');
  await askChange(env, 0, text.length, ask);
  await env.b.wait(
    "document.body.dataset.held === '1'",
    timeout: 40,
    what: 'answer held',
  );
  await env.b.find('#held-', contains: true);
  // The selection toolbar would cover the held span.
  await env.caret(0);
  return id;
}

/// Selects [start] to [end] and asks [instruction] about it.
Future<void> askChange(Env env, int start, int end, String instruction) async {
  await env.textShown();
  await env.select(start, end);
  await env.b.click('#change');
  await env.b.wait(
    "window.__e2e.focused()?.tagName === 'TEXTAREA' && "
    "window.__e2e.focused().getAttribute('aria-label') !== "
    '${jsonEncode(env.label('editor'))}',
    what: 'instruction focus',
  );
  await env.b.type(instruction);
  await env.b.click('#submit');
}

/// `name-1920x1080.png` and `name-390x844.png` (phone: touch emulation), then
/// back to the desktop size.
Future<void> shoot(Env env, String name) async {
  for (final (width, height, mobile) in sizes) {
    await env.b.viewport(width, height, mobile: mobile);
    // Layout and image decode before the picture, not a sync point.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await env.b.screenshot('$name-${width}x$height');
  }
  await env.b.viewport(1920, 1080);
}

/// Decides every row of the held request ([side]: `allow` or `deny`) and sends.
Future<void> decideCard(Env env, String side) async {
  await env.b.click('#${side}Rest');
  await env.b.click('#sendGrant');
}

/// No placeholder junk anywhere the page says something.
Future<void> visibleTextOk(Env env) async {
  final text = [for (final n in await env.b.all()) '${n.name} ${n.value ?? ''}']
      .join('\n');
  for (final junk in ['undefined', 'NaN', '[object Object]']) {
    expect(text, isNot(contains(junk)));
  }
}
