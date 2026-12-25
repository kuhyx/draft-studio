import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:draft_studio_app/src/browser.dart';
import 'package:draft_studio_app/src/copy_db.dart';
import 'package:web/web.dart' as web;

/// The browser the page runs in. Kept thin: no decision is made here, because
/// only a Chrome test can run this file.
class WebBrowser implements Browser {
  /// Creates the browser.
  new() {
    void copy(web.ClipboardEvent event) {
      final text = clips?.copy(isCut: event.type == 'cut');
      if (text == null) return;
      event.preventDefault();
      event.clipboardData!.setData('text/plain', text);
    }

    void paste(web.ClipboardEvent event) {
      final data = event.clipboardData!;
      // Pictures go to [files].
      if (data.files.length > 0) return;
      if (clips?.paste(data.getData('text/plain')) ?? false) {
        event.preventDefault();
      }
    }

    final capture = true.toJS;
    web.document
      ..addEventListener('copy', copy.toJS, capture)
      ..addEventListener('cut', copy.toJS, capture)
      ..addEventListener('paste', paste.toJS, capture);
  }

  @override
  TextClips? clips;

  @override
  Uri get origin => Uri.parse(web.window.location.origin);

  @override
  String get build =>
      web.document
          .querySelector('meta[name="build"]')
          ?.getAttribute('content') ??
      '';

  @override
  List<String> get languages => [
    for (final tag in web.window.navigator.languages.toDart) tag.toDart,
  ];

  @override
  String localTime(DateTime at) => (globalContext['Date']! as JSFunction)
      .callAsConstructor<JSObject>(at.millisecondsSinceEpoch.toJS)
      .callMethod<JSString>('toLocaleString'.toJS)
      .toDart;

  @override
  String? read(String key) => web.window.localStorage.getItem(key);

  @override
  bool write(String key, String? value) {
    try {
      value == null
          ? web.window.localStorage.removeItem(key)
          : web.window.localStorage.setItem(key, value);
      return true;
    } on Object {
      // The quota is full, or storage is switched off.
      return false;
    }
  }

  final CopyDb _copies = CopyDb();

  @override
  Future<List<String>> copies(String draft) => _copies.all(draft);

  @override
  Future<bool> keepCopy(
    String draft,
    String owner,
    String? copy, {
    List<String> drop = const [],
  }) => _copies.keep(draft, owner, copy, drop);

  @override
  void mark(String name, String? value) => value == null
      ? web.document.body!.removeAttribute('data-$name')
      : web.document.body!.setAttribute('data-$name', value);

  @override
  void language(String tag, {required bool isRtl}) =>
      web.document.documentElement!
        ..setAttribute('lang', tag)
        ..setAttribute('dir', isRtl ? 'rtl' : 'ltr');

  @override
  void reload() => web.window.location.reload();

  @override
  late final Stream<void> leaving = _leaving();

  Stream<void> _leaving() {
    final out = StreamController<void>.broadcast();
    void tell(web.Event _) => out.add(null);
    // Chrome tells of a moved cursor with the next frame, and a hidden page
    // gets none: back here, words would go where the cursor was before. The
    // engine lets go of its field on the blur itself, so this comes first.
    void tellCursor(web.Event _) =>
        web.document.dispatchEvent(web.Event('selectionchange'));
    web.document.addEventListener('blur', tellCursor.toJS, true.toJS);
    web.window.addEventListener('pagehide', tell.toJS);
    web.document.addEventListener('visibilitychange', tell.toJS);
    return out.stream;
  }

  @override
  late final Stream<void> shown = _shown();

  Stream<void> _shown() {
    final out = StreamController<void>.broadcast();
    void tell(web.Event _) {
      if (!hidden) out.add(null);
    }

    web.window.addEventListener('focus', tell.toJS);
    web.document.addEventListener('visibilitychange', tell.toJS);
    return out.stream;
  }

  @override
  bool get hidden => web.document.visibilityState == 'hidden';

  @override
  late final Stream<IncomingFiles> files = _files();

  Stream<IncomingFiles> _files() {
    final out = StreamController<IncomingFiles>.broadcast();
    Future<void> send(
      web.Event event,
      web.DataTransfer? data, {
      ({double x, double y})? at,
    }) async {
      final list = data?.files;
      if (list == null || list.length == 0) return;
      event.preventDefault();
      final found = [for (var i = 0; i < list.length; i++) list.item(i)!];
      out.add(
        IncomingFiles([
          for (final file in found)
            (
              name: file.name,
              type: file.type,
              bytes: (await file.arrayBuffer().toDart).toDart.asUint8List(),
            ),
        ], at: at),
      );
    }

    void paste(web.ClipboardEvent event) =>
        unawaited(send(event, event.clipboardData));
    void drop(web.DragEvent event) => unawaited(
      send(
        event,
        event.dataTransfer,
        at: (x: event.clientX.toDouble(), y: event.clientY.toDouble()),
      ),
    );
    void allow(web.Event event) => event.preventDefault();
    final capture = true.toJS;
    web.document.addEventListener('paste', paste.toJS, capture);
    web.document.addEventListener('drop', drop.toJS, capture);
    web.document.addEventListener('dragover', allow.toJS, capture);
    return out.stream;
  }

  @override
  Stream<String?> events(String path) {
    web.EventSource? source;
    late final StreamController<String?> out;
    out = StreamController<String?>(
      onListen: () {
        void opened(web.Event _) => out.add(null);
        void data(web.MessageEvent event) =>
            out.add((event.data! as JSString).toDart);
        source = web.EventSource(path)
          ..onopen = opened.toJS
          ..onmessage = data.toJS;
      },
      onCancel: () => source?.close(),
    );
    return out.stream;
  }

  @override
  TabLine line(String name) => _Line(web.BroadcastChannel(name));

  @override
  Future<void> whileHeld(String name, Future<void> Function() body) {
    JSPromise<JSAny?> run(web.Lock? _) => body().then<JSAny?>((_) => null).toJS;
    return web.window.navigator.locks.request(name, run.toJS).toDart;
  }

  @override
  Future<Set<String>> heldLocks() async {
    final now = await web.window.navigator.locks.query().toDart;
    return {for (final lock in now.held.toDart) lock.name};
  }

  @override
  void startWorker(String path, void Function() onNew) {
    final workers = web.window.navigator.serviceWorker;
    final wasServed = workers.controller != null;
    void changed(web.Event _) {
      if (wasServed) onNew();
    }

    workers.addEventListener('controllerchange', changed.toJS);
    // Without a worker the page still works while the server runs.
    unawaited(workers.register(path.toJS).toDart.then((_) {}, onError: (_) {}));
  }

  @override
  void download(String name, String type, Uint8List bytes) {
    final url = web.URL.createObjectURL(
      web.Blob([bytes.toJS].toJS, web.BlobPropertyBag(type: type)),
    );
    web.HTMLAnchorElement()
      ..href = url
      ..download = name
      ..click();
    web.URL.revokeObjectURL(url);
  }
}

class _Line implements TabLine {
  new(this._channel) {
    void hear(web.MessageEvent event) =>
        _heard.add((event.data! as JSString).toDart);
    _channel.onmessage = hear.toJS;
  }

  final web.BroadcastChannel _channel;
  final StreamController<String> _heard = StreamController.broadcast();

  @override
  Stream<String> get heard => _heard.stream;

  @override
  void say(String message) => _channel.postMessage(message.toJS);
}
