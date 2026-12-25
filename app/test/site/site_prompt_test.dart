import 'package:draft_studio_app/src/site/site_prompt.dart';
import 'package:draft_studio_server/src/claude.dart' show Context;
import 'package:draft_studio_server/src/prompts.dart';
import 'package:flutter_test/flutter_test.dart';

Context _context({String instruction = '', String previous = ''}) => Context(
  kind: 'mail',
  lang: 'en',
  brief: 'a party',
  intake: const [],
  text: 'Hi',
  instruction: instruction,
  previous: previous,
);

void main() {
  test('the task says what is asked for', () {
    final c = _context();
    expect(taskFor(SiteCall.intake, c), startsWith('Intake.'));
    expect(taskFor(SiteCall.draft, c), contains('first full draft'));
    expect(taskFor(SiteCall.ask, c), contains('Do not rewrite'));
    expect(taskFor(SiteCall.rewrite, c), contains('reads better'));
    expect(
      taskFor(SiteCall.rewrite, _context(instruction: 'shorter')),
      startsWith('Change the marked span'),
    );
    expect(
      taskFor(SiteCall.rewrite, _context(previous: 'x')),
      allOf(startsWith('Revise'), contains('to read better')),
    );
    expect(
      taskFor(SiteCall.rewrite, _context(previous: 'x', instruction: 'i')),
      contains("the author's comment"),
    );
  });

  test('one message carries the system prompt, context and schema', () {
    for (final call in SiteCall.values) {
      final prompt = fullPrompt(call, _context());
      expect(prompt, startsWith(systemPrompt));
      expect(prompt, contains('a party'));
      expect(prompt, contains('JSON schema'));
    }
  });

  test('a reply is read bare, fenced or with words around it', () {
    const bare = '{"answer": "a"}';
    for (final reply in [
      bare,
      'Sure:\n```json\n$bare\n```\nDone {not json}',
      'Here $bare you go',
    ]) {
      expect(parseReply(SiteCall.ask, reply), {'answer': 'a'});
    }
    expect(parseReply(SiteCall.intake, '{"lang": "pl", "questions": ["q"]}'), {
      'lang': 'pl',
      'questions': ['q'],
    });
    expect(parseReply(SiteCall.draft, '{"text": "t", "subject": "s"}'), {
      'text': 't',
      'subject': 's',
    });
    expect(parseReply(SiteCall.rewrite, '{"replacement": "r"}'), {
      'replacement': 'r',
    });
  });

  test('a reply without what is needed is refused', () {
    for (final (call, reply) in [
      (SiteCall.ask, 'no object'),
      (SiteCall.ask, '{broken}'),
      (SiteCall.ask, '{"answer": 1}'),
      (SiteCall.intake, '{"lang": "en", "questions": "q"}'),
      (SiteCall.intake, '{"lang": "en", "questions": [1]}'),
    ]) {
      expect(() => parseReply(call, reply), throwsFormatException);
    }
  });
}
