/// `tests/e2e/test_permcard.py`: a held request shows its card on a real
/// capture, hovering the card lights the held span, the shot opens large, and
/// allow releases the proposal with the real screenshot.
@Tags(['live'])
library;

import '../capture/support.dart' show Site;
import 'cardenv.dart';

/// `[from, to, lit]` of every held span, by the body mark `spans`.
Future<List<Object?>> spans(Env env) async =>
    (await env.mark('spans'))! as List<Object?>;

void main() {
  final env = useEnv();
  late Site site;
  setUpAll(() async => site = await Site.start());
  tearDownAll(() async => await site.close());

  test('allow on the card releases the proposal with its screenshot', () async {
    final e = env();
    final b = e.b;
    final sent = site.count('POST /api/save');
    final text = 'Otworzyć ${site.base}/index.html i kliknąć „Zapisz”.';
    final id = await heldDraft(e, text);
    final list = (await e.server.get('/api/drafts/$id/held'))! as Draft;
    final [hold as Draft] = list['held']! as List<Object?>;
    final [request as Draft] = hold['requests']! as List<Object?>;
    await b.find('#held-${hold['id']}');
    final shot = request['shot']! as String;
    await b.wait(
      "fetch('$shot').then(r => r.blob()).then(createImageBitmap) "
      '.then(i => i.width > 0)',
      what: 'shot loads',
    );
    await b.find('#enlarge');
    expect(b.requests, contains('${e.base}$shot'));
    expect(await b.all(label: '#imageOff'), isEmpty);
    await b.find('#reasonRequest');
    await b.find('POST ${site.base}/api/save', contains: true);
    final [span as List<Object?>] = await spans(e);
    expect(span.first, hold['id']);
    expect(span.last, isFalse);
    final doc = await e.doc();
    expect(doc.substring(span[1]! as int, span[2]! as int), text);
    await b.hover('#held-${hold['id']}');
    await b.wait(
      "JSON.parse(document.body.dataset.spans ?? '[]')[0]?.[3] === true",
      what: 'span lit',
    );
    await visibleTextOk(e);
    await shoot(e, 'request');

    await b.click('#enlarge');
    await b.find('#close');
    await shoot(e, 'zoom');
    await b.click('#close');
    await b.wait(
      "window.__e2e.find('#close', null, false).length === 0",
      what: 'large view closed',
    );

    await decideCard(e, 'allow');
    await b.wait(
      "JSON.parse(document.body.dataset.hunks ?? '[]').length > 0",
      timeout: 40,
      what: 'released proposal shown',
    );
    expect(site.count('POST /api/save'), sent + 1);
    expect((await e.inserts()).join('|'), contains('(assets/shot-1-'));
    await b.wait('!document.body.dataset.held', what: 'card gone');
    await b.gone('#held-${hold['id']}');
    expect(await spans(e), isEmpty);
  });
}
