"""The page helper's red overlay (spliced into script.py's window.__ds, its helpers in scope).

- mark([{ref, label?, shape?}]): one fixed SVG over the viewport that ignores the
  pointer. Per mark: a red outline (shape "box", padded rounded rect) or an
  ellipse ("circle") around the element, a thick arrow from the viewport's
  middle side onto it, and the label (white on red, bold) at the arrow's tail.
  One mark is scrolled to the middle as before; several are scrolled so that
  their union is centred when it fits on screen (else the first is centred).
- highlight(ref): mark([{ref}]), the single box and arrow of before.
- clear(): remove the overlay, before the page is used again.
"""

MARK = r"""
  st.clear = () => { if (st.overlay) st.overlay.remove(); st.overlay = null; };
  const ns = 'http://www.w3.org/2000/svg', red = 'rgb(255,0,0)';
  const make = (tag, attrs) => {
    const n = document.createElementNS(ns, tag);
    for (const [k, v] of Object.entries(attrs)) n.setAttribute(k, String(v));
    return n;
  };
  const clamp = (v, lo, hi) => Math.min(Math.max(v, lo), hi);
  const drawOne = (svg, el, m) => {
    const r = el.getBoundingClientRect(), pad = 6;
    const box = { l: r.left - pad, t: r.top - pad, w: r.width + 2 * pad, h: r.height + 2 * pad };
    const dx = box.l + box.w / 2 > innerWidth / 2 ? -1 : 1, dy = box.t + box.h / 2 > innerHeight / 2 ? -1 : 1;
    let tip;
    if (m.shape === 'circle') {
      const cx = box.l + box.w / 2, cy = box.t + box.h / 2;
      const rx = box.w / 2 * 1.3 + 8, ry = Math.max(box.h / 2 * 1.4 + 8, 22);
      svg.append(make('ellipse', { cx, cy, rx, ry, fill: 'none', stroke: red, 'stroke-width': 5 }));
      tip = { x: cx + dx * (rx * Math.SQRT1_2 + 4), y: cy + dy * (ry * Math.SQRT1_2 + 4) };
    } else {
      svg.append(make('rect', { x: box.l, y: box.t, width: box.w, height: box.h, rx: 6, fill: 'none',
        stroke: red, 'stroke-width': 4 }));
      tip = { x: dx < 0 ? box.l - 4 : box.l + box.w + 4, y: dy < 0 ? box.t - 4 : box.t + box.h + 4 };
    }
    const from = { x: clamp(tip.x + dx * 110, 12, innerWidth - 12),
      y: clamp(tip.y + dy * 110, 12, innerHeight - 12) };
    const a = Math.atan2(tip.y - from.y, tip.x - from.x), head = 24;
    svg.append(make('line', { x1: from.x, y1: from.y, x2: tip.x - Math.cos(a) * head * 0.6,
      y2: tip.y - Math.sin(a) * head * 0.6, stroke: red, 'stroke-width': 6, 'stroke-linecap': 'round' }));
    const wing = (s) => `${tip.x - head * Math.cos(a + s)},${tip.y - head * Math.sin(a + s)}`;
    svg.append(make('polygon', { points: `${tip.x},${tip.y} ${wing(0.45)} ${wing(-0.45)}`, fill: red }));
    if (!m.label) return;
    const text = make('text', { fill: 'white', 'font-size': 22, 'font-weight': 700,
      'font-family': 'system-ui, sans-serif', 'dominant-baseline': 'central', 'text-anchor': 'middle' });
    text.textContent = m.label;
    const badge = make('rect', { rx: 8, fill: red });
    svg.append(badge, text);
    const tw = text.getComputedTextLength(), bw = tw + 28, bh = 38;
    const bx = clamp(from.x - bw / 2 + dx * bw / 2, 4, innerWidth - bw - 4);
    const by = clamp(from.y - bh / 2 + dy * bh / 2, 4, innerHeight - bh - 4);
    const place = { x: bx, y: by, width: bw, height: bh };
    for (const [k, v] of Object.entries(place)) badge.setAttribute(k, String(v));
    text.setAttribute('x', String(bx + bw / 2));
    text.setAttribute('y', String(by + bh / 2));
  };
  st.mark = (marks) => {
    st.clear();
    const els = marks.map((m) => (st.refs[m.ref] && st.refs[m.ref].isConnected ? st.refs[m.ref] : null));
    if (els.some((el) => !el)) return false;
    live(marks[0].ref);
    if (els.length > 1) {
      const rs = els.map((el) => el.getBoundingClientRect());
      const top = Math.min(...rs.map((r) => r.top)), bottom = Math.max(...rs.map((r) => r.bottom));
      const middle = (top + bottom) / 2 - innerHeight / 2;
      if (bottom - top < innerHeight - 40) scrollBy({ top: middle, behavior: 'instant' });
    }
    const svg = make('svg', { width: innerWidth, height: innerHeight, 'data-ds-overlay': '1' });
    svg.style.cssText = 'position:fixed;left:0;top:0;z-index:2147483647;pointer-events:none';
    document.documentElement.append(svg);
    st.overlay = svg;
    marks.forEach((m, i) => drawOne(svg, els[i], m));
    return new Promise((ok) => requestAnimationFrame(() => requestAnimationFrame(() => ok(true))));
  };
  st.highlight = (ref) => st.mark([{ ref }]);
"""
