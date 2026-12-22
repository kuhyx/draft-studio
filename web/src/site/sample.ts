/** The draft an empty browser starts with: invented, says so, and has one pending change to try. */
import type { Record_ } from './store'
import { add, empty } from './proposals'

const EN = {
  subject: 'Sample: the garden meetup',
  text: `Hi all,

This is a sample draft, invented to show how the editor works. Nobody will receive it.

We are going to have a meeting in the community garden on Saturday. It would be really very nice if everybody could maybe bring something to eat.

See you there`,
  span: 'We are going to have a meeting in the community garden on Saturday. It would be really very nice if everybody could maybe bring something to eat.',
  replacement: 'We meet in the community garden on Saturday at noon. Please bring a dish to share.',
}

const PL = {
  subject: 'Przykład: spotkanie w ogrodzie',
  text: `Cześć wszystkim,

To jest przykładowy szkic, wymyślony, żeby pokazać, jak działa edytor. Nikt go nie dostanie.

Będziemy mieli w sobotę spotkanie w ogrodzie społecznym. Byłoby naprawdę bardzo miło, gdyby każdy mógł może przynieść coś do jedzenia.

Do zobaczenia`,
  span: 'Będziemy mieli w sobotę spotkanie w ogrodzie społecznym. Byłoby naprawdę bardzo miło, gdyby każdy mógł może przynieść coś do jedzenia.',
  replacement: 'Spotykamy się w sobotę w południe w ogrodzie społecznym. Przynieście, proszę, coś do podziału.',
}

export function sample(language: string, ts: number): Record_ {
  const pl = language.toLowerCase().startsWith('pl')
  const s = pl ? PL : EN
  const from = s.text.indexOf(s.span)
  const meta: Record_['meta'] = {
    id: '5a3b1e000001',
    kind: 'mail',
    lang: pl ? 'pl' : 'en',
    to: '',
    subject: s.subject,
    toAuthor: 'you',
    subjectAuthor: 'you',
    gmailDraftId: '',
    brief: '',
    intake: [],
    phase: 'editing',
    asks: [],
    claude: [],
    version: 0,
    updated: ts,
  }
  const history = [{ v: 0, ts, type: 'create', text: s.text, claude: [] }]
  const { data } = add(empty(), from, from + s.span.length, s.replacement, [], s.span)
  return { meta, text: s.text, history, prop: data }
}
