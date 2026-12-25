/// kuhy's renewal walk: the panel page, Claude's four captures and the run of
/// them through propose (the helpers of Python's `test_shots_walk.py`).
library;

import 'dart:typed_data';

import 'package:draft_studio_server/src/capture/policy.dart';
import 'package:draft_studio_server/src/capture/volatile.dart';
import 'package:draft_studio_server/src/json.dart';

import 'held_rig.dart';
import 'imgdata.dart';
import 'web_rig.dart';

/// The list the session starts on.
const shares = 'https://panel.example/your-data/shares';

/// The login page.
const login = 'https://panel.example/security/login';

/// What the impersonation click would send.
const Request impersonate = ('POST', 'https://panel.example/api/impersonate');

/// The captures' keys, in order.
const keys = ['login', 'dashboard', 'domains', 'menu'];

/// kuhy's draft.
const guide =
    '1. Otworzyć $login i zalogować się.\n2. Kliknąć „Domeny”.\n'
    '3. Kliknąć ⋮ przy domenie.\n4. „Odnów”.';

/// kuhy's instruction.
const askWalk =
    'Dodaj zrzuty. Ja wchodzę przez $shares i klikam „ZALOGUJ JAKO” przy '
    'właścicielce.';

/// The panel of an owner who logged in as the client.
class Owner extends ShotPage {
  /// The panel; [password]: it shows a login form instead.
  new({bool password = false})
    : super(
        ['Domeny', 'Domeny', 'Odnów'],
        effects: {
          'ZALOGUJ JAKO': [impersonate],
        },
        scopes: {
          'GABINET': ['ZALOGUJ JAKO', 'ZAKOŃCZ UDOSTĘPNIANIE'],
          'Twoje usługi': ['Domeny'],
        },
      ) {
    this.password = password;
  }

  /// Whether the „Domeny” that was clicked leads to the domain list.
  bool opensList(Target target) => true;

  // The domain row (and its ⋮) exists only once „Domeny” was opened: a click
  // skipped for a goal already reached must not find it on the dashboard.
  @override
  Future<List<Request>> click(
    Target target, {
    required bool allowSubmit,
    required List<Request> allowed,
  }) {
    if (target.text == 'Domeny' && opensList(target)) {
      scopes['kaliszpsycholog.pl'] = ['btn:more'];
    }
    return super.click(target, allowSubmit: allowSubmit, allowed: allowed);
  }

  // Distinct shots, distinct assets.
  @override
  Future<Uint8List> screenshot() async => png(width: calls.length);
}

/// Claude's shape of an aim.
Json aim([
  String text = '',
  String role = '',
  String within = '',
  int nth = 0,
]) => {'text': text, 'role': role, 'within': within, 'nth': nth};

/// A click step.
Json click(String text, {String role = '', String within = '', int nth = 0}) =>
    {'kind': 'click', ...aim(text, role, within, nth)};

/// The icon-only ⋮ of the domain row, as an aim.
Json more() => aim('', 'button', 'kaliszpsycholog.pl', -1);

/// The ⋮ as a click.
Json clickMore() =>
    click('', role: 'button', within: 'kaliszpsycholog.pl', nth: -1);

/// One capture of the walk.
Json cap(
  String key,
  List<Object?> steps,
  Json highlight, {
  String url = shares,
  bool fresh = false,
  String walk = 'renew',
}) => {
  'key': key,
  'walk': walk,
  'fresh': fresh,
  'url': url,
  'steps': steps,
  'highlight': highlight,
  'alt': '${key[0].toUpperCase()}${key.substring(1)}',
};

/// kuhy's walk.
List<Json> walk() => [
  cap('login', [], aim(), fresh: true, url: login),
  cap('dashboard', [
    click('ZALOGUJ JAKO', within: 'GABINET'),
  ], aim('Domeny', '', 'Twoje usługi')),
  cap('domains', [click('Domeny', within: 'Twoje usługi')], more()),
  cap('menu', [clickMore()], aim('Odnów')),
];

/// Claude's answer placing every capture.
Json Function() replyOf(List<Object?> captures) =>
    () => {
      'replacement': [for (final k in keys) 'Krok $k.\n\n[[[IMG:$k]]]']
          .join('\n\n'),
      'captures': captures,
    };

/// Proposes over the guide, Claude answering [captures] on [page].
Future<(Web, String, (int, Json))> startWalk(
  List<Object?> captures, [
  Object Function()? page,
]) async {
  final web = await Web.start(make: page ?? Owner.new);
  web.claude.onRewrite = replyOf(captures);
  final did = web.textDraft(guide);
  return (web, did, await web.propose(did, guide, askWalk));
}

/// The keys of the stored images, in the order [text] shows them.
List<String> imagesOf(Web web, String did, Object? text) {
  final names = assetsOf(web.app.store, did)
    ..sort((a, b) => '$text'.indexOf(a).compareTo('$text'.indexOf(b)));
  return [for (final n in names) n.split('-').first];
}

/// The request id of the first card of a held reply.
Object? cardOf((int, Json) reply) => ridOf(reply.$2['held']! as Json);
