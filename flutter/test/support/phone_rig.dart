/// A PC and a phone for the tests of the way over the phone.
library;

import 'package:draft_studio/draft_studio.dart';
import 'package:draft_studio/src/draft_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phone_claude/phone_claude.dart';
import 'package:phone_claude/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'editor_screen.dart' hide seed;
import 'fake_server.dart';

const text = 'one two three';
const mail = DraftSeed(key: 'a/b', text: text, to: 'x@y.z', subject: 'Hello');
const blank = DraftSeed(key: 'c/d', text: '', isMail: true);
const two = (4, 7);

late SharedPreferences prefs;
late FakeServer pc;
late FakePhoneClaude phone;
late DateTime now;

/// What the phone says, by the field that its schema asks for.
Map<String, Object?> said = {};

PhoneAnswer answerFor(PhoneAsk ask, {String engine = 'claude'}) {
  final names = (ask.schema!['properties']! as Map).keys;
  return PhoneAnswer(
    data: {for (final name in names) '$name': said[name]},
    engine: engine,
  );
}

Future<DraftSession> open({
  DraftSeed seed = mail,
  PhoneWriter? writer,
  bool without = false,
}) async {
  final session = DraftSession(
    seed: seed,
    prefs: prefs,
    clock: () => now,
    phone: without ? null : writer ?? PhoneWriter(phone: phone),
  );
  await session.connect(pc.api);
  addTearDown(session.dispose);
  return session;
}

void cut() => pc.before = (_, _) => throw off;

void mend() {
  pc
    ..before = null
    ..after = null;
}

int handed() => pc.calls.where((path) => path.endsWith('/phone')).length;

/// A new PC and a new phone before each test.
void setUpPhone() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    pc = FakeServer();
    server = pc;
    link = FakeLink(pc);
    now = DateTime(2026, 12, 27, 12);
    said = {
      'answer': 'Because.',
      'replacement': '2',
      'needs_pc': false,
      'lang': 'en',
      'questions': <Object?>[],
      'text': 'Dear Jan.',
      'subject': 'About May',
    };
    phone = FakePhoneClaude(onAsk: answerFor);
  });
}
