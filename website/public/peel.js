const { platform, inapp } = document.documentElement.dataset;
const reduceMotion = matchMedia('(prefers-reduced-motion: reduce)');

// The app's welcome sticker changes expression only when tapped.
const reaction = document.querySelector('.reaction');
const moods = ['Laughing face, lol, same', 'Unimpressed face, nope', 'Winking face, be right back'];
let mood = 0;
reaction.disabled = false;
reaction.addEventListener('click', () => {
  mood = (mood + 1) % moods.length;
  reaction.setAttribute('aria-label', moods[mood] + '. Show another sticker');
  for (const part of reaction.querySelectorAll('[data-mood]')) {
    part.setAttribute('display', Number(part.dataset.mood) === mood ? 'inline' : 'none');
  }
  if (reduceMotion.matches || !reaction.animate) return;
  const timing = { duration: 320, easing: 'cubic-bezier(.2,.7,.3,1)' };
  reaction.querySelector('.face').animate([
    { transform: 'rotate(8deg) scale(.96)' }, { transform: 'none' },
  ], timing);
  reaction.querySelector('.caption').animate([
    { transform: 'translateY(8px) rotate(-6deg)' }, { transform: 'none' },
  ], timing);
});

if (typeof HTMLDialogElement !== 'undefined') {
  for (const dialog of document.querySelectorAll('dialog')) {
    dialog.addEventListener('click', event => {
      if (event.target !== dialog) return;
      const { left, right, top, bottom } = dialog.getBoundingClientRect();
      const { clientX: x, clientY: y } = event;
      if (x < left || x > right || y < top || y > bottom) dialog.close();
    });
  }

  const viewer = document.querySelector('#viewer');
  for (const link of document.querySelectorAll('.preview')) {
    link.setAttribute('aria-haspopup', 'dialog');
    link.addEventListener('click', event => {
      if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
      event.preventDefault();
      viewer.querySelector('picture')?.remove();
      viewer.append(link.querySelector('picture').cloneNode(true));
      viewer.showModal();
    });
  }

  if (platform === 'desktop') {
    const button = document.querySelector('.scan');
    import('/assets/qr.4fb51745.js').then(({ qrSvg }) => {
      document.querySelector('#qr').innerHTML = qrSvg(location.origin + '/');
      button.addEventListener('click', () => document.querySelector('#scan-dialog').showModal());
      button.hidden = false;
    }).catch(() => { /* The direct link still works without the QR module. */ });
  }
}

if (platform === 'android') {
  const get = document.querySelector('#get');
  const steps = get.querySelector('.install');
  const dock = document.querySelector('.dock');
  const end = document.querySelector('[data-end-cta]');
  const topLink = get.querySelector('[data-apk-link]');

  if (inapp !== undefined) {
    const open = get.querySelector('[data-open-browser]');
    open.href = 'intent://' + location.host + '/#Intent;scheme=https;action=android.intent.action.VIEW;end';
    end.querySelector('[data-apk-link]').replaceWith(open.cloneNode(true));
  }

  for (const link of document.querySelectorAll('[data-apk-link]')) {
    link.addEventListener('click', () => {
      steps.hidden = false;
      dock.hidden = true;
      if (link.closest('#get') === null) {
        (inapp === undefined ? topLink : get.querySelector('[data-open-browser]')).focus({ preventScroll: true });
      }
      get.scrollIntoView({ block: 'nearest', behavior: reduceMotion.matches ? 'instant' : 'smooth' });
    });
  }

  if (inapp === undefined && 'IntersectionObserver' in window) {
    const observer = new IntersectionObserver(() => {
      dock.hidden = !steps.hidden || get.getBoundingClientRect().bottom >= 0 ||
        end.getBoundingClientRect().top <= innerHeight;
    });
    observer.observe(get);
    observer.observe(end);
  }
}
