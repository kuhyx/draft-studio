/// The phone's prompts: one source with the PC's, copied into the `flutter/`
/// package.
library;

import 'dart:io';

import 'package:draft_studio_server/src/claude.dart';
import 'package:draft_studio_server/src/phoneprompts.dart';
import 'package:draft_studio_server/src/prompts.dart';
import 'package:test/test.dart';

import '../tool/phone_sources.dart' as sources;

Context _ctx({
  String text = 'Dear Ewa, thank you.',
  (int, int)? sel = (5, 8),
  String brief = 'Thank Ewa',
  String instruction = '',
  String previous = '',
  int answers = 1,
}) => Context(
  kind: 'mail',
  lang: 'en',
  brief: brief,
  intake: [
    for (var i = 0; i < answers; i++) {'q': 'When was it?', 'a': 'On Monday'},
  ],
  text: text,
  sel: sel,
  instruction: instruction,
  previous: previous,
);

void main() {
  test('the copies in flutter/ are up to date', () {
    for (final name in sources.shared) {
      expect(
        File('${sources.target}/$name').readAsStringSync(),
        sources.copyOf(name),
        reason: 'run: cd server && dart run tool/phone_sources.dart',
      );
    }
    final held = [
      for (final file in Directory(sources.target).listSync())
        file.uri.pathSegments.last,
    ]..sort();
    expect(held, sources.shared);
  });

  test('the copies need nothing the phone lacks', () {
    final import = RegExp(r"^import '([^']+)'", multiLine: true);
    for (final name in sources.shared) {
      for (final match in import.allMatches(sources.copyOf(name))) {
        final file = match[1]!.replaceFirst(
          'package:draft_studio/src/phone/',
          '',
        );
        expect(sources.shared, contains(file), reason: name);
      }
    }
  });

  test('the phone gets the PC rules, without the screenshots', () {
    for (final prompt in [systemPrompt, phoneSystem]) {
      expect(prompt, startsWith(promptRules));
      expect(prompt, endsWith('\n$promptEnding'));
    }
    expect(phoneSystem, contains("Screenshots need the author's PC"));
    expect(phoneSystem, isNot(contains('captures')));
    expect(phoneSystem, isNot(contains('[[[IMG')));
    for (final schema in [phoneDraftSchema, phoneRewriteSchema]) {
      final fields = schema['properties']! as Map;
      expect(fields.keys, schema['required']);
      expect(fields, isNot(contains('captures')));
      expect((fields['needs_pc'] as Map)['type'], 'boolean');
    }
    final ctx = _ctx(instruction: 'shorter');
    expect(
      phonePrompt(rewriteTask(ctx), ctx),
      'Task: ${rewriteTask(ctx)}\n\n${ctx.render()}',
    );
  });

  group('the small model', () {
    test('reads the marked span and what stands beside it', () {
      final ctx = _ctx(instruction: 'warmer', previous: 'Ewka');
      expect(localPrompt('Change it.', ctx), '''
Task: Change it.

Kind: mail

Language: en

Brief:
Thank Ewa

Answers:
When was it? On Monday

Draft:
Dear $selOpen${'Ewa'}$selClose, thank you.

Your last version:
Ewka

Instruction:
warmer''');
      expect(
        localPrompt('Write.', _ctx(sel: null)),
        contains('Draft:\nDear Ewa, thank you.'),
      );
    });

    test('gets under 1500 tokens, and whole characters', () {
      // One unit off the pairs, so a plain cut would split one.
      final side = 'x${'😀' * 3000}';
      final ctx = _ctx(
        text: '$side${'a' * 700}${side}y',
        sel: (side.length, side.length + 700),
        brief: side,
        previous: 'b' * 500,
        instruction: 'c' * 400,
        answers: 500,
      );
      expect(localFits(ctx), isTrue);
      final prompt = localPrompt(rewriteTask(ctx), ctx);
      expect((localSystem.length + prompt.length) / 3, lessThan(1500));
      expect(prompt, contains('$selOpen${'a' * 700}$selClose'));
      expect(prompt.runes.where((r) => r >= 0xD800 && r < 0xE000), isEmpty);
    });

    test('is not asked when the text would not fit', () {
      expect(localFits(_ctx(text: 'a' * 1300, sel: null)), isFalse);
      expect(localFits(_ctx(text: 'a' * 1300, sel: (0, 1201))), isFalse);
      expect(localFits(_ctx(previous: 'a' * 1200)), isFalse);
      expect(localFits(_ctx(instruction: 'a' * 401)), isFalse);
      expect(localFits(_ctx(text: 'a' * 1300)), isTrue);
    });
  });
}
