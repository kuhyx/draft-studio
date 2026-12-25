/// The change feed: which drafts changed, pushed to open pages and apps as
/// server-sent events.
///
/// One bump per draft write (`storebase.dart` `putMeta`). A page only learns
/// the id and fetches the draft itself, so an event never carries text.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:draft_studio_server/src/json.dart';

/// Between keep-alive comments: writing one is how a gone client shows.
const heartbeat = Duration(seconds: 10);

/// Tells every open stream which draft changed.
class Feed {
  final _changes = StreamController<String>.broadcast(sync: true);

  /// The ids of changed drafts, from the moment of listening on.
  Stream<String> get changes => _changes.stream;

  /// Says that [draftId] changed.
  void bump(String draftId) => _changes.add(draftId);
}

/// GET /api/events: one `data: {"id": ...}` line per changed draft until the
/// client leaves. No length, so the connection ends with the stream.
Future<void> stream(
  HttpResponse response,
  Feed feed, {
  Duration every = heartbeat,
}) async {
  response
    ..bufferOutput = false
    ..persistentConnection = false
    ..headers.contentType = ContentType('text', 'event-stream')
    ..headers.set(HttpHeaders.cacheControlHeader, 'no-store');
  final lines = StreamController<List<int>>();
  void say(String text) => lines.add(utf8.encode(text));
  // The client fetches again on every (re)open, so nothing slips by.
  say('retry: 1000\n: open\n\n');
  final waiting = <String>{};
  final changes = feed.changes.listen((id) {
    // A burst of writes to one draft is one event.
    if (waiting.isEmpty) {
      scheduleMicrotask(() {
        say(
          [
            for (final id in waiting) 'data: ${encode({'id': id})}\n\n',
          ].join(),
        );
        waiting.clear();
      });
    }
    waiting.add(id);
  });
  final beat = Timer.periodic(every, (_) => say(': hb\n\n'));
  try {
    // Returns once the client left: a response ignores its socket's errors.
    await response.addStream(lines.stream);
  } finally {
    beat.cancel();
    await changes.cancel();
  }
}
