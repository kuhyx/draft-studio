// Permission requests: one pending record per refusal, granted or denied once.
import 'dart:io';

import 'package:draft_studio_server/src/capture/partial.dart' as partial;
import 'package:draft_studio_server/src/capture/pending.dart';
import 'package:draft_studio_server/src/capture/spec.dart';
import 'package:draft_studio_server/src/capture/volatile.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/temp.dart';

final Spec spec = parse({
  'url': 'https://x/',
  'name': 'a',
  'steps': [
    {'click': 'Zapłać'},
  ],
});
final Spec three = parse({
  'url': 'https://x/',
  'name': 'a',
  'steps': [
    {'click': 'A'},
    {'click': 'B'},
    {'click': 'C'},
  ],
});

const Request post = ('POST', 'http://x/api');
const Request other = ('POST', 'http://x/other');

String make(
  PendingStore pending, {
  Spec? of,
  int step = 0,
  String reason = 'request',
  List<Request> blocked = const [post],
  List<Grant> grants = const [],
  List<Denial> denials = const [],
}) =>
    pending.create(
          'd',
          of ?? spec,
          step: step,
          reason: reason,
          detail: 'x',
          blocked: blocked,
          grants: grants,
          shot: const [1, 2, 3],
          denials: denials,
        )['id']!
        as String;

void main() {
  late String root;
  late PendingStore pending;

  setUp(() {
    root = tempDir();
    pending = PendingStore(root);
  });

  String first() => make(
    pending,
    reason: 'deny-list',
    blocked: const [],
    grants: [const Grant(5, click: true)],
  );

  test('create lists and serves the shot', () {
    final rid = first();
    final rec = pending.listPending().single;
    expect(rec['id'], rid);
    expect(rec['draftId'], 'd');
    expect(rec['stepText'], 'Zapłać');
    expect(rec['status'], 'pending');
    expect(rec['shot'], '/api/captures/$rid/shot');
    expect(rec['allow'], {'step': 0, 'click': true, 'requests': <Object>[]});
    expect(pending.shot(rid), [1, 2, 3]);
    expect(File(p.join(root, 'captures', '$rid.json')).existsSync(), isTrue);
  });

  test('a grant is used once and carries the other grants', () {
    final rid = first();
    final claim = pending.claim(rid);
    expect(claim.scope, rid); // the first request of a walk names it
    expect(claim.draftId, 'd');
    expect(claim.spec.toJson(), spec.toJson());
    expect(claim.denials, isEmpty);
    expect(claim.sent, isEmpty);
    expect(claim.grants, [
      const Grant(5, click: true),
      const Grant(0, click: true),
    ]);
    expect(claim.allow, claim.grants.last);
    expect(pending.listPending(), isEmpty);
    expect(() => pending.claim(rid), throwsA(isA<NotPending>()));
    expect(() => pending.deny(rid), throwsA(isA<NotPending>()));
  });

  test('a request refusal allows only its requests', () {
    expect(pending.claim(make(pending)).grants, [
      const Grant(0, click: false, requests: [post]),
    ]);
  });

  test('a deny marks the record and hands back the re-run', () {
    final rid = first();
    final claim = pending.deny(rid);
    expect(claim.allow, isNull);
    expect(claim.draftId, 'd');
    expect(claim.sent, isEmpty);
    expect(pending.record(rid)['status'], 'denied');
    expect(pending.listPending(), isEmpty);
    expect(claim.denials, [const Denial(0, click: true)]);
    expect(claim.grants, [const Grant(5, click: true)]);
  });

  test('a denied request is kept for the whole run', () {
    final denials = pending.deny(make(pending)).denials;
    expect(denials, [
      const Denial(0, click: false, requests: [post]),
    ]);
    final second = make(pending, blocked: const [other], denials: denials);
    expect(pending.record(second)['denials'], [denials.single.toJson()]);
    final claim = pending.claim(second);
    expect(claim.denials, denials);
    expect(claim.grants, [
      const Grant(0, click: false, requests: [other]),
    ]);
    final third = make(pending, blocked: const [other], denials: denials);
    expect(pending.deny(third).denials, [
      ...denials,
      const Denial(0, click: false, requests: [other]),
    ]);
  });

  test('a deny after a granted click keeps that click allowed', () {
    const pay = ('POST', 'http://x/pay');
    final rid = make(
      pending,
      blocked: const [pay],
      grants: [const Grant(0, click: true)],
    );
    final claim = pending.deny(rid);
    expect(claim.grants, [const Grant(0, click: true)]);
    expect(claim.denials, [
      const Denial(0, click: false, requests: [pay]),
    ]);
    // A form-submit refusal never allowed the click: nor does denying it.
    const form = ('SUBMIT', 'http://x/f');
    final submit = pending.deny(
      make(pending, reason: 'form-submit', blocked: const [form]),
    );
    expect(submit.grants, isEmpty);
    expect(submit.denials, [
      const Denial(0, click: false, requests: [form]),
    ]);
  });

  test('unknown ids', () {
    first();
    for (final rid in ['nope', '../../etc', '0123456789abcdef']) {
      for (final call in <void Function(String)>[
        pending.claim,
        pending.deny,
        pending.shot,
      ]) {
        expect(() => call(rid), throwsA(isA<RequestNotFound>()), reason: rid);
      }
    }
  });

  test('an empty store', () {
    expect(pending.listPending(), isEmpty);
  });

  test('same step grants merge and later steps carry', () {
    const before = Grant(0, click: false, requests: [('POST', 'http://x/a')]);
    const later = Grant(2, click: true);
    const b = ('POST', 'http://x/b');
    final rid = make(
      pending,
      of: three,
      step: 1,
      blocked: const [b],
      grants: [before, const Grant(1, click: true), later],
    );
    final rec = pending.record(rid);
    expect(rec['allow'], {
      'step': 1,
      'click': true,
      'requests': [
        ['POST', 'http://x/b'],
      ],
    });
    expect(rec['grants'], [later.toJson()]);
    expect(pending.claim(rid).grants, [
      later,
      const Grant(1, click: true, requests: [b]),
    ]);
  });

  test('a resume returns the same claim again and writes nothing', () {
    final rid = make(pending);
    final granted = pending.claim(rid);
    final file = File(p.join(pending.dir, '$rid.json'));
    final text = file.readAsStringSync();
    expect(pending.claim(rid, resume: true).grants, granted.grants);
    expect(file.readAsStringSync(), text);
    // Only the decision that was made can be resumed.
    expect(() => pending.deny(rid, resume: true), throwsA(isA<NotPending>()));
    final denied = make(pending);
    pending.deny(denied);
    expect(pending.deny(denied, resume: true).denials, hasLength(1));
  });

  test('a picked pair that was not blocked leaves the request pending', () {
    final rid = make(pending);
    expect(
      () => pending.claim(rid, picked: const [other]),
      throwsA(isA<partial.NotBlocked>()),
    );
    expect(pending.record(rid)['status'], 'pending');
    final claim = pending.claim(rid, picked: const [post]);
    expect(claim.allow!.requests, [
      post,
      ('OPTIONS', post.$2),
    ]); // its preflight rides
    expect(claim.denials, isEmpty);
  });

  test('a partial claim denies the rest', () {
    final rid = make(pending, blocked: const [post, other]);
    final claim = pending.claim(rid, picked: const [post]);
    expect(claim.allow!.requests, contains(post));
    expect(claim.denials.single.requests, contains(other));
  });

  test('a spent write is journalled into the record and every claim', () {
    final rid = make(pending);
    pending
      ..claim(rid)
      ..spend(rid, post)
      ..spend(rid, other);
    expect(pending.record(rid)['sent'], [
      ['POST', 'http://x/api'],
      ['POST', 'http://x/other'],
    ]);
    expect(pending.claim(rid, resume: true).sent, [post, other]);
    expect(
      () => pending.spend('0123456789abcdef', post),
      throwsA(isA<RequestNotFound>()),
    );
  });

  test('records written before scopes and denials still work', () {
    final rid = make(pending);
    final rec = pending.record(rid)
      ..remove('scope')
      ..remove('denials')
      ..remove('announces');
    File(p.join(pending.dir, '$rid.json')).writeAsStringSync(encode(rec));
    File(p.join(pending.dir, '.half.json')).writeAsStringSync('{');
    expect(pending.listPending().single['announces'], [null]);
    final claim = pending.claim(rid);
    expect(claim.scope, rid);
    expect(claim.denials, isEmpty);
  });

  test('the list is oldest first and shows each pair once', () {
    final a = make(pending, blocked: const [post, post]);
    final b = make(pending);
    for (final (rid, created) in [(a, 20), (b, 10)]) {
      final rec = pending.record(rid)..['created'] = created;
      File(p.join(pending.dir, '$rid.json')).writeAsStringSync(encode(rec));
    }
    final listed = pending.listPending();
    expect([for (final rec in listed) rec['id']], [b, a]);
    expect(listed.last['blocked'], [
      ['POST', 'http://x/api'],
    ]);
  });

  test('the folder is 0700 on create', () {
    int mode() => Directory(pending.dir).statSync().mode & 0x1FF;
    first();
    expect(mode(), 0x1C0);
    Process.runSync('chmod', ['755', pending.dir]);
    first();
    expect(mode(), 0x1C0);
  });

  test('a fix run keeps the scope of its walk', () {
    final rid =
        pending.create(
              'd',
              spec,
              step: 0,
              reason: 'request',
              detail: 'x',
              blocked: const [post],
              grants: const [],
              shot: const [],
              scope: 'walk1',
            )['id']!
            as String;
    expect(pending.claim(rid).scope, 'walk1');
  });
}
