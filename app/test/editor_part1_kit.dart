import 'dart:convert';

import 'package:design_system/testing.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'support/fake_browser.dart';
import 'support/page.dart';

/// A server that holds one draft and takes what part 1 sends.
class OneDraft {
  new({this.kind = 'mail', this.phase = 'editing'});

  final String kind;
  String phase;
  String to = '';
  String subject = 'Hello';
  String lang = 'en';
  String toAuthor = 'you';
  String subjectAuthor = 'claude';
  String text = '**hi**';
  bool approved = false;
  int version = 1;
  List<Object?> intake = [];
  String? gmailId;

  /// What each POST carried, by path.
  final Map<String, Object?> posted = {};

  Map<String, Object?> get state => {
    'meta': {
      'id': 'a',
      'kind': kind,
      'version': version,
      'to': to,
      'subject': subject,
      'toAuthor': toAuthor,
      'subjectAuthor': subjectAuthor,
      'lang': lang,
      'phase': phase,
      'brief': '',
      'intake': intake,
      'asks': <Object?>[],
      'gmailDraftId': ?gmailId,
    },
    'text': text,
    'claude': <Object?>[],
    'approved': approved,
    'proposals': <Object?>[],
  };

  Object? _post(http.Request request) =>
      posted[request.url.path] = jsonDecode(request.body);

  late final PageServer server = PageServer({
    '/api/open': (_) => state,
    '/api/drafts/a': (_) => state,
    '/api/drafts/a/save': (request) {
      final patch = _post(request)! as Map<String, Object?>;
      to = patch['to'] as String? ?? to;
      subject = patch['subject'] as String? ?? subject;
      lang = patch['lang'] as String? ?? lang;
      version++;
      return state;
    },
    '/api/drafts/a/approve': (request) {
      _post(request);
      approved = true;
      return state;
    },
    '/api/drafts/a/unapprove': (request) {
      _post(request);
      approved = false;
      return state;
    },
    '/api/drafts/a/gmail': (request) {
      _post(request);
      gmailId = 'g1';
      return {'id': 'g1'};
    },
    '/api/drafts/a/brief': (request) {
      _post(request);
      phase = 'intake';
      intake = [
        {'q': 'For whom?', 'a': null, 'round': 1},
      ];
      return state;
    },
    '/api/drafts/a/intake': (request) {
      _post(request);
      return state;
    },
    '/api/drafts/a/export.pdf': (_) => http.Response.bytes(
      [37, 80],
      200,
      headers: {'content-disposition': 'attachment; filename="Hello.pdf"'},
    ),
  });
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
}

Future<FakeBrowser> show(
  WidgetTester tester,
  OneDraft draft, {
  Size size = const Size(1280, 800),
}) async {
  final browser = FakeBrowser();
  await pumpPage(
    tester,
    browser: browser,
    server: draft.server,
    at: '/d/?id=a',
    size: size,
  );
  await settle(tester);
  return browser;
}

Future<void> leave(WidgetTester tester) async {
  // Every state a test ends in holds WCAG 2.2 AAA.
  await expectWcagAaa(tester);
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 10));
}

Finder button(String label) => find.bySemanticsIdentifier(label);

Future<void> press(WidgetTester tester, String label) async {
  await tester.tap(button(label));
  await settle(tester);
}
