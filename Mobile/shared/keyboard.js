/* Local, resolution-independent version of the iOS 130 silver PadKeyboardGrid.
 * Geometry is in the same design units as RemoteKeyboard.swift. Every press is
 * a key edge; repetition, modifier state and shortcut policy live on the Mac.
 */
(function (global) {
  'use strict';
  const W = 1142, H = 477, GLOBE = -1, DISMISS = -2;
  const modifiers = new Set([56, 60, 59, 58, 61, 54, 55]);
  const names = {
    '-1': '切换输入法', '-2': '收起键盘', 49: '空格', 36: '回车', 51: '退格',
    48: 'Tab', 56: '左 Shift', 60: '右 Shift', 54: '右 Command', 55: '左 Command',
    58: '左 Option', 61: '右 Option', 59: 'Control', 57: '大写锁定',
    123: '左移', 124: '右移', 125: '下移', 126: '上移'
  };
  const box = (x, y, width, height) => ({ x, y, width, height });
  const inBox = (r, x, y) =>
    x >= r.x && y >= r.y && x < r.x + r.width && y < r.y + r.height;
  const clamp = (v, lo, hi) => Math.max(lo, Math.min(v, hi));
  const finite = n => Number.isFinite(n) ? n : 0;
  const bottom = r => r.y + r.height;

  function layout(device = {}) {
    const width = Math.max(0, finite(device.width)), height = Math.max(0, finite(device.height));
    const s = device.insets || {};
    const top = clamp(finite(s.top), 0, height), left = clamp(finite(s.left), 0, width);
    const right = clamp(finite(s.right), 0, width - left);
    const lower = clamp(finite(s.bottom), 0, height - top);
    const safe = box(left, top, width - left - right, height - top - lower);
    const fit = (r, center) => {
      const w = Math.max(0, Math.min(r.width, r.height * W / H));
      const h = w * H / W;
      return box(r.x + (r.width - w) / 2, r.y + (center ? (r.height - h) / 2 : 0), w, h);
    };
    const cover = device.fold === 'closed';
    const unfolded = device.fold === 'flat' || device.fold === 'half';
    let d = !cover && device.division;
    // A crease may be a zero-width line. Reject stale measurements during rotation.
    const valid = d && [d.x, d.y, d.width, d.height].every(Number.isFinite) &&
      d.width >= 0 && d.height >= 0 &&
      ((d.width > d.height && d.y > 0 && bottom(d) < height && d.x < width && d.x + d.width > 0) ||
       (d.height > d.width && d.x > 0 && d.x + d.width < width && d.y < height && bottom(d) > 0));
    if (!valid) {
      // HarmonyOS can report EXPANDED before getCurrentFoldCreaseRegion()
      // has a usable rectangle. Keep the empty half reserved on this frame too.
      d = unfolded ? (width >= height ? box(width / 2, 0, 0, height)
                                       : box(0, height / 2, width, 0)) : null;
    }
    if (d && d.width > d.height) {
      const keyboard = fit(box(left, top, safe.width, Math.min(safe.height, d.y - top)), true);
      return { mode: 'stacked', keyboard, pad: box(0, bottom(d), width, height - bottom(d)),
        divider: box(0, d.y + d.height / 2 - 0.5, width, 1), corner: 0 };
    }
    if (d) {
      const keyboard = fit(box(left, top, Math.min(safe.width, d.x - left), safe.height), true);
      const x = d.x + d.width;
      return { mode: 'sideBySide', keyboard, pad: box(x, 0, width - x, height),
        divider: box(d.x + d.width / 2 - 0.5, 0, 1, height), corner: 0 };
    }
    if (!cover && device.tablet) {
      const gap = Math.min(16, safe.height * 0.02);
      const keyboard = fit(box(left, top + gap / 2, safe.width, safe.height * 0.64));
      const y = bottom(keyboard) + gap, h = Math.max(0, bottom(safe) - y - gap);
      const w = Math.min(safe.width * 0.74, Math.max(safe.width * 0.50, h * 1.62));
      return { mode: 'tablet', keyboard, pad: box(left + (safe.width - w) / 2, y, w, h),
        divider: null, corner: Math.min(22, h / 6, w / 6) };
    }
    let area = safe;
    if (width > height) {
      const cutout = (device.occlusions || []).find(r => r && r.width > 0 && r.height > 0 &&
        r.x + r.width > 0 && r.x < width && bottom(r) > 0 && r.y < height &&
        (r.x + r.width / 2 < width * 0.2 || r.x + r.width / 2 > width * 0.8));
      const cameraLeft = cutout ? cutout.x + cutout.width / 2 < width / 2 : device.cameraOnLeft;
      const guard = Math.max(left, right), margin = Math.min(8, guard);
      let l = cameraLeft === false ? margin : left, r = cameraLeft === true ? margin : right;
      if (cutout && cameraLeft) l = Math.max(l, cutout.x + cutout.width + 2);
      if (cutout && !cameraLeft) r = Math.max(r, width - cutout.x + 2);
      const t = Math.min(height, Math.max(top, guard > 0 ? 10 : 0));
      area = box(l, t, Math.max(0, width - l - r), Math.max(0, height - t - lower));
    }
    const keyboard = fit(area), y = Math.min(height, bottom(keyboard));
    return { mode: 'phone', keyboard, pad: box(0, y, width, height - y), divider: null, corner: 0 };
  }

  // Absolute rectangles on the original 1200-unit design, in reading order.
  const keys = [];
  function add(code, title, x, y, w = 67, h = 65, shift = '') {
    keys.push(Object.freeze({ code, title, shift, label: names[code] || title,
      ...box(x - 29, y - 362, w, h) }));
  }
  function row(x, y, codes, labels, shifted = []) {
    codes.forEach((code, i) => add(code, labels[i], x + i * 77.3, y, 67, 65, shifted[i]));
  }
  add(53, 'esc', 44, 381, 106);
  row(160, 381, [122,120,99,118,96,97,98,100,101,109,103,111],
      Array.from({ length: 12 }, (_, i) => 'F' + (i + 1)));
  add(DISMISS, '', 1088, 381, 68);
  row(44, 456, [50,18,19,20,21,23,22,26,28,25,29,27,24], '\x601234567890−=', '~!@#$%^&*()_+');
  add(51, '⌫', 1050, 456, 106);
  add(48, '⇥', 44, 531, 106);
  row(160, 531, [12,13,14,15,17,16,32,34,31,35,33,30,42], 'QWERTYUIOP[]\\', '          {}|'.split('').map(c => c.trim()));
  add(57, '⇪', 44, 607, 126, 64);
  row(180, 607, [0,1,2,3,5,4,38,40,37,41,39], 'ASDFGHJKL;\'', '         :"'.split('').map(c => c.trim()));
  add(36, '↵', 1031, 607, 125, 64);
  add(56, '⇧', 44, 682, 164);
  row(218, 682, [6,7,8,9,11,45,46,43,47,44], 'ZXCVBNM,./', '       <>?'.split('').map(c => c.trim()));
  add(60, '⇧', 992, 682, 164);
  add(GLOBE, '', 44, 757);
  add(59, 'control', 122, 757);
  add(58, 'option', 199, 757);
  add(55, 'command', 276, 757, 87);
  add(49, '', 373, 757, 377);
  add(54, 'command', 760, 757, 86);
  add(61, 'option', 856, 757);
  add(123, '←', 934, 757);
  add(126, '↑', 1011, 757, 67, 32);
  add(125, '↓', 1011, 789, 67, 33);
  add(124, '→', 1088, 757, 68);
  Object.freeze(keys);
  const dismissTarget = box(1054, 0, 88, 89);
  function hit(r, x, y) {
    if (!inBox(r, x, y)) return null;
    x = (x - r.x) * W / r.width;
    y = (y - r.y) * H / r.height;
    if (inBox(dismissTarget, x, y)) return DISMISS;
    let code = null, distance = 9;
    for (const k of keys) {
      if (k.code === DISMISS) continue;
      if (inBox(k, x, y)) return k.code;
      const delta = Math.hypot(Math.max(0, k.x - x, x - k.x - k.width),
        Math.max(0, k.y - y, y - k.y - k.height));
      if (delta < distance) { code = k.code; distance = delta; }
    }
    return code;
  }

  // The symbols are drawn once on the vector deck. This avoids device-specific
  // emoji substitutions and missing Command/Option key glyphs on mobile fonts.
  const symbols = {
    '-1': 'M13 0A13 13 0 1 1-13 0A13 13 0 1 1 13 0 M-13 0H13 M0-13C-8-9-8 9 0 13C8 9 8-9 0-13 M-10-8Q0-4 10-8 M-10 8Q0 4 10 8',
    51: 'M-15 0L-7-9H12Q14-9 14-7V7Q14 9 12 9H-7Z M-1-4L7 4 M-1 4L7-4',
    48: 'M-12 0H7M0-7L7 0L0 7 M11-10V10',
    57: 'M0-12L-12 0H-6V6H6V0H12Z M-6 11H6',
    36: 'M12-9V1Q12 3 10 3H-12 M-5-4L-12 3L-5 10',
    56: 'M0-11L-12 1H-6V10H6V1H12Z',
    59: 'M-8 2L0-6L8 2',
    58: 'M-10-7H-5L4 7H10M3-7H10',
    55: 'M-4-4H-7A3.3 3.3 0 1 1-4-7V7A3.3 3.3 0 1 1-7 4H7A3.3 3.3 0 1 1 4 7V-7A3.3 3.3 0 1 1 7-4Z',
    123: 'M10 0H-10M-3-7L-10 0L-3 7',
    124: 'M-10 0H10M3-7L10 0L3 7',
    125: 'M0-10V10M-7 3L0 10L7 3',
    126: 'M0 10V-10M-7-3L0-10L7-3'
  };
  symbols[54] = symbols[55]; symbols[61] = symbols[58]; symbols[60] = symbols[56];

  let serial = 0;
  function makeView(root, activate) {
    if (!root) return null;
    const doc = root.ownerDocument, prefix = 'pad-deck-' + (++serial) + '-';
    const ref = n => 'url(#' + prefix + n + ')';
    function svg(parent, kind, attrs) {
      const el = doc.createElementNS('http://www.w3.org/2000/svg', kind);
      for (const k of Object.keys(attrs || {})) el.setAttribute(k, attrs[k]);
      parent.appendChild(el);
      return el;
    }
    const panel = doc.createElement('div'), guide = doc.createElement('div');
    panel.className = 'pk-panel';
    guide.className = 'pk-guide'; guide.setAttribute('aria-hidden', 'true');
    panel.setAttribute('aria-hidden', 'true');
    root.appendChild(guide); root.appendChild(panel);
    const deck = svg(panel, 'svg', { viewBox: '0 0 1142 477', width: '100%', height: '100%',
      role: 'group', 'aria-label': '银色键盘', 'class': 'pk-board' });
    const defs = svg(deck, 'defs');
    function gradient(name, entries, diagonal) {
      const g = svg(defs, 'linearGradient', { id: prefix + name, x1: 0, y1: 0, x2: diagonal ? 1 : 0, y2: 1 });
      entries.forEach(([color, alpha], i) => svg(g, 'stop', {
        offset: i / (entries.length - 1), 'stop-color': color, 'stop-opacity': alpha
      }));
    }
    gradient('plate', [['#f0f0f0',1], ['#c9c9c9',1], ['#dedede',1]], true);
    gradient('cap', [['#fff',1], ['#f3f3f3',1]]);
    gradient('mask', [['#000',0.38], ['#000',0.27]]);
    const glow = svg(defs, 'filter', {id: prefix + 'glow', x: '-100%', y: '-100%', width: '300%', height: '300%'});
    svg(glow, 'feGaussianBlur', {stdDeviation: 3.8});
    svg(deck, 'rect', {x: 0.8, y: 0.8, width: W - 1.6, height: H - 1.6, rx: 41,
      fill: ref('plate'), stroke: '#fff', 'stroke-opacity': 0.66, 'stroke-width': 1.6});
    const caps = new Map();
    function text(parent, label, size, dy) {
      const el = svg(parent, 'text', {x: 0, y: dy + size * 0.352, 'font-size': size,
        fill: '#424242', 'text-anchor': 'middle'});
      el.textContent = label;
    }
    for (const k of keys) {
      const c = k.code, close = c === DISMISS;
      const button = svg(deck, 'g', {role: 'button', 'aria-label': k.label,
        'data-code': c, 'class': close ? 'pk-key pk-dismiss' : 'pk-key',
        transform: 'translate(' + k.x + ' ' + k.y + ')'});
      caps.set(c, button);
      button.addEventListener('click', e => {
        if (e.detail === 0) { e.preventDefault(); e.stopPropagation(); activate(c); }
      });
      const small = k.height < 40, inset = small ? 0.85 : 0;
      const r = {x: 0, y: inset, width: k.width, height: k.height - 2 * inset, rx: small ? 5 : 8};
      svg(button, 'rect', { ...r, y: inset + 1.9, fill: '#000', opacity: 0.22 });
      svg(button, 'rect', { ...r, x: 0.6, y: inset + 0.6, width: r.width - 1.2,
        height: r.height - 1.2, fill: ref('cap'), stroke: '#fff', 'stroke-opacity': 0.82, 'stroke-width': 1.2 });
      const label = svg(button, 'g', {transform: 'translate(' + k.width / 2 + ' ' + k.height / 2 + ')'});
      if (close) {
        svg(label, 'path', {d: 'M-26.2-30.7H7.2A25 25 0 0 1 32.2-5.7V24.7A6 6 0 0 1 26.2 30.7H-26.2A6 6 0 0 1-32.2 24.7V-24.7A6 6 0 0 1-26.2-30.7Z', 'class': 'pk-dismiss-face'});
        const icon = svg(label, 'g', {'class':'pk-hide-icon', stroke: '#fff', fill: 'none',
          'stroke-linecap':'round', 'stroke-linejoin':'round'});
        const paths = [
          ['M-8-10L0-17L8-10',3.4],
          ['M-15-5H15Q18-5 18-2V14Q18 17 15 17H-15Q-18 17-18 14V-2Q-18-5-15-5Z',2.7],
          ['M-12 1h.5m5.5 0h.5M0 1h.5M6 1h.5M12 1h.5M-12 6h.5m5.5 0h.5M0 6h.5M6 6h.5M12 6h.5M-8 11H8',2.8]
        ];
        const halo = svg(icon,'g',{filter:ref('glow'),opacity:0.9});
        for (const [d, width] of paths) {
          svg(halo, 'path', {d, 'stroke-width':width + 1.25});
          svg(icon, 'path', {d, 'stroke-width':width});
        }
        continue;
      }
      if (symbols[c]) {
        const labelled = ['control','command','option'].includes(k.title);
        svg(label, 'path', {d:symbols[c], stroke:'#424242', 'stroke-width':labelled || c === GLOBE ? 1.8 : 2.2,
          'stroke-linecap':'round','stroke-linejoin':'round', fill:'none',
          transform: labelled ? 'translate(0 -9)' : 'translate(0 0)'});
        if (labelled) text(label, k.title, 12, 13);
      } else if (k.shift) {
        text(label, k.shift, 20, -11.5); text(label, k.title, 20, 11.5);
      } else if (k.title) text(label, k.title, k.title.length > 1 ? 18 : 28, 0);
      const x = 1.6, y = 1.6, a = k.width - x, b = k.height - y;
      const tl = c === 53 ? 25 : 6.2, bl = c === GLOBE ? 25 : 6.2, br = c === 124 ? 25 : 6.2;
      svg(button, 'path', { 'class':'pk-mask', fill: ref('mask'), d:
        'M'+(x+tl)+' '+y+'H'+(a-6.2)+'a6.2 6.2 0 0 1 6.2 6.2V'+(b-br)+
        'a'+br+' '+br+' 0 0 1 -'+br+' '+br+'H'+(x+bl)+'a'+bl+' '+bl+' 0 0 1 -'+bl+' -'+bl+
        'V'+(y+tl)+'a'+tl+' '+tl+' 0 0 1 '+tl+' -'+tl+'Z' });
    }
    const place = (el, r) => Object.assign(el.style, {left:r.x+'px',top:r.y+'px',width:r.width+'px',height:r.height+'px'});
    return {
      position(d) {
        place(panel, d.keyboard);
        panel.style.setProperty('--pk-travel', -(bottom(d.keyboard)+2)+'px');
        place(guide, d.divider || d.pad);
        guide.dataset.mode = d.mode;
        guide.style.borderRadius = d.corner+'px';
      },
      show(enabled) {
        guide.classList.toggle('pk-shown', enabled);
        panel.classList.toggle('pk-shown', enabled);
        panel.setAttribute('aria-hidden', String(!enabled));
      },
      active(code, down) {
        const cap = caps.get(code);
        if (cap) cap.classList.toggle('pk-down', down);
      }
    };
  }

  function create({root, send = () => {}, hide = () => {}, haptic = () => {}, practice = false} = {}) {
    let shown = false, device = {}, deck = layout(), view = makeView(root, accessible);
    // An owner can be null, e.g. a finger starting on an empty palm rest.
    // That finger can never migrate onto a letter or become a second pointer.
    const owners = new Map(), heldCodes = new Set();
    let closeOwner = null, closeInside = false;
    function press(c) {
      if (heldCodes.has(c)) return;
      if (view) view.active(c, true);
      const alone = heldCodes.size === 0;
      heldCodes.add(c);
      if (practice) return;
      if (c === GLOBE) {
        if (alone) send('keyboardTap', 49, 2);
      } else send('keyboardDown', c, 0);
    }
    function release(c) {
      if (!heldCodes.delete(c)) return;
      if (view) view.active(c, false);
      if (!practice && c !== GLOBE) send('keyboardUp', c, 0);
    }
    function releaseUnowned() {
      const active = new Set(owners.values());
      // Release characters before modifiers even when several fingers lift
      // on the same frame. Reverse the order of the remaining held keys.
      Array.from(heldCodes).reverse()
        .filter(c => !active.has(c))
        .sort((a, b) => Number(modifiers.has(a)) - Number(modifiers.has(b)))
        .forEach(release);
    }
    function clear(keepContacts) {
      if (keepContacts) {
        for (const id of owners.keys()) owners.set(id, null);
      } else owners.clear();
      closeOwner = null;
      closeInside = false;
      if (view) view.active(DISMISS, false);
      releaseUnowned();
    }
    function reset() { clear(false); }
    function dismiss() {
      reset();
      if (!shown) return;
      setVisible(false);
      haptic();
      hide();
    }
    function accessible(code) {
      if (!shown || heldCodes.has(code)) return;
      if (code === DISMISS) { dismiss(); return; }
      press(code); release(code);
    }
    function update(points) {
      if (!shown) return;
      const live = new Map();
      for (const p of points) {
        if (p && p.id != null && Number.isFinite(p.x) && Number.isFinite(p.y)) live.set(p.id, p);
      }
      let closing = false;
      for (const id of owners.keys()) {
        if (live.has(id)) continue;
        owners.delete(id);
        if (id === closeOwner) {
          closing = closeInside;
          closeOwner = null;
          closeInside = false;
          if (view) view.active(DISMISS, false);
        }
      }
      if (closing) { dismiss(); return; }
      const begins = [];
      for (const p of live.values()) {
        if (owners.has(p.id)) continue;
        let c = hit(deck.keyboard, p.x, p.y);
        if (c === DISMISS) {
          if (closeOwner === null) closeOwner = p.id;
          else c = null;
        } else if (c !== null) begins.push(c);
        owners.set(p.id, c);
      }
      if (closeOwner !== null) {
        const p = live.get(closeOwner);
        const inside = hit(deck.keyboard, p.x, p.y) === DISMISS;
        if (inside !== closeInside && view) view.active(DISMISS, inside);
        closeInside = inside;
      }
      if (!begins.length && heldCodes.size === 0) return;
      releaseUnowned();
      begins.sort((a, b) => Number(modifiers.has(b)) - Number(modifiers.has(a))).forEach(press);
    }
    function resize(next) {
      const d = layout(next);
      device = next;
      if (JSON.stringify(deck) !== JSON.stringify(d)) {
        clear(true);
        deck = d;
        if (view) view.position(deck);
      }
      return deck;
    }
    function setVisible(value) {
      const next = !!value;
      if (next === shown) return;
      reset();
      shown = next;
      if (view) view.show(shown);
    }
    function setPractice(value) {
      if (!!value === practice) return;
      clear(true);
      practice = !!value;
    }
    function inPad(x, y) {
      if (!shown) return inBox(box(0, 0, device.width, device.height), x, y);
      const p = deck.pad, radius = deck.corner;
      if (!inBox(p, x, y)) return false;
      if (!radius) return true;
      const dx = x - clamp(x, p.x + radius, p.x + p.width - radius);
      const dy = y - clamp(y, p.y + radius, p.y + p.height - radius);
      return dx * dx + dy * dy <= radius * radius;
    }
    if (root) resize({ width:root.clientWidth, height:root.clientHeight });
    return { setVisible, resize, reset, setPractice, held: () => heldCodes.size > 0 || closeOwner !== null,
      inPad, update };
  }
  const api = { create, layout };
  global.PadKeyboard = api;
  if (typeof module !== 'undefined' && module.exports) module.exports = { ...api, keys, hit };
})(typeof window !== 'undefined' ? window : globalThis);
