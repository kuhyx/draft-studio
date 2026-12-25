import 'dart:async';
import 'dart:convert';

import 'package:draft_studio_app/src/browser.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;

/// One interface language: screen-reader labels, error messages and the
/// one-word tooltips. The page itself shows no other text.
///
/// Each language is a file `locales/<tag>.json`; adding a language is adding
/// a file.
@immutable
class Words {
  /// Creates a language from its parts.
  const new({
    this.tag = 'en',
    this.direction = TextDirection.ltr,
    this._labels = const {},
    this._errors = const {},
    this._tips = const {},
  });

  /// Reads the file of the language [tag].
  factory fromJson(String tag, Object? json) {
    Map<String, String> part(String name) => switch (json) {
      final Map<String, Object?> file => switch (file[name]) {
        final Map<String, Object?> words => {
          for (final MapEntry(:key, :value) in words.entries)
            if (value is String) key: value,
        },
        _ => const {},
      },
      _ => const {},
    };
    return Words(
      tag: tag,
      direction: switch (json) {
        {'dir': 'rtl'} => TextDirection.rtl,
        _ => TextDirection.ltr,
      },
      labels: part('labels'),
      errors: part('errors'),
      tips: part('tips'),
    );
  }

  /// The language's tag, as `pl`.
  final String tag;

  /// Which way the page reads.
  final TextDirection direction;

  final Map<String, String> _labels;
  final Map<String, String> _errors;
  final Map<String, String> _tips;

  /// What a screen reader says for [key].
  String label(String key) => _labels[key] ?? _tips[key] ?? key;

  /// The tooltip for [key]: one word.
  String tip(String key) => _tips[key] ?? label(key);

  /// The message for the error [code].
  String error(String code) => _errors[code] ?? _errors['server'] ?? code;
}

/// The language to start with: the stored one, else the first one the browser
/// reads, else English.
String pickLocale(List<String> available, String? stored, List<String> reads) {
  if (available.contains(stored)) return stored!;
  for (final tag in reads) {
    final base = tag.toLowerCase().split('-').first;
    if (available.contains(base)) return base;
  }
  return available.contains('en') ? 'en' : available.firstOrNull ?? 'en';
}

/// Loads the interface languages from the server and keeps the chosen one.
class WordsKeeper extends ValueNotifier<Words> {
  /// Creates a keeper that starts without words.
  new(this._http, this._browser) : super(const Words());

  static const _key = 'draft-studio.ui-locale';

  final http.Client _http;
  final Browser _browser;
  bool _closed = false;
  final Completer<void> _loaded = Completer();

  /// Done once [load] has ended, with words or without.
  Future<void> get loaded => _loaded.future;

  Future<Object?> _get(String path) async =>
      jsonDecode(utf8.decode((await _http.get(Uri.parse(path))).bodyBytes));

  Future<List<String>> _available() async =>
      switch (await _get('/api/locales')) {
        {'locales': final List<Object?> tags} => [...tags.whereType<String>()],
        _ => const [],
      };

  Future<void> _show(String tag) async {
    final words = Words.fromJson(tag, await _get('/locales/$tag.json'));
    if (_closed) return;
    value = words;
    _browser.language(tag, isRtl: words.direction == TextDirection.rtl);
  }

  /// Loads the first language. With the server down the service worker still
  /// has it; without that the labels are their keys.
  Future<void> load() async {
    var available = const <String>[];
    try {
      available = await _available();
    } on Exception {
      // Offline: the stored choice or English comes from the worker's cache.
    }
    final stored = _browser.read(_key);
    try {
      await _show(
        available.isEmpty
            ? stored ?? 'en'
            : pickLocale(available, stored, _browser.languages),
      );
    } on Exception {
      // The keys stand in for the words.
    }
    _loaded.complete();
  }

  /// Goes to the next language and remembers it.
  Future<void> next() async {
    try {
      final all = await _available();
      if (all.isEmpty) return;
      final tag = all[(all.indexOf(value.tag) + 1) % all.length];
      await _show(tag);
      _browser.write(_key, tag);
    } on Exception {
      // The language stays.
    }
  }

  @override
  void dispose() {
    _closed = true;
    super.dispose();
  }
}
