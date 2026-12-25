/// Flow 3 (`tests/e2e/test_flow_locale.py`): what needs only the list page.
@Tags(['live'])
library;

import 'dart:io';

import 'package:path/path.dart' as p;

import 'env.dart';

void main() {
  final env = useEnv();

  test('c18 delete moves the draft to trash', () async {
    final Env(:b, :base, :server) = env();
    for (final kind in ['mail', 'text', 'text']) {
      await server.post('/api/drafts', {'kind': kind});
    }
    await b.goto('$base/');
    const rows = "window.__e2e.find('#open-', null, true)";
    await b.wait('$rows.length === 3');
    final row = await b.find('#open-', contains: true);
    final victim = row.id.substring('open-'.length);
    // The trash button lying on that row, whatever the order in the tree.
    final trash = (await b.all(label: '#delete'))
        .singleWhere((n) => n.y >= row.y && n.y + n.h <= row.y + row.h);
    await b.clickAt(trash.x + trash.w / 2, trash.y + trash.h / 2);
    await b.wait('$rows.length === 2');
    expect(await b.all(label: '#open-$victim'), isEmpty);
    final trashed = Directory(p.join(server.data, 'trash'))
        .listSync()
        .where((e) => p.basename(e.path).startsWith(victim))
        .toList();
    expect(trashed, isNotEmpty);
    expect(File(p.join(trashed.first.path, 'draft.md')).existsSync(), isTrue);
    await b.screenshot('c18-list');
  });
}
