/// The walk on the cyber_Folks mimic and the pixel checks of its shots.
library;

import 'dart:typed_data';

import 'package:draft_studio_server/src/json.dart';
import 'package:test/test.dart';

import 'pngread.dart';
import 'support.dart';

/// PNG pixels per CSS pixel (tabs.dart).
const scale = 2;

/// The account row whose button logs in as its owner.
const row = 'GABINET PSYCHOLOGICZNY ANNA LEŚNIAK-JARECKA';

/// "Domeny" under "Twoje usługi".
const Json domeny = {'text': 'Domeny', 'within': 'Twoje usługi'};

/// The icon-only menu button of the domain.
const Json more = {'role': 'button', 'within': 'kaliszpsycholog.pl', 'nth': -1};

/// A box in CSS pixels.
typedef Box = (int left, int top, int right, int bottom);

/// Pixels satisfying [hit] inside [box].
int share(Uint8List png, Box box, bool Function(int r, int g, int b) hit) {
  final image = decode(png);
  final (left, top, right, bottom) = box;
  var count = 0;
  for (var y = top * scale; y < bottom * scale; y++) {
    for (var x = left * scale; x < right * scale; x++) {
      final i = (y * image.width + x) * image.bpp;
      final px = image.pixels;
      if (hit(px[i], px[i + 1], px[i + 2])) count++;
    }
  }
  return count;
}

/// The outline colour.
bool red(int r, int g, int b) => r > 200 && g < 60 && b < 60;

/// Red pixels in the band where the outline of an element at [box] is drawn
/// (6 px pad, 4 px stroke).
int framed(Uint8List png, Box box) {
  final (left, top, right, bottom) = box;
  return share(png, (left - 10, top - 10, right + 10, bottom + 10), red) -
      share(png, (left - 2, top - 2, right + 2, bottom + 2), red);
}

/// Captures [spec] into the rig's draft.
Future<(int, Json)> capture(Rig rig, Json spec) =>
    rig.service.capture(rig.draft, spec);

/// Leaves a logged-in session cookie in the rig's profile.
Future<void> seedSession(Rig rig, Site site) async {
  final (status, body) = await capture(rig, {
    'url': '${site.base}/session.html?start',
    'name': 'seed',
    'steps': [
      {'wait': 'Sesja aktywna'},
    ],
  });
  expect(status, 200, reason: '$body');
}

/// The id of the request a `needs-permission` reply holds.
String requestId(Json body) => requestOf(body)['id']! as String;

/// The `shots` of a reply.
List<Json> shotsOf(Json body) => (body['shots']! as List).cast<Json>();

/// The names of a reply's shots.
List<Object?> shotNames(Json body) => [
  for (final s in shotsOf(body)) s['name'],
];

/// Writes (not beacons) the site got.
int writesSent(Site site) => site.writes.entries
    .where((e) => !e.key.startsWith('GET '))
    .fold(0, (sum, e) => sum + e.value);
