/// The page helper's red overlay (spliced into script.dart's window.__ds, its
/// helpers in scope).
///
/// - mark([{ref, label?, shape?}]): one fixed SVG over the viewport that
///   ignores the
///   pointer. Per mark: a red outline (shape "box", padded rounded rect) or an
///   ellipse ("circle") around the element, a thick arrow onto it, and the
///   label
///   (white on red, bold) at the arrow's tail.
///   One mark is scrolled to the middle as before; several are scrolled so that
///   their union is centred when it fits on screen (else the first is centred).
/// - Where each arrow comes from (kuhy, 2026-12-04: "lets not be sloppy"; two
///   arrows
///   crossed on the Google "Ktoś inny może zarządzać" shot, and a label hid a
///   line of the
///   pkt.pl consents): every mark tries 8 directions at 3 lengths and takes the
///   cheapest
///   (`place`): a label on a mark, another label, or an arrow crossing another
///   arrow or
///   passing through another mark costs most; a label over the page's text,
///   form
///   controls or pictures (`content`) costs by the share it hides; an arrow
///   over text a
///   little; a label pushed in at the viewport's edge by the distance. Ties
///   keep the old
///   arrow, from the viewport's middle side, at the old length. Marks are
///   placed in order,
///   then each is placed again against all the others (two rounds).
/// - highlight(ref): mark([{ref}]), the single box and arrow of before.
/// - clear(): remove the overlay, before the page is used again.
library;

/// `__ds.mark`, `highlight` and `clear`.
const mark = r'''

  st.clear = () => { if (st.overlay) st.overlay.remove(); st.overlay = null; };
  const ns = 'http://www.w3.org/2000/svg', red = 'rgb(255,0,0)';
  const make = (tag, attrs) => {
    const n = document.createElementNS(ns, tag);
    for (const [k, v] of Object.entries(attrs)) n.setAttribute(k, String(v));
    return n;
  };
  const clamp = (v, lo, hi) => Math.min(Math.max(v, lo), hi);
  const rect = (l, t, w, h) => ({ l, t, r: l + w, b: t + h });
  const grow = (a, d) => ({ l: a.l - d, t: a.t - d, r: a.r + d, b: a.b + d });
  const area = (a, b) => Math.max(0, Math.min(a.r, b.r) - Math.max(a.l, b.l))
    * Math.max(0, Math.min(a.b, b.b) - Math.max(a.t, b.t));
  const inside = (p, a) => p.x > a.l && p.x < a.r && p.y > a.t && p.y < a.b;
  const along = (p, q, n) => Array.from({ length: n + 1 }, (_, k) => ({
    x: p.x + (q.x - p.x) * k / n, y: p.y + (q.y - p.y) * k / n }));
  const through = (p, q, a) => along(p, q, 24).some((pt) => inside(pt, a));
  const side = (u, v, w) => (v.x - u.x) * (w.y - u.y) - (v.y - u.y) * (w.x - u.x);
  const gap = (p, a, b) => {  // distance from point p to segment a-b
    const vx = b.x - a.x, vy = b.y - a.y;
    const k = clamp(((p.x - a.x) * vx + (p.y - a.y) * vy) / (vx * vx + vy * vy || 1), 0, 1);
    return Math.hypot(p.x - a.x - k * vx, p.y - a.y - k * vy);
  };
  // two arrows cross, or touch: heads meeting at one point read as a cross too (closer than 20 px)
  const cross = (p, q, a, b) => (side(p, q, a) * side(p, q, b) < 0 && side(a, b, p) * side(a, b, q) < 0)
    || Math.min(gap(p, a, b), gap(q, a, b), gap(a, p, q), gap(b, p, q)) < 20;
  const content = () => {  // what a label should not hide: visible text, controls, pictures
    const out = [], W = innerWidth, H = innerHeight, range = document.createRange();
    const keep = (r) => {
      if (r.width > 0 && r.height > 0 && r.bottom > 0 && r.right > 0 && r.top < H && r.left < W)
        out.push({ l: r.left, t: r.top, r: r.right, b: r.bottom });
    };
    const walk = document.createTreeWalker(document.body || document.documentElement, NodeFilter.SHOW_TEXT);
    for (let n = walk.nextNode(), i = 0; n && i < 20000 && out.length < 3000; n = walk.nextNode(), i++) {
      if (!n.data.trim()) continue;
      range.selectNodeContents(n);
      for (const r of range.getClientRects()) keep(r);
    }
    for (const el of document.querySelectorAll('input,select,textarea,button,img,video,canvas')) {
      const r = el.getBoundingClientRect();
      if (r.width * r.height < W * H / 4) keep(r);
    }
    return out;
  };
  const geometry = (el, m) => {
    const r = el.getBoundingClientRect(), pad = 6;
    const box = { l: r.left - pad, t: r.top - pad, w: r.width + 2 * pad, h: r.height + 2 * pad };
    const cx = box.l + box.w / 2, cy = box.t + box.h / 2, circle = m.shape === 'circle';
    const rx = box.w / 2 * 1.3 + 8, ry = Math.max(box.h / 2 * 1.4 + 8, 22);
    const zone = circle ? rect(cx - rx, cy - ry, 2 * rx, 2 * ry) : rect(box.l, box.t, box.w, box.h);
    const dx = cx > innerWidth / 2 ? -1 : 1, dy = cy > innerHeight / 2 ? -1 : 1;
    return { box, cx, cy, rx, ry, circle, zone, dx, dy };
  };
  const candidates = (g, bw, bh) => {
    const dirs = [[g.dx, g.dy], [g.dx, -g.dy], [-g.dx, g.dy], [-g.dx, -g.dy],
      [g.dx, 0], [-g.dx, 0], [0, g.dy], [0, -g.dy]];
    const out = [];
    dirs.forEach(([dx, dy], rank) => [110, 170, 240].forEach((len) => {
      const k = dx && dy ? Math.SQRT1_2 : 1, { box } = g;
      const tip = g.circle ? { x: g.cx + dx * (g.rx * k + 4), y: g.cy + dy * (g.ry * k + 4) }
        : { x: dx < 0 ? box.l - 4 : dx > 0 ? box.l + box.w + 4 : g.cx,
            y: dy < 0 ? box.t - 4 : dy > 0 ? box.t + box.h + 4 : g.cy };
      const from = { x: clamp(tip.x + dx * len, 12, innerWidth - 12),
        y: clamp(tip.y + dy * len, 12, innerHeight - 12) };
      let badge = null, shift = 0;
      if (bw) {
        const ux = from.x - bw / 2 + dx * bw / 2, uy = from.y - bh / 2 + dy * bh / 2;
        const bx = clamp(ux, 4, innerWidth - bw - 4), by = clamp(uy, 4, innerHeight - bh - 4);
        badge = rect(bx, by, bw, bh);
        shift = Math.abs(bx - ux) + Math.abs(by - uy);
      }
      out.push({ dx, dy, rank, len, tip, from, badge, shift });
    }));
    return out;
  };
  const cost = (c, i, geos, others, text) => {
    let s = c.rank * 4 + (c.len - 110) / 8 + c.shift * 2;
    if (Math.hypot(c.tip.x - c.from.x, c.tip.y - c.from.y) < 50) s += 500;  // squashed at the edge
    geos.forEach((g, j) => {
      if (j !== i && through(c.from, c.tip, g.zone)) s += 400;
      if (c.badge && area(grow(c.badge, 6), g.zone) > 0) s += 1000;
    });
    for (const o of others) {
      if (cross(c.from, c.tip, o.from, o.tip)) s += 800;
      if (o.badge && through(c.from, c.tip, grow(o.badge, 4))) s += 600;
      if (c.badge && through(o.from, o.tip, grow(c.badge, 4))) s += 600;
      if (c.badge && o.badge && area(grow(c.badge, 8), o.badge) > 0) s += 1000;
    }
    if (c.badge) {
      const hidden = text.reduce((sum, r) => sum + area(grow(c.badge, 4), r), 0);
      s += 400 * Math.min(hidden / ((c.badge.r - c.badge.l) * (c.badge.b - c.badge.t)), 1);
    }
    const pts = along(c.from, c.tip, 16);
    return s + 40 * pts.filter((p) => text.some((r) => inside(p, r))).length / pts.length;
  };
  const place = (geos, sizes) => {
    const text = content(), opts = geos.map((g, i) => candidates(g, ...sizes[i]));
    const pick = opts.map(() => null);
    for (let round = 0; round < 3; round++) {
      opts.forEach((cs, i) => {
        const others = pick.filter((p, j) => p && j !== i);
        let best = null, low = Infinity;
        for (const c of cs) {
          const s = cost(c, i, geos, others, text);
          if (s < low) { low = s; best = c; }
        }
        pick[i] = best;
      });
    }
    return pick;
  };
  const draw = (svg, g, c, label) => {
    const { box, cx, cy, rx, ry } = g, { tip, from } = c;
    if (g.circle) {
      svg.append(make('ellipse', { cx, cy, rx, ry, fill: 'none', stroke: red, 'stroke-width': 5 }));
    } else {
      svg.append(make('rect', { x: box.l, y: box.t, width: box.w, height: box.h, rx: 6, fill: 'none',
        stroke: red, 'stroke-width': 4 }));
    }
    const a = Math.atan2(tip.y - from.y, tip.x - from.x), head = 24;
    svg.append(make('line', { x1: from.x, y1: from.y, x2: tip.x - Math.cos(a) * head * 0.6,
      y2: tip.y - Math.sin(a) * head * 0.6, stroke: red, 'stroke-width': 6, 'stroke-linecap': 'round' }));
    const wing = (s) => `${tip.x - head * Math.cos(a + s)},${tip.y - head * Math.sin(a + s)}`;
    svg.append(make('polygon', { points: `${tip.x},${tip.y} ${wing(0.45)} ${wing(-0.45)}`, fill: red }));
    if (!label) return;
    const { badge: b } = c, [badge, text] = label;
    const at = { x: b.l, y: b.t, width: b.r - b.l, height: b.b - b.t };
    for (const [k, v] of Object.entries(at)) badge.setAttribute(k, String(v));
    text.setAttribute('x', String((b.l + b.r) / 2));
    text.setAttribute('y', String((b.t + b.b) / 2));
    svg.append(badge, text);
  };
  const measure = (svg, m) => {  // the label's badge and text, sized but not yet placed
    if (!m.label) return null;
    const text = make('text', { fill: 'white', 'font-size': 22, 'font-weight': 700,
      'font-family': 'system-ui, sans-serif', 'dominant-baseline': 'central', 'text-anchor': 'middle' });
    text.textContent = m.label;
    svg.append(text);
    const width = text.getComputedTextLength() + 28;
    text.remove();
    return [make('rect', { rx: 8, fill: red }), text, width];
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
    const labels = marks.map((m) => measure(svg, m));
    const geos = els.map((el, i) => geometry(el, marks[i]));
    const picks = place(geos, labels.map((l) => (l ? [l[2], 38] : [0, 0])));
    marks.forEach((m, i) => draw(svg, geos[i], picks[i], labels[i]));
    return new Promise((ok) => requestAnimationFrame(() => requestAnimationFrame(() => ok(true))));
  };
  st.highlight = (ref) => st.mark([{ ref }]);
''';
