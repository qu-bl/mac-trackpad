'use strict';
(() => {
  const $ = selector => document.querySelector(selector);
  const video = $('video'), still = $('#still'), demo = $('.demo'), stage = $('.stage');
  const dialog = $('dialog'), grid = $('.gallery'), toggle = $('.toggle');
  const reduce = matchMedia('(prefers-reduced-motion: reduce)');
  let wanted = !reduce.matches && !navigator.connection?.saveData;
  let current = 0, visible = true, serial = 0;
  const number = i => String(i+1).padStart(2,'0');

  function playerState() {
    const active = !video.paused && !video.ended;
    toggle.setAttribute('aria-label', active ? '暂停动画' : '播放动画');
    toggle.querySelector('use').setAttribute('href',active ? '#pause' : '#play');
  }

  function playback() {
    if (!wanted || document.hidden || dialog.open || !visible) {
      video.pause();
      playerState();
      return;
    }
    const request = ++serial;
    if (!video.hasAttribute('src')) video.src = 'assets/'+current+'.mp4';
    video.muted = true;
    video.play().catch(error => {
      if (request !== serial || error.name === 'AbortError') return;
      wanted = false;
      playerState();
    });
  }
  video.addEventListener('playing',() => {
    if (!video.paused) stage.classList.add('playing');
    playerState();
  });
  video.addEventListener('pause',playerState);
  video.addEventListener('error',() => {
    stage.classList.remove('playing');
    toggle.hidden = true;
    $('#instruction').classList.remove('sr');
  });
  function show(i) {
    current = (i + lessons.length) % lessons.length;
    const item = lessons[current];
    ++serial;
    video.pause();
    stage.classList.remove('playing');
    video.removeAttribute('src');
    video.load();
    still.src = 'assets/'+current+'.jpg';
    still.alt = item.title;
    $('.counter b').textContent = number(current);
    $('.name').textContent = item.title;
    $('.now').setAttribute('aria-label',number(current)+' '+item.title+'，打开全部手势');
    $('#instruction').textContent = item.detail;
    $('#instruction').classList.add('sr');
    toggle.hidden = false;
    playback();
  }

  $('.controls').hidden = false;
  $('.back').onclick = () => show(current-1);
  $('.forward').onclick = () => show(current+1);
  toggle.onclick = () => { wanted = video.paused; playback(); };
  demo.addEventListener('keydown', e => {
    if (e.key === 'ArrowRight' || e.key === 'ArrowLeft') {
      e.preventDefault();
      show(current + (e.key === 'ArrowRight' ? 1 : -1));
    }
  });
  let touch;
  stage.addEventListener('touchstart', e => { touch = e.touches.length === 1 ? e.touches[0] : null; }, {passive:true});
  stage.addEventListener('touchend', e => {
    if (!touch) return;
    const dx = e.changedTouches[0].clientX-touch.clientX;
    const dy = e.changedTouches[0].clientY-touch.clientY;
    if (Math.abs(dx)>38 && Math.abs(dx)>Math.abs(dy)*1.4) show(current+(dx<0?1:-1));
    touch=null;
  }, {passive:true});
  function openGallery() {
    if (!grid.childElementCount) {
      lessons.forEach(({title,detail},i) => {
        const button=document.createElement('button');
        const image=new Image(864,864);
        image.src='assets/'+i+'.jpg';
        image.alt='';
        button.title=detail;
        button.append(image,title);
        button.onclick=() => {
          show(i);
          dialog.close();
          demo.scrollIntoView({block:'center'});
          $('.now').focus({preventScroll:true});
        };
        grid.append(button);
      });
    }
    [...grid.children].forEach((el,i)=>el.setAttribute('aria-current',String(i===current)));
    dialog.showModal();
    grid.children[current].focus();
    playback();
  }
  if (dialog.showModal) {
    for (const button of document.querySelectorAll('[data-gallery]')) {
      button.hidden=false;
      button.onclick=openGallery;
    }
    $('.close').onclick=()=>dialog.close();
    dialog.addEventListener('close',playback);
    dialog.addEventListener('click',e=>{
      const rect=dialog.getBoundingClientRect();
      if(e.target===dialog && (e.clientX<rect.left || e.clientX>rect.right || e.clientY<rect.top || e.clientY>rect.bottom)) dialog.close();
    });
  }
  document.addEventListener('visibilitychange',playback);
  reduce.addEventListener('change',()=>{ wanted=!reduce.matches; playback(); });
  if ('IntersectionObserver' in window) {
    new IntersectionObserver(([entry])=>{ visible=entry.isIntersecting; playback(); }).observe(demo);
  } else playback();

  const copy=$('#copy-code'), status=$('.status');
  copy.hidden=false;
  copy.onclick=async()=>{
    const code=$('code');
    try {
      await navigator.clipboard.writeText(code.textContent);
      status.textContent='克隆命令已复制';
    } catch {
      const range=document.createRange();
      range.selectNodeContents(code);
      const selection=window.getSelection();
      selection.removeAllRanges();
      selection.addRange(range);
      status.textContent='命令已选中，请手动复制';
    }
  };
})();
