/// The draft an empty browser starts with: invented, says so, and has one
/// pending change to try.
library;

// The server package has no public library; the demo shares its pure modules.
// ignore_for_file: implementation_imports

import 'package:draft_studio_app/src/site/site_drafts.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/proposals.dart' as proposals;

/// The id of the sample draft.
const sampleId = '5a3b1e000001';

typedef _Sample = ({
  String subject,
  String span,
  String replacement,
  String text,
});

const _enSpan =
    'We are going to have a meeting in the community garden on Saturday. It '
    'would be really very nice if everybody could maybe bring something to '
    'eat.';

const _plSpan =
    'Będziemy mieli w sobotę spotkanie w ogrodzie społecznym. Byłoby naprawdę '
    'bardzo miło, gdyby każdy mógł może przynieść coś do jedzenia.';

const _Sample _en = (
  subject: 'Sample: the garden meetup',
  span: _enSpan,
  replacement:
      'We meet in the community garden on Saturday at noon. Please bring a '
      'dish to share.',
  text:
      'Hi all,\n\nThis is a sample draft, invented to show how the editor '
      'works. Nobody will receive it.\n\n$_enSpan\n\nSee you there',
);

const _Sample _pl = (
  subject: 'Przykład: spotkanie w ogrodzie',
  span: _plSpan,
  replacement:
      'Spotykamy się w sobotę w południe w ogrodzie społecznym. Przynieście, '
      'proszę, coś do podziału.',
  text:
      'Cześć wszystkim,\n\nTo jest przykładowy szkic, wymyślony, żeby pokazać, '
      'jak działa edytor. Nikt go nie dostanie.\n\n$_plSpan\n\nDo zobaczenia',
);

/// The sample record at time [ts], Polish when [language] is.
Json sampleRecord(String language, double ts) {
  final polish = language.toLowerCase().startsWith('pl');
  final s = polish ? _pl : _en;
  final from = s.text.indexOf(s.span);
  final record = newRecord(
    {
      ...newMeta(sampleId, 'mail', ts),
      'lang': polish ? 'pl' : 'en',
      'subject': s.subject,
      'subjectAuthor': 'you',
      'phase': 'editing',
    },
    ts,
    text: s.text,
  );
  return record
    ..['prop'] = proposals
        .add(
          proposals.empty(),
          from,
          from + s.span.length,
          s.replacement,
          revises: const [],
          span: s.span,
        )
        .data;
}
