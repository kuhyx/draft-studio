import 'package:draft_studio_app/src/markdown_links.dart';
import 'package:flutter_test/flutter_test.dart';

// What the page before this one did, asked of its own code; ‹ and › hold the
// selected words.
const _cases = {
  'plain words, whole blocks and whole bold words': {
    'a ‹word› b': true,
    '‹a **b** c›': true,
    '**‹b›**': true,
    '‹**b**›': true,
    '‹`code`› b': true,
    '`a ‹b› c`': true,
    '‹a\n\nb›': true,
    '# ‹a› #': true,
    '‹- a\n- b›': true,
    '```js\nlet ‹a›;\n```': true,
    '    a ‹b›\n\n    c': true,
    '> a ‹b\n> c› d': true,
    '‹a\n===›': true,
    '_‹a *b* c›_ d': true,
    'a_‹b›_c': true,
    '‹***a** b*›': true,
    '> a\n>\n> ‹b›': true,
    '‹> a\n>›': true,
    r'‹a \* b &amp; c›': true,
    'a <!-- ‹b› --> c': true,
  },
  'words across an edge': {
    '*foo**b‹ar*› c': false,
    '*foo**b‹ar›* c': true,
    '# ‹a #›  ': true,
    '# a ‹##›  ': true,
    '‹a **b›** c': true,
    '**a ‹b** c›': false,
    'a `b ‹c` d›': false,
    '‹a\n\nb› c': false,
    '‹- a\n- b›c': false,
    '1‹0. a›': false,
    '`‹`a``›': false,
    '~‹~~\na\n~~~›': false,
    '```\na ‹b\n```› c': true,
    '```‹js\na›\n```': true,
    'a &a‹mp; b›': false,
    r'a \‹* b›': false,
    'a  ‹\nb› c': false,
    'a‹\\\nb› c': true,
    'a\n=‹==\nb›': false,
    '#‹# a›': false,
    '# a ‹#› #': true,
    '* *‹ *\na›': false,
    '    a\n    ‹b\n\nc›': false,
    '> a\n‹>\n› b': false,
    '> ```\n> a\n> ‹b\n\nc›': false,
    '*a ‹**b* c›**': true,
    '<!-- a ‹--> b›': false,
  },
  'links, pictures and addresses, also right beside': {
    '[a ‹b›](c)': false,
    '[a](b)‹c›': false,
    '[‹x›]': false,
    '![‹a›](b)': false,
    '![[‹a›](b)](c)': false,
    '[a](<b c> "t")‹d›': false,
    "[a](b(c)\\) 't' )‹d›": false,
    '[a][‹b›]': false,
    '<http://a.b>‹c›': false,
    '<a@b.cd>‹c›': false,
    'a <?b ‹c› ?>': false,
    '[a]: /b (t)\n‹c›': true,
    '<?a\n‹b›\n?>': false,
    '[a [b](c) ‹d›](e)f': true,
    '![a [b](c) ‹d›](e)': false,
    '![a ![b] ‹d›](e)': false,
  },
  'brackets that make no link': {
    '[‹a›': true,
    'a] ‹b›': true,
    '[] ‹b›': true,
    '[ ]‹b›': true,
    '[a](b‹ c› d': true,
    '[a](‹b› c)': true,
    '![a ‹b›': true,
    '[a]: ‹b› c': true,
    '[a]:\n‹b› c d': true,
  },
  'where HTML begins': {
    '‹<b>a</b>›': false,
    'a <b>‹c›</b>': true,
    'a <b ‹c›="d">e': false,
    'a\n<?‹b›': false,
    '<?b?>\n‹c›': true,
    '<div>\n‹a›\n</div>': false,
    '<!-- ‹a› -->': false,
    'a ‹b <i>c</i>› d': true,
  },
};

void main() {
  _cases.forEach((name, cases) {
    test('a link over selected words: $name', () {
      cases.forEach((marked, isLink) {
        final from = marked.indexOf('‹');
        final to = marked.indexOf('›') - 1;
        final text = marked.replaceAll(RegExp('[‹›]'), '');
        expect(canLink(text, (from, to)), isLink, reason: marked);
      });
    });
  });
}
