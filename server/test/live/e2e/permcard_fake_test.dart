/// `tests/e2e/test_permcard_fake.py`: the card's deny (the proposal still lands
/// with its picture), its login row and its busy row, against a server whose
/// capture browser and login window are fakes: no real window ever opens.
@Tags(['live'])
library;

import 'package:draft_studio_server/src/capture/errors.dart';

import '../../support/held_rig.dart' show effects, save;
import 'cardenv.dart';

void main() {
  late CardEnv card;
  setUpAll(() async => card = await CardEnv.start());
  tearDownAll(() async => await card.close());

  /// The only held answer of draft [id].
  Future<Draft> onlyHold(String id) async {
    final list = (await card.env.server.get('/api/drafts/$id/held'))! as Draft;
    final [hold as Draft] = list['held']! as List<Object?>;
    return hold;
  }

  /// The proposal shows and the card is gone.
  Future<void> released(Draft hold) async {
    final b = card.env.b;
    await b.wait(
      "JSON.parse(document.body.dataset.hunks ?? '[]').length > 0",
      timeout: 15,
      what: 'released proposal shown',
    );
    await b.wait('!document.body.dataset.held', what: 'card gone');
    await b.gone('#held-${hold['id']}');
  }

  test('deny lands the proposal with its image', () async {
    card.launcher.make = () => BigShot(['Zapisz'], effects: effects);
    final env = card.env;
    final hold = await onlyHold(await heldDraft(env, save));
    final [request as Draft] = hold['requests']! as List<Object?>;
    await shotShown(env, request['shot']! as String);
    await decideCard(env, 'deny');
    await released(hold);
    expect((await env.inserts()).join('|'), contains('(assets/shot-1-'));
    expect(await env.mark('spans'), isEmpty);
  });

  test('login opens the fake window, and its close releases', () async {
    card.launcher.make = loginTab;
    // The button spins at the click, before the server opened anything.
    card.spawn.lag = const Duration(milliseconds: 400);
    final env = card.env;
    final b = env.b;
    final hold = await onlyHold(await heldDraft(env, save));
    final [origin] = hold['login']! as List<Object?>;
    await b.find('panel.example');
    final button = await b.find('#login', role: 'button');
    expect(button.name, env.label('login'));
    expect(button.disabled, isFalse);
    await visibleTextOk(env);
    await shoot(env, 'login');
    Future<void> spins({required bool on}) => b.wait(
      "window.__e2e.find('#login', 'button', false) "
      '.map(e => window.__e2e.info(e).disabled)[0] === $on',
      timeout: 15,
      what: on ? 'login spinning' : 'login button back',
    );
    await b.click('#login');
    await spins(on: true);
    await windowsOpened(card.spawn, 1);
    expect(card.spawn.calls.last.$1, origin);
    // Closed without logging in: the button comes back.
    card.spawn.windows.last.closed.complete(0);
    await spins(on: false);
    await b.click('#login');
    await spins(on: true);
    await windowsOpened(card.spawn, 2);
    expect(card.spawn.calls, hasLength(2));
    await shoot(env, 'login-waiting');
    // kuhy logged in.
    card.launcher.make = () => BigShot(['Zapisz']);
    card.spawn.windows.last.closed.complete(0);
    await released(hold);
    expect((await env.inserts()).join('|'), contains('(assets/shot-1-'));
  });

  test('the busy row retries', () async {
    // A login window holds the capture profile.
    card.launcher.make = ProfileBusy.new;
    final env = card.env;
    final hold = await onlyHold(await heldDraft(env, save));
    final row = await env.b.find('#heldBusy');
    expect(row.name, env.label('heldBusy'));
    await visibleTextOk(env);
    await shoot(env, 'busy');
    card.launcher.make = () => BigShot(['Zapisz']);
    await env.b.click('#retry');
    await released(hold);
  });
}
