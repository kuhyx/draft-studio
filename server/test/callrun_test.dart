/// callrun: the detached process that runs one journaled Claude call.
library;

import 'dart:convert';
import 'dart:io';

import 'package:draft_studio_server/src/callio.dart';
import 'package:draft_studio_server/src/callrun.dart' as callrun;
import 'package:draft_studio_server/src/claude.dart';
import 'package:draft_studio_server/src/claude_fake.dart';
import 'package:draft_studio_server/src/errors.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/claude_ctx.dart';
import 'support/temp.dart';

final Context _ctx = ctx(brief: 'b', text: 'one two three four', sel: (0, 3));

String _callDir(String method, [Json extra = const {}]) {
  final cdir = p.join(tempDir(), 'call-0');
  Directory(cdir).createSync();
  writeJson(p.join(cdir, 'call.json'), {
    'method': method,
    'ctx': ctxToJson(_ctx),
    ...extra,
  });
  return cdir;
}

Json _resultOf(String cdir) => readJson(p.join(cdir, 'result.json'))! as Json;

final class _Broken extends FakeClaude {
  @override
  Future<String> ask(Context ctx) async => throw const ClaudeError('no answer');
}

void main() {
  setUp(ownEnvironment);

  Future<Json> run(String cdir, {Claude Function()? factory}) async {
    expect(await callrun.main([cdir], factory: factory ?? FakeClaude.new), 0);
    return _resultOf(cdir);
  }

  test('runs the method and writes pid and result', () async {
    final cdir = _callDir('ask');
    expect(await run(cdir), {'ok': true, 'value': "[en] About 'one': "});
    final [id, begun] = File(p.join(cdir, 'pid')).readAsStringSync().split(' ');
    expect(id, '$pid');
    expect(begun, '${callrun.procStart(pid)}');
  });

  test('every method runs', () async {
    for (final method in ['intake', 'draft', 'rewrite']) {
      expect((await run(_callDir(method)))['ok'], isTrue, reason: method);
    }
  });

  test('fix_capture gets its extra arguments', () async {
    final cdir = _callDir('fix_capture', {
      'capture': {
        'steps': [
          {'text': 'Zapisz'},
        ],
        'highlight': {'text': 'Zapisz'},
      },
      'error': {
        'text': 'zapisz',
        'seen': ['Zapisz'],
      },
    });
    final value = (await run(cdir))['value']! as Json;
    expect(value['steps'], [
      {'text': 'Zapisz'},
    ]);
  });

  test('a claude failure is a result, not a crash', () async {
    expect(await run(_callDir('ask'), factory: _Broken.new), {
      'ok': false,
      'error': 'no answer',
    });
  });

  test('any other failure is named in the result', () async {
    final out = await run(
      _callDir('ask'),
      factory: () => throw const KeyError('HOME'),
    );
    expect(out['error'], contains('KeyError'));
  });

  test('a method off the list is refused', () async {
    expect((await run(_callDir('__init__')))['ok'], isFalse);
  });

  test('a missing call file still ends in a result', () async {
    expect((await run(tempDir()))['ok'], isFalse);
  });

  test('context round trips', () {
    for (final context in [
      ctx(
        kind: 'mail',
        intake: [
          {'q': 'q', 'a': 'a'},
        ],
        sel: (1, 2),
        assets: ['a.png'],
      ),
      ctx(lang: '', brief: '', text: ''),
    ]) {
      final json = ctxToJson(context);
      final back = ctxFromJson(jsonDecode(jsonEncode(json)) as Json);
      expect(ctxToJson(back), json);
      expect(back.sel, context.sel);
    }
  });

  test('the selection is stored in code points, as Python stored it', () {
    final context = ctx(text: 'a 🐈 cat', sel: (5, 8));
    final json = ctxToJson(context);
    expect(json['sel'], [4, 7]);
    expect(ctxFromJson(json).sel, (5, 8));
  });

  test('a missing process has no start time', () {
    expect(callrun.procStart((1 << 22) + 12345), isNull);
  });
}
