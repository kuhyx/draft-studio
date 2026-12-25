/// The unsaved copies in the browser (app/lib/src/copy_db.dart), read by a
/// test beside the page.
library;

import 'dart:convert';

/// A promise of all copies, each as `{owner, copy}` with `copy` parsed. Empty
/// while the page has not made the database: this must not make it.
const allCopies = '''
new Promise((ok, no) => {
  const open = indexedDB.open('draft-studio', 1);
  let isNew = false;
  open.onupgradeneeded = () => { isNew = true; open.transaction.abort(); };
  open.onerror = () => isNew ? ok([]) : no(open.error);
  open.onsuccess = () => {
    const all = open.result.transaction('unsaved').objectStore('unsaved')
      .getAll();
    all.onerror = () => no(all.error);
    all.onsuccess = () => {
      open.result.close();
      ok(all.result.map((r) => ({owner: r.owner, copy: JSON.parse(r.copy)})));
    };
  };
})''';

/// One of them holds the text [text].
String keeps(String text) =>
    '$allCopies.then((all) => all.some((r) => r.copy.text === '
    '${jsonEncode(text)}))';
