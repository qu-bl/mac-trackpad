'use strict';
(() => {
  const $ = selector => document.querySelector(selector);
  const stage = $('.stage'), gallery = $('.gallery'), library = $('.library');
  const guide = $('#connect'), lines = document.querySelectorAll('.lines p');
  const dots = lessons.map(() => $('.progress').appendChild(document.createElement('i')));
  const reduced = matchMedia('(prefers-reduced-motion: reduce)');
  const allowAutoplay = () => !reduced.matches && !navigator.connection?.saveData;
  const wrap = index => (index + lessons.length) % lessons.length;
  let wanted = allowAutoplay(), current = 0, target = 0, sequence = 0;
  let frame = $('.frame.active'), video, lastFrame = false;
  const blocked = () => document.hidden || library.open || guide.open;

  function updateCaption() {
    const item = lessons[current];
    $('.caption span').textContent = item.title;
    const line = item.id === 'keyboard' ? lines.length - 1 : current % (lines.length - 1);
    lines.forEach((el, i) => el.classList.toggle('lit', i === line));
    $('.caption').title = item.detail;
    $('.caption').setAttribute('aria-label', item.title + '，第 ' + (current + 1) + ' 个手势，查看全部手势');
    $('#instruction').textContent = item.detail;
    dots.forEach((dot, i) => dot.classList.toggle('current', i === current));
  }

  // Each clip plays twice. Warm only the next still, never download the whole reel up front.
  function attachVideo() {
    lastFrame = false;
    const clip = document.createElement('video');
    clip.muted = true;
    clip.playsInline = true;
    clip.disablePictureInPicture = true;
    clip.src = 'assets/' + current + '.mp4';
    clip.onplaying = () => {
      if (clip !== video || clip.paused) return;
      frame.classList.add('ready');
      if (!navigator.connection?.saveData) {
        const next = new Image();
        next.src = 'assets/' + wrap(current + 1) + '.jpg';
      }
    };
    clip.onended = () => {
      if (clip !== video || !wanted || blocked()) return;
      if (lastFrame) show(current + 1);
      else {
        lastFrame = true;
        clip.currentTime = 0;
        playback();
      }
    };
    clip.onerror = () => {
      if (clip !== video) return;
      frame.classList.remove('ready');
      clip.remove();
      video = null;
      wanted = false;
      playback();
    };
    frame.append(clip);
    return clip;
  }

  function playback() {
    if (blocked() || !wanted || target !== current) {
      video?.pause();
      return;
    }
    if (!video) video = attachVideo();
    const clip = video;
    clip.play().catch(error => {
      if (video !== clip || error.name === 'AbortError' || blocked()) return;
      wanted = false;
      playback();
    });
  }

  async function show(index) {
    const request = ++sequence;
    target = wrap(index);
    if (target === current) return playback();
    video?.pause();
    const img = new Image(864, 864);
    img.alt = '';
    img.src = 'assets/' + target + '.jpg';
    // Keep the last decoded frame visible while a swipe or a slow request settles.
    try { await img.decode(); } catch {
      if (sequence !== request) return;
      target = current;
      wanted = false;
      return playback();
    }
    if (sequence !== request) return;
    const next = $('.frame:not(.active)');
    next.classList.remove('ready');
    next.replaceChildren(img);
    frame.classList.remove('active');
    next.classList.add('active');
    frame = next;
    current = target;
    video = null;
    updateCaption();
    playback();
  }

  $('.prev').onclick = () => show(target - 1);
  $('.next').onclick = () => show(target + 1);
  function tap() {
    wanted = !wanted;
    playback();
  }
  document.addEventListener('visibilitychange', playback);
  window.addEventListener('pageshow', playback);
  reduced.addEventListener('change', () => { wanted = allowAutoplay(); playback(); });

  let drag;
  stage.onpointerdown = e => {
    if (!e.isPrimary || e.button !== 0) { drag = null; return; }
    stage.setPointerCapture(e.pointerId);
    drag = {id: e.pointerId, x: e.clientX, y: e.clientY};
  };
  stage.onpointercancel = () => { drag = null; };
  stage.onpointerup = e => {
    if (drag?.id !== e.pointerId) return;
    const dx = e.clientX - drag.x, dy = e.clientY - drag.y;
    drag = null;
    if (Math.abs(dx) > Math.max(32, Math.abs(dy) * 1.4)) show(target + (dx < 0 ? 1 : -1));
    else if (Math.hypot(dx, dy) < 8) tap();
  };

  function openGallery() {
    if (!gallery.childElementCount) {
      lessons.forEach(({title, detail}, i) => {
        const button = document.createElement('button');
        const image = new Image(864, 864);
        image.alt = '';
        image.src = 'assets/' + i + '.jpg';
        button.title = detail;
        button.append(image, title);
        button.onclick = () => { show(i); library.close(); };
        gallery.append(button);
      });
    }
    [...gallery.children].forEach((el, i) => el.setAttribute('aria-current', String(i === current)));
    library.showModal();
    gallery.children[current].focus({preventScroll:true});
    gallery.children[current].scrollIntoView({block:'nearest'});
    playback();
  }

  function openGuide() {
    if (!guide.open) guide.showModal();
    playback();
  }

  for (const dialog of [library, guide]) {
    dialog.querySelector('.close').onclick = () => dialog.close();
    dialog.addEventListener('close', () => {
      if (dialog === guide && location.hash === '#connect') {
        history.replaceState(null, '', location.pathname + location.search);
      }
      playback();
    });
    dialog.onclick = e => {
      const {left, right, top, bottom} = dialog.getBoundingClientRect();
      if (e.target === dialog && (e.clientX < left || e.clientX > right || e.clientY < top || e.clientY > bottom)) dialog.close();
    };
  }
  if (library.showModal) {
    $('.caption').onclick = openGallery;
    $('.guide').onclick = e => {
      if (e.metaKey || e.ctrlKey || e.shiftKey || e.altKey) return;
      e.preventDefault();
      openGuide();
    };
    function followLink() {
      if (location.hash === '#connect') openGuide();
    }
    window.addEventListener('hashchange', followLink);
    followLink();
  } else {
    $('.caption').disabled = true;
  }

  document.addEventListener('keydown', e => {
    if (blocked() || e.metaKey || e.ctrlKey || e.altKey) return;
    if (e.key === 'ArrowLeft' || e.key === 'ArrowRight') {
      e.preventDefault();
      show(target + (e.key === 'ArrowRight' ? 1 : -1));
    } else if ((e.code === 'Space' && e.target === document.body) ||
               (e.target === stage && (e.key === 'Enter' || e.code === 'Space'))) {
      e.preventDefault();
      tap();
    }
  });

  $('.toolbar').hidden = false;
  updateCaption();
  playback();
})();
