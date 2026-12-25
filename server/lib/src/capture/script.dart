/// The page-side helper installed in every document a capture opens
/// (window.__ds).
///
/// - find(text) / aim(aim) / anchors(text) / around(ref): exact element lookup,
///   scoped and icon-only aims included (script_find.dart, aim.dart), described
///   for policy.dart.
/// - focus(ref): scroll the field (or a label's control) into view, focus it
///   and select
///   its content, so a type step's inserted text replaces what was there.
/// - point(ref): scroll the element into view and hit-test its centre, so a
///   cookie banner or modal never takes a click meant for something else.
/// - mark(marks) / highlight(ref) / clear(): the red overlay
///   (script_mark.dart).
/// - a capture-phase submit listener and a form.submit() wrapper block form
///   submission (GET forms included) unless `allow` is set for a granted step.
library;

import 'package:draft_studio_server/src/capture/script_find.dart';
import 'package:draft_studio_server/src/capture/script_mark.dart';

const _start = r'''

(() => {
  if (window.__ds) return;
  const st = { submits: [], allow: false, refs: [], overlay: null };
  Object.defineProperty(window, '__ds', { value: st });
  const norm = (s) => String(s || '').replace(/\s+/g, ' ').trim().toLowerCase();
  addEventListener('submit', (e) => {
    if (st.allow) return;
    e.preventDefault();
    st.submits.push(String(e.target.action || location.href));
  }, true);
  const nativeSubmit = HTMLFormElement.prototype.submit;
  HTMLFormElement.prototype.submit = function () {
    if (st.allow) return nativeSubmit.call(this);
    st.submits.push(String(this.action || location.href));
  };
  st.takeSubmits = () => st.submits.splice(0);
  const visible = (el) => {
    const r = el.getBoundingClientRect();
    if (!r.width || !r.height) return false;
    const cs = getComputedStyle(el);
    return cs.visibility !== 'hidden' && cs.display !== 'none' && Number(cs.opacity) > 0;
  };
  const CLICKABLE = 'a[href],button,input,select,textarea,summary,label,[role=button],[role=link],' +
    '[role=menuitem],[role=tab],[role=option],[onclick],[contenteditable]';
  const BUTTONS = ['button', 'submit', 'reset', 'image'];
  const labels = (el) => [
    el.innerText, el.getAttribute('aria-label'), el.getAttribute('title'), el.getAttribute('alt'),
    el.tagName === 'INPUT' && BUTTONS.includes((el.type || '').toLowerCase()) ? el.value : '',
    el.getAttribute('placeholder'),
  ];
  const describe = (el, ref) => {
    const tag = el.tagName.toLowerCase();
    const type = (el.getAttribute('type') || '').toLowerCase();
    const field = (tag === 'input' && !BUTTONS.includes(type || 'text')) || tag === 'textarea' ||
      tag === 'select' || el.isContentEditable || (tag === 'label' && !!el.control);
    const control = tag === 'label' && el.control ? el.control : el;
    const secret = control.tagName === 'INPUT' &&
      (control.getAttribute('type') || '').toLowerCase() === 'password';
    const submit = !!el.form && ((tag === 'button' && (type === '' || type === 'submit')) ||
      (tag === 'input' && (type === 'submit' || type === 'image')));
    return {
      ref, tag, field, submit, secret,
      text: String(el.innerText || '').slice(0, 300),
      aria: el.getAttribute('aria-label') || '',
      title: el.getAttribute('title') || '',
      value: tag === 'input' ? String(el.value || '') : '',
    };
  };
''';

const _middle = '''
  st.seen = (text) => !!document.body && norm(document.body.innerText).includes(norm(text));
  st.hasPassword = () => [...document.querySelectorAll('input[type=password]')].some(visible);
  const live = (ref) => {
    const el = st.refs[ref];
    if (!el || !el.isConnected) return null;
    el.scrollIntoView({ block: 'center', inline: 'center', behavior: 'instant' });
    return el;
  };
  st.point = (ref) => {
    const el = live(ref);
    if (!el) return null;
    const r = el.getBoundingClientRect();
    const x = r.left + r.width / 2, y = r.top + r.height / 2;
    const hit = document.elementFromPoint(x, y);
    return { x, y, hit: !!hit && (hit === el || el.contains(hit)) };
  };
  st.focus = (ref) => {
    let el = live(ref);
    if (el && el.tagName === 'LABEL' && el.control) el = el.control;
    if (!el) return false;
    el.focus();
    if (typeof el.select === 'function') el.select();
    else if (el.isContentEditable) document.execCommand('selectAll');
    return document.activeElement === el;
  };
''';

const _end = '''
})()''';

/// The whole helper, evaluated before every expression.
const script = '$_start$find$_middle$mark$_end';
