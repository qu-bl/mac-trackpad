/* Shared offline recognizer. Inputs are CSS pixels, sample times are monotonic milliseconds.
   Thresholds, camera anchors and lesson sequence match the iPhone 1.0 (130) client. */
(function (root) {
  'use strict';

  const lessons = [
    {id:'move', fingers:1, center:[0.4146,0.1648], title:'单指移动', detail:'单指滑动，移动 Mac 上的指针。'},
    {id:'click', fingers:1, center:[0.3966,0.1514], title:'单指轻点', detail:'单指轻点一下，执行鼠标左键单击。'},
    {id:'doubleClick', fingers:1, center:[0.3947,0.1527], title:'单指双击', detail:'单指快速轻点两次，执行双击。'},
    {id:'scroll', fingers:2, center:[0.4268,0.1418], title:'双指滚动', detail:'双指一起上下滑动，滚动页面。'},
    {id:'secondaryClick', fingers:2, center:[0.4300,0.1309], title:'双指轻点', detail:'双指同时轻点，打开右键菜单。'},
    {id:'smartZoom', fingers:2, center:[0.4284,0.1320], title:'智能缩放', detail:'双指轻点两次，在浏览器或「预览」里放大或恢复缩放。'},
    {id:'zoom', fingers:2, center:[0.3989,0.2003], title:'双指捏合缩放', detail:'双指张开或捏合，在浏览器或「预览」里分级缩放。'},
    {id:'rotate', fingers:2, center:[0.3969,0.1859], title:'双指旋转', detail:'双指旋转，在「预览」里旋转当前图片或 PDF 页面。'},
    {id:'page', fingers:2, center:[0.4515,0.1615], title:'在页面之间轻扫', detail:'双指在屏幕中部快速横扫，返回或前进浏览器页面。'},
    {id:'notifications', fingers:2, center:[0.5000,0.1650], title:'打开通知中心', detail:'靠近屏幕右沿放下两根手指，一起向左滑动。'},
    {id:'drag', fingers:3, center:[0.4725,0.1518], title:'三指拖移', detail:'三指一起滑动，把鼠标指针下的对象拖到新位置；抬手放下。'},
    {id:'lookup', fingers:3, center:[0.4577,0.1297], title:'查询与数据检测', detail:'把指针移到 Mac 上的词语上，再用三指轻点查询。'},
    {id:'mission', fingers:4, center:[0.4944,0.1394], title:'调度中心', detail:'四指一起向上滑，再抬起，查看所有窗口和桌面。'},
    {id:'appExpose', fingers:4, center:[0.4944,0.1518], title:'应用 Exposé', detail:'四指一起向下滑，再抬起，查看当前应用的窗口。'},
    {id:'spaces', fingers:4, center:[0.4990,0.1634], title:'切换桌面与全屏应用', detail:'四指一起向左或向右滑，再抬起，切换桌面或全屏应用。'},
    {id:'desktop', fingers:4, center:[0.4403,0.1822], title:'显示桌面', detail:'拇指和另外三指张开，再抬起，显示桌面。'},
    {id:'apps', fingers:4, center:[0.4371,0.1855], title:'显示应用', detail:'拇指和另外三指捏合，再抬起，打开应用列表。'},
    {id:'keyboard', fingers:10, center:[0.4825,0.1913], title:'呼出键盘', detail:'十指同时按住约半秒呼出键盘。日常使用时，五指按住说话，松手输入。'},
  ];
  const {abs, atan2, cos, exp, hypot, log, max, min, sin, trunc} = Math;
  const noop = () => {};
  const clamp = (x, lo, hi) => min(hi, max(lo, x));
  const keyboardLesson = lessons.length - 1;
  const clock = () => root.performance ? root.performance.now() : Date.now();

  // The last pose is the OK finale. Keep its upright framing independent of the 18 lessons.
  function frame(index, width, height) {
    const compact = height < 460, wide = width > height;
    let side, x, y;
    if (index === lessons.length) {
      side = max(1, min(width * 1.46, height * (wide ? 1.68 : 0.89)));
      x = (width - side) / 2;
      y = wide ? height * 0.13 : (height - side) / 2 + height * 0.055;
    } else if (wide && compact) {
      const anchor = lessons[index].center;
      side = max(1, min(width * 1.62, height * 3));
      x = width / 2 - anchor[0] * side;
      y = height / 2 - anchor[1] * side;
    } else {
      side = max(1, min(width * (compact ? 1.04 : 2.35), height * (compact ? 1.54 : 1.36)));
      x = (width - side) / 2;
      y = height * (compact ? 0.65 : 0.74) - side / 2;
    }
    return {x, y, width: side, height: side};
  }

  class TrackFeel {
    constructor() {
      this.speed = this.px = this.py = this.carryX = this.carryY = 0;
      this.mx = this.my = this.elapsed = this.axis = 0;
    }
    pointer(x, y, dt) {
      const t = clamp(dt, 1 / 240, 0.05);
      const v = hypot(x, y) / t;
      this.speed += (v - this.speed) * (1 - exp(-t / (v > this.speed ? 0.022 : 0.027)));
      const micro = clamp((155 - this.speed) / 125, 0, 1);
      const alpha = 1 - exp(-t / (0.006 + 0.015 * micro));
      // Suppress jitter but immediately honor deliberate reversals.
      const smooth = (prior, next) => prior * next < 0 && abs(next) > 120
        ? next : prior + (next - prior) * alpha;
      this.px = smooth(this.px, x / t);
      this.py = smooth(this.py, y / t);
      const eased = this.speed * this.speed / (this.speed + 45);
      const gain = 0.46 + 4.75 * eased / (eased + 240);
      this.carryX += this.px * t * gain;
      this.carryY += this.py * t * gain;
      const dx = trunc(this.carryX), dy = trunc(this.carryY);
      this.carryX -= dx;
      this.carryY -= dy;
      return [dx, dy];
    }
    chooseAxis(x, y) {
      this.axis = abs(x) > 2.8 * abs(y) ? 1 : abs(y) > 2.8 * abs(x) ? 2 : 0;
    }
    scroll(x, y, dt) {
      const t = clamp(dt, 1 / 240, 0.05);
      if (this.axis === 2) x = 0;
      if (this.axis === 1) y = 0;
      const speed = hypot(x, y) / t;
      const eased = speed * speed / (speed + 55);
      const gain = 0.48 + 3.3 * eased / (eased + 235);
      const dx = x * gain, dy = y * gain;
      const w = 1 - exp(-t / 0.036);
      this.mx += (dx / t - this.mx) * w;
      this.my += (dy / t - this.my) * w;
      return [dx, dy];
    }
    beginMomentum() {
      this.elapsed = 0;
      const speed = hypot(this.mx, this.my);
      if (speed <= 56) return false;
      if (speed > 2800) {
        this.mx *= 2800 / speed;
        this.my *= 2800 / speed;
      }
      return true;
    }
    nextMomentum(dt) {
      const t = clamp(dt, 0, 0.035);
      if (this.elapsed >= 1.15 || hypot(this.mx, this.my) <= 14) return null;
      const factor = exp(-6.2 * t), area = (1 - factor) / 6.2;
      const out = [this.mx * area, this.my * area];
      this.mx *= factor;
      this.my *= factor;
      this.elapsed += t;
      return out;
    }
  }

  function inside(p, box) {
    if (!box.bounded) return true;
    const {width, height} = box;
    if (p.x < 0 || p.y < 0 || p.x >= width || p.y >= height) return false;
    const r = box.corner || 0;
    if (r <= 0) return true;
    const dx = max(r - p.x, 0, p.x - width + r);
    const dy = max(r - p.y, 0, p.y - height + r);
    return dx * dx + dy * dy <= r * r;
  }

  const distance = (a, b) => hypot(a.x - b.x, a.y - b.y);
  function center(points) {
    let x = 0, y = 0;
    for (const p of points.values()) { x += p.x; y += p.y; }
    return {x: x / points.size, y: y / points.size};
  }
  function shape(points, c) {
    if (points.size < 2) return [1, 0];
    if (points.size === 2) {
      // points keeps the initial sequence even when the WebView reorders its TouchList.
      const [a, b] = points.values();
      return [max(1, distance(a, b)), atan2(b.y - a.y, b.x - a.x)];
    }
    let radius = 0;
    for (const p of points.values()) radius += distance(p, c);
    return [max(1, radius / points.size), 0];
  }
  function four(x, y, delta, fraction, settling = false) {
    const threshold = settling ? 0.80 : 1;
    const travel = hypot(x, y), deformation = abs(delta);
    if (abs(fraction) >= 0.18 * threshold && deformation >= 10 * threshold && deformation >= travel * 0.82)
      return [fraction > 0 ? 'desktop' : 'apps', 0];
    if (deformation > max(8, travel * 0.37)) return null;
    if (abs(y) >= 39 * threshold && abs(y) >= abs(x) * 1.5)
      return [y < 0 ? 'mission' : 'appExpose', 0];
    if (abs(x) >= 42 * threshold && abs(x) >= abs(y) * 1.5) return ['spaces', x > 0 ? 1 : -1];
    return null;
  }

  function create(options = {}) {
    const {send = noop, keyboard = noop, haptic = noop, contacts = noop, progress = noop,
      size = () => ({width: root.innerWidth, height: root.innerHeight})} = options;
    const time = options.timer || root;
    const now = () => options.timer ? time.now() : clock();
    const raf = fn => time.requestAnimationFrame ? time.requestAnimationFrame(fn) : time.setTimeout(() => fn(now()), 16);
    const caf = handle => time.cancelAnimationFrame ? time.cancelAnimationFrame(handle) : time.clearTimeout(handle);

    const active = new Map(), origins = new Map();
    let started, groupStart, previousTime, origin, previous, peak = 0;
    let lifted, changed, didMove, everMoved, dragging = false, furthest, mode;
    let referenceSpan, referenceAngle, shapeStep, candidate, atEdge, downGap, firstLift;
    let lastClick = -Infinity, clickCount = 0, secondary = null, hold = null, fired = false;
    let feel = new TrackFeel(), lastScroll, lastFrame, momentum = null, lastReport = -Infinity;
    let blocked = false, lastSample = -Infinity, lesson = -1, passed = false;
    let practiceDistance = 0, practiceScroll = 0, holding = false, presented = false;
    let speaking = false;
    function endVoice(phase) {
      if (!speaking) return;
      speaking = false;
      options.voice(phase);
    }

    function cancelPending() {
      if (secondary) time.clearTimeout(secondary.id);
      secondary = null;
    }
    function cancelHold() {
      if (hold) time.clearTimeout(hold.id);
      hold = null;
    }
    function stopMomentum() {
      if (momentum !== null) caf(momentum);
      momentum = null;
    }
    function pass() {
      if (lesson >= 0 && !passed) {
        passed = true;
        progress(lesson);
      }
    }
    function clearRecognition() {
      practiceDistance = practiceScroll = 0;
      holding = false;
    }
    function recognize(key, x, y) {
      const target = lessons[lesson].id;
      switch (key) {
        case 'leftDown':
          holding = true;
          practiceDistance = 0;
          return false;
        case 'leftUp': {
          const ok = target === 'drag' && holding && practiceDistance >= 8;
          holding = false;
          practiceDistance = 0;
          return ok;
        }
        case 'release': clearRecognition(); return false;
        case 'move':
          if ((target === 'move' && !holding) || (target === 'drag' && holding)) {
            practiceDistance += hypot(x, y);
            return target === 'move' && practiceDistance >= 8;
          }
          return false;
        case 'scroll':
          if (target !== 'scroll') return false;
          practiceScroll += abs(y);
          return practiceScroll >= 3;
        case 'click': return (target === 'click' && x === 1) || (target === 'doubleClick' && x >= 2);
        case 'rightClick': return target === 'secondaryClick';
        default: return key === target;
      }
    }
    function emit(key, x = 0, y = 0, practice = true) {
      if (key !== 'rightClick' && key !== 'smartZoom') cancelPending();
      if (lesson === keyboardLesson) return;
      if (lesson >= 0 && lessons[lesson].fingers >= 3 && (key === 'rightClick' || key === 'smartZoom')) return;
      if (!Number.isFinite(x) || !Number.isFinite(y) || abs(x) > 4096 || abs(y) > 4096) return;
      send(key, x || 0, y || 0);
      if (practice && lesson >= 0 && !passed && recognize(key, x, y)) pass();
    }
    function fire(key, direction = 0) {
      mode = 'fired';
      everMoved = true;
      emit(key, direction);
      haptic();
    }
    function inertia() {
      if (momentum !== null || !feel.beginMomentum()) return;
      lastFrame = now();
      function tick(t) {
        if (momentum === null) return;
        const delta = feel.nextMomentum((t - lastFrame) / 1000);
        lastFrame = t;
        if (!delta) { momentum = null; return; }
        momentum = raf(tick);
        if (delta[0] || delta[1]) emit('scroll', delta[0], delta[1]);
      }
      momentum = raf(tick);
    }
    function report(t, force) {
      if (!force && t - lastReport < 1000 / 30) return;
      const {width, height} = size();
      if (!(width > 0 && height > 0) && active.size) return;
      lastReport = t;
      const points = [];
      for (const p of active.values()) {
        if (points.length === 5) break;
        points.push({x: clamp(p.x / width, 0, 1), y: clamp(p.y / height, 0, 1)});
      }
      contacts(active.size, points);
    }
    function finishSecondary(pending) {
      if (pending !== secondary) return;
      cancelPending();
      if (!active.size) { emit('rightClick'); haptic(); }
    }
    function secondaryClick(t) {
      if (secondary !== null) {
        cancelPending();
        emit('smartZoom');
        haptic();
      } else {
        const pending = {until: t + 275};
        secondary = pending;
        pending.id = time.setTimeout(() => finishSecondary(pending), 275);
      }
    }
    function recognizeHold(t) {
      if (!hold || fired || lifted || changed || active.size !== peak || t - hold.start < 420) return;
      fired = true;
      cancelHold();
      cancelPending();
      if (peak === 5) {
        speaking = true;
        options.voice('start');
        return;
      }
      if (lesson === keyboardLesson) presented = true;
      keyboard();
      haptic();
    }
    function armHold(t) {
      if (peak === 5 && (lesson !== -1 || !options.voice)) return;
      if (lesson !== -1 && lesson !== keyboardLesson) return;
      if (lesson === keyboardLesson && (presented || passed)) return;
      const pending = {start: t, origins: new Map(active)};
      hold = pending;
      pending.id = time.setTimeout(() => {
        if (hold === pending) recognizeHold(t + 420);
      }, 420);
    }
    function practiceKeyboard() {
      if (lesson !== keyboardLesson || passed || presented || active.size) return;
      presented = true;
      keyboard();
    }
    function dismissKeyboard() {
      if (lesson !== keyboardLesson || !presented || passed) return false;
      presented = false;
      pass();
      return true;
    }
    function measure() {
      for (const [id, p] of active) {
        furthest = max(furthest, distance(p, origins.get(id)));
        if (hold && (!hold.origins.has(id) || distance(p, hold.origins.get(id)) > 18)) cancelHold();
      }
      if (furthest > 7) cancelPending();
    }
    function begin(added, t, box) {
      stopMomentum();
      if (!active.size) {
        cancelHold();
        started = t;
        peak = furthest = 0;
        fired = changed = lifted = didMove = everMoved = false;
        firstLift = null;
        lastScroll = -Infinity;
        downGap = Infinity;
        origins.clear();
      }
      if (lifted) changed = true;
      for (const p of added) {
        origins.set(p.id, p);
        active.set(p.id, p);
      }
      report(t, true);
      if (active.size === 2 && peak < 2) downGap = t - started;
      if (active.size >= 3) cancelPending();
      if (active.size <= peak) return;
      if (dragging) { dragging = false; emit('leftUp'); }
      didMove = false;
      peak = active.size;
      feel = new TrackFeel();
      origin = previous = center(active);
      previousTime = groupStart = t;
      mode = 'undecided';
      candidate = null;
      [referenceSpan, referenceAngle] = shape(active, origin);
      shapeStep = 0;
      atEdge = peak === 2 && box.width > 0 &&
        Array.from(active.values()).some(p => box.width - p.x <= max(44, box.width * 0.12));
      cancelHold();
      // Passing through five contacts on the way to ten never commits dictation.
      if (speaking) { endVoice('cancel'); fired = false; }
      if (!changed && (peak === 5 || peak === 10)) armHold(t);
    }
    function multi(p, dx, dy, dt, t) {
      if (mode === 'fired') return;
      const x = p.x - origin.x, y = p.y - origin.y, travel = hypot(x, y);
      const [span, angle] = shape(active, p);
      const scale = log(span / referenceSpan), diff = angle - referenceAngle;
      const twist = atan2(sin(diff), cos(diff));
      const duration = max(0, t - groupStart);
      if (peak === 4) {
        candidate = four(x, y, span - referenceSpan, scale) || candidate;
        return;
      }
      if (mode === 'undecided' && atEdge && x <= 3 && abs(y) <= max(13, -x * 0.95)) {
        if (x <= -24 && abs(y) <= -x * 0.64) fire('notifications');
        else if (travel > 7) everMoved = true;
        return;
      }
      if (mode === 'undecided') {
        const deformation = abs(span - referenceSpan);
        const rotation = abs(twist) * referenceSpan * 0.5;
        const horizontal = abs(x) > abs(y) * 1.6;
        if (abs(scale) > 0.105 && deformation > max(5, travel * 0.70) && deformation > rotation) {
          mode = 'zoom';
        } else if (abs(twist) > 0.16 && rotation > max(5, travel * 0.70)) {
          mode = 'rotate';
        } else if (horizontal && abs(x) > 38 && duration < 220 && abs(x) / max(0.03, duration / 1000) > 325) {
          fire('page', x > 0 ? 1 : -1);
          return;
        } else if (travel > (duration < 85 ? 6 : 3.2) && (!horizontal || duration >= 220)) {
          mode = 'scroll';
          feel.chooseAxis(x, y);
        } else {
          if (travel > 7) everMoved = true;
          return;
        }
        everMoved = true;
      }
      if (mode === 'zoom' && abs(scale - shapeStep) > 0.16) {
        emit('zoom', scale > shapeStep ? 1 : -1);
        shapeStep = scale;
      } else if (mode === 'rotate' && abs(twist - shapeStep) > 0.55) {
        emit('rotate', twist > shapeStep ? 1 : -1);
        shapeStep = twist;
      } else if (mode === 'scroll') {
        const [sx, sy] = feel.scroll(dx, dy, dt);
        if (sx || sy) emit('scroll', sx, sy);
        lastScroll = t;
      }
    }
    const tapSlop = () => peak === 1 ? 4.5 : 7;
    const tapDuration = () => peak === 1 ? 310 : 380;
    function move(t) {
      report(t, false);
      if (lifted || active.size !== peak || peak < 1 || peak > 4 || changed) return;
      const p = center(active);
      const dx = p.x - previous.x, dy = p.y - previous.y;
      const dt = max(1 / 240, (t - previousTime) / 1000);
      previous = p;
      previousTime = t;
      if (peak === 2 || peak === 4) {
        multi(p, dx, dy, dt, t);
        return;
      }
      const travel = distance(p, origin);
      furthest = max(furthest, travel);
      const threshold = t - started <= tapDuration() ? tapSlop() : peak === 1 ? 1.15 : 4;
      if (travel > threshold) didMove = everMoved = true;
      if (!didMove) return;
      if (peak === 3 && !dragging) { dragging = true; emit('leftDown'); haptic(); }
      const [x, y] = feel.pointer(dx, dy, dt);
      if (x || y) emit('move', x, y);
    }
    function finishFour() {
      const p = center(active), span = shape(active, p)[0];
      const dx = p.x - origin.x, dy = p.y - origin.y;
      const delta = span - referenceSpan, scale = log(span / referenceSpan);
      const final = four(dx, dy, delta, scale);
      const settled = four(dx, dy, delta, scale, true);
      if (final) fire(final[0], final[1]);
      else if (candidate && settled && settled[0] === candidate[0] && settled[1] === candidate[1])
        fire(settled[0], settled[1]);
      // A short lift can finish before the tablet's system desktop swipe.
      // Require all four fingers to travel together. A cancelled touch never finishes.
      else if (!candidate && options.shortSwipe?.() && abs(dx) >= 22 &&
          abs(dx) >= 2 * abs(dy) && abs(delta) <= 6 && abs(scale) < .10 &&
          Array.from(active.values()).every(point => {
            const start = origins.get(point.id);
            const travel = (point.x - start.x) * Math.sign(dx);
            return travel >= 16 && abs(point.y - start.y) <= travel * .65;
          })) fire('spaces', Math.sign(dx));
      candidate = null;
    }
    function finish(removed, t) {
      // On a busy WebView the last touchend may arrive before the delayed hold callback.
      if (peak === 10) recognizeHold(t);
      endVoice('finish');
      if (!active.size) return;
      cancelHold();
      if (peak === 2 && firstLift === null) firstLift = t;
      if (!lifted && !changed && peak === 4 && active.size === 4 && mode !== 'fired') finishFour();
      lifted = true;
      for (const id of removed) active.delete(id);
      report(t, true);
      if (dragging) { dragging = false; emit('leftUp'); }
      if (active.size || fired || changed) return;
      const duration = t - started;
      if (!everMoved && furthest <= tapSlop() && duration <= tapDuration()) {
        if (peak === 1) {
          clickCount = t - lastClick < 320 && clickCount < 3 ? clickCount + 1 : 1;
          lastClick = t;
          emit('click', clickCount);
          haptic();
        } else if (peak === 2) {
          const upGap = t - firstLift;
          if (downGap <= 85 && upGap <= 80 && duration <= 225 && duration - downGap - upGap >= 32)
            secondaryClick(t);
          else cancelPending();
        } else if (peak === 3) {
          emit('lookup');
          haptic();
        }
      } else if (peak === 2 && mode === 'scroll' && t - lastScroll < 90) inertia();
    }
    // Bounds changes should release only pointer buttons, leaving independently held keys alone.
    function reset(releaseRemote = true) {
      endVoice('cancel');
      cancelHold();
      cancelPending();
      stopMomentum();
      const hadContacts = active.size > 0;
      active.clear();
      origins.clear();
      peak = clickCount = 0;
      fired = blocked = false;
      lastSample = lastClick = lastReport = -Infinity;
      clearRecognition();
      if (releaseRemote) presented = false;
      if (dragging) { dragging = false; emit('leftUp', 0, 0, false); }
      if (hadContacts) {
        if (releaseRemote) emit('release', 0, 0, false);
        contacts(0, []);
      }
    }
    function setLesson(index) {
      reset();
      lesson = Number.isInteger(index) && index >= 0 && index < lessons.length ? index : -1;
      passed = false;
    }
    function update(points, t = now(), endedPoints = []) {
      if (!Number.isFinite(t) || !Array.isArray(points) || !Array.isArray(endedPoints)) {
        reset();
        return;
      }
      if (blocked) {
        if (!points.length) blocked = false;
        return;
      }
      t = max(t, lastSample);
      lastSample = t;
      if (secondary && t >= secondary.until) finishSecondary(secondary);
      if (!active.size && !points.length) return;
      const box = size();
      const next = new Map(), removed = [], added = [];
      function abort() {
        reset(false);
        blocked = points.length > 0;
      }
      for (const p of points) {
        if (!p || !Number.isFinite(p.x) || !Number.isFinite(p.y) || p.id == null ||
            next.has(p.id) || !inside(p, box)) return abort();
        const snapshot = {id: p.id, x: p.x, y: p.y};
        next.set(p.id, snapshot);
        if (!active.has(p.id)) added.push(snapshot);
      }
      for (const id of active.keys()) {
        if (next.has(id)) active.set(id, next.get(id));
        else removed.push(id);
      }
      // Include lift coordinates to avoid converting a quick flick into a tap.
      for (const p of endedPoints) {
        if (!p || !active.has(p.id) || next.has(p.id)) continue;
        if (!Number.isFinite(p.x) || !Number.isFinite(p.y) || !inside(p, box)) return abort();
        active.set(p.id, p);
      }
      if (added.length && removed.length) return abort();
      measure();
      if (added.length) begin(added, t, box);
      else if (removed.length) finish(removed, t);
      else {
        recognizeHold(t);
        move(t);
      }
    }
    return {update, reset, setLesson, dismissKeyboard, practiceKeyboard};
  }
  root.PadGestures = {create, lessons, frame};
  if (typeof module !== 'undefined' && module.exports) module.exports = root.PadGestures;
})(typeof window !== 'undefined' ? window : globalThis);
