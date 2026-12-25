// A capture service over a fake browser, shared by the service and route tests.
import 'dart:typed_data';

import 'package:draft_studio_server/src/capture/browser.dart';
import 'package:draft_studio_server/src/capture/page.dart';
import 'package:draft_studio_server/src/capture/routes.dart' as routes;
import 'package:draft_studio_server/src/capture/service.dart';
import 'package:draft_studio_server/src/capture/volatile.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/store.dart';
import 'package:test/test.dart';

import '../support/capture_fakes.dart';
import '../support/imgdata.dart';
import '../support/temp.dart';

/// Runs the body on whatever [make] returns, or throws it when it is no page.
class FakeLauncher implements Launcher {
  new(this.make);

  Object Function() make;
  int runs = 0;
  bool held = false;

  @override
  bool busy() => held;

  @override
  Future<T> open<T>(Future<T> Function(Page page) body) async {
    runs++;
    final made = make();
    if (made is Page) return await body(made);
    // ignore: only_throw_errors, the test picks what the browser throws
    throw made;
  }
}

/// A [FakePage] whose screenshot is a real PNG.
class ShotPage extends FakePage {
  new(super.texts, {super.effects, super.scopes});

  @override
  Future<Uint8List> screenshot() async {
    calls.add(['shot']);
    return png();
  }
}

/// A service on its own store, one draft, and every page it opened.
class Rig {
  new(ShotPage Function() make, {Store? store, double Function()? clock})
    : store = store ?? tempStore() {
    launcher = FakeLauncher(() {
      final page = make();
      pages.add(page);
      return page;
    });
    svc = CaptureService(
      this.store,
      launcher: launcher,
      clock: clock ?? () => 1000,
    );
    did = draft();
  }

  final Store store;
  late final FakeLauncher launcher;
  late final CaptureService svc;
  late final String did;
  final List<FakePage> pages = [];

  String draft() => store.create('text')['id']! as String;

  Future<Reply> capture(Object? spec, {String? follows, String? draftId}) =>
      svc.capture(draftId ?? did, spec, follows: follows);

  /// The card of a run of [spec] that has to ask.
  Future<Json> card(Object? spec, {String? follows}) async {
    final (status, body) = await capture(spec, follows: follows);
    expect(status, 409, reason: '$body');
    return body['request']! as Json;
  }

  Future<(int, Object)> call(String method, String path, [Object? body]) =>
      routes.handle(svc, method, path, () => body);

  /// What the clicks of run [run] (the last by default) were allowed to send.
  List<Request> allowed([int run = -1]) {
    final page = pages[run < 0 ? pages.length + run : run];
    final clicks = [
      for (final c in page.calls)
        if (c[0] == 'click') c,
    ];
    return clicks.last[3]! as List<Request>;
  }

  List<Object?> waiting() => svc.listPending().$2['requests']! as List<Object?>;
}

String idOf(Json card) => card['id']! as String;

Json requestOf(Reply reply) => reply.$2['request']! as Json;

List<String> names(Reply reply) => [
  for (final s in reply.$2['shots']! as List<Object?>)
    (s! as Json)['name']! as String,
];

/// [pair] as a record or listing holds it.
List<String> row(Request pair) => [pair.$1, pair.$2];
