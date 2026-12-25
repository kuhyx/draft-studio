/// The script every test page carries: finds controls in Flutter's semantics
/// tree, since the page itself is a canvas.
library;

/// Installed before the page's own scripts as `window.__e2e`.
const semanticsProbe = '''
window.__e2e = {
  all() {
    const roots = [document, ...[...document.querySelectorAll('*')]
      .filter(e => e.shadowRoot).map(e => e.shadowRoot)];
    return roots.flatMap(r => [...r.querySelectorAll(
      'flt-semantics, flt-semantics input, flt-semantics textarea')]);
  },
  name(e) {
    const label = e.getAttribute('aria-label');
    if (label !== null) return label.trim();
    return [...e.childNodes]
      .filter(c => !String(c.nodeName).startsWith('FLT-SEMANTICS') &&
        !['INPUT', 'TEXTAREA'].includes(c.nodeName))
      .map(c => c.textContent).join('').trim();
  },
  role(e) {
    if (e.tagName === 'INPUT') return e.type === 'file' ? 'file' : 'textbox';
    if (e.tagName === 'TEXTAREA') return 'textbox';
    return e.getAttribute('role') ??
      (e.hasAttribute('flt-tappable') ? 'button' : '');
  },
  find(label, role, contains) {
    return this.all().filter(e => {
      if (role !== null && this.role(e) !== role) return false;
      if (label === null) return true;
      if (label.startsWith('#')) {
        const own = e.closest('[flt-semantics-identifier]');
        const id = own === e || e.tagName !== 'FLT-SEMANTICS'
          ? own?.getAttribute('flt-semantics-identifier') : null;
        return contains ? !!id?.startsWith(label.slice(1))
          : id === label.slice(1);
      }
      const name = this.name(e);
      return contains ? name.includes(label) : name === label;
    }).filter(e => {
      const r = e.getBoundingClientRect();
      return r.width > 0 && r.height > 0;
    });
  },
  info(e) {
    const r = e.getBoundingClientRect();
    return {name: this.name(e), role: this.role(e), value: e.value ?? null,
      id: e.getAttribute('flt-semantics-identifier') ?? '',
      x: r.x, y: r.y, w: r.width, h: r.height,
      disabled: e.getAttribute('aria-disabled') === 'true' || !!e.disabled,
      checked: e.getAttribute('aria-checked') === 'true'};
  },
  focused() {
    let e = document.activeElement;
    while (e?.shadowRoot?.activeElement) e = e.shadowRoot.activeElement;
    return e;
  },
  file(f) {
    return new File([Uint8Array.from(atob(f.data), c => c.charCodeAt(0))],
      f.name, {type: f.type});
  },
  give(kind, files, x, y) {
    const data = new DataTransfer();
    for (const f of files) data.items.add(this.file(f));
    const at = {bubbles: true, cancelable: true, composed: true};
    if (kind === 'paste') {
      (this.focused() ?? document.body).dispatchEvent(
        new ClipboardEvent('paste', {...at, clipboardData: data}));
      return;
    }
    const target = document.elementFromPoint(x, y) ?? document.body;
    for (const type of ['dragenter', 'dragover', 'drop']) {
      target.dispatchEvent(new DragEvent(type,
        {...at, clientX: x, clientY: y, dataTransfer: data}));
    }
  },
};
''';
