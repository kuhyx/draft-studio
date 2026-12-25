/// Fake login windows (Python's `FakeProc` and `FakeSpawn`): no window opens.
library;

import 'dart:async';

import 'package:draft_studio_server/src/loginwin.dart';

import 'held_rig.dart';

/// The origin the held login asks for.
const origin = 'https://panel.example';

/// A login window that stays open until the test closes it.
class FakeWindow implements Window {
  /// Completes it to close the window.
  final Completer<int> closed = Completer<int>();

  @override
  Future<int?> poll() async => closed.isCompleted ? 0 : null;

  @override
  Future<int> wait() => closed.future;
}

/// Records each opening.
class FakeSpawn {
  /// A slow server: the window opens [lag] after the request arrived.
  new([this.lag = Duration.zero]);

  /// The delay of every opening.
  final Duration lag;

  /// The origin and data folder of each call.
  final List<(String, String)> calls = [];

  /// The windows opened.
  final List<FakeWindow> windows = [];

  /// The `spawn` to hand to the server.
  Future<Window> call(String origin, String dataDir, String unit) async {
    await Future<void>.delayed(lag);
    calls.add((origin, dataDir));
    final window = FakeWindow();
    windows.add(window);
    return window;
  }
}

/// A page showing a login form.
ShotPage loginPage() => ShotPage(['Zapisz'])..password = true;

/// The same page once kuhy is in.
ShotPage loggedIn() => ShotPage(['Zapisz']);
