// Homepage floating header, expandable Explore drawer, scroll-revealed Download pill,
// and real-capture 4-tab studio cross-fader (ProperMultitask pattern).
(() => {
  const header = document.querySelector('header.home-header');
  const veil = document.getElementById('veil');
  const selector = document.getElementById('selector');
  const chapList = document.getElementById('chapList');
  const mini = document.getElementById('mini');
  const sky = document.getElementById('sky');
  const reduce = matchMedia('(prefers-reduced-motion: reduce)');

  if (!header || !selector || !chapList) return;

  const galleryButtons = Array.from(header.querySelectorAll('#gallery button[data-to]'));
  const navTargets = Array.from(header.querySelectorAll('[data-to]'));
  const tour = document.getElementById('tour');
  const heroDownload = sky ? sky.querySelector('.download') : null;
  let downloadEdge = 360;

  function measure() {
    const label = selector.querySelector('span');
    if (mini) header.style.setProperty('--download-width', `${mini.offsetWidth}px`);
    if (label) header.style.setProperty('--explore-width', `${label.offsetWidth}px`);
    if (heroDownload) {
      downloadEdge = heroDownload.getBoundingClientRect().bottom + window.scrollY - 60;
    }
    updateNavigation();
  }

  function setExpanded(open) {
    header.classList.toggle('expanded', open);
    selector.setAttribute('aria-expanded', String(open));
    chapList.inert = !open;
    if (open && mini) {
      mini.inert = false;
    } else {
      updateNavigation();
    }
  }

  function goToSection(id) {
    const target = document.getElementById(id);
    if (!target) return;
    setExpanded(false);
    const top = id === 'sky' ? 0 : Math.max(0, target.getBoundingClientRect().top + window.scrollY);
    window.scrollTo({ top, behavior: reduce.matches ? 'instant' : 'smooth' });
  }

  function updateNavigation() {
    const y = window.scrollY;
    if (mini && !header.classList.contains('expanded')) {
      mini.inert = y < downloadEdge;
    }

    let current = galleryButtons[0] ? galleryButtons[0].dataset.to : '';
    const probe = y + window.innerHeight * 0.35;
    for (const btn of galleryButtons) {
      const section = document.getElementById(btn.dataset.to);
      if (section && section.offsetTop <= probe) {
        current = btn.dataset.to;
      }
    }
    galleryButtons.forEach(btn => {
      if (btn.dataset.to === current) btn.setAttribute('aria-current', 'location');
      else btn.removeAttribute('aria-current');
    });
  }

  selector.addEventListener('click', () => {
    setExpanded(!header.classList.contains('expanded'));
  });

  if (veil) {
    veil.addEventListener('click', () => setExpanded(false));
  }

  navTargets.forEach(btn => {
    btn.addEventListener('click', () => goToSection(btn.dataset.to));
  });

  if (tour) {
    tour.addEventListener('click', event => {
      event.preventDefault();
      goToSection('workspace');
    });
  }

  window.addEventListener('keydown', event => {
    if (event.key === 'Escape' && header.classList.contains('expanded')) {
      event.preventDefault();
      setExpanded(false);
      selector.focus({ preventScroll: true });
    }
  });

  let raf = 0;
  function onScroll() {
    if (raf) return;
    raf = requestAnimationFrame(() => {
      raf = 0;
      updateNavigation();
    });
  }

  window.addEventListener('scroll', onScroll, { passive: true });
  window.addEventListener('resize', measure, { passive: true });
  measure();

  // Real-capture 4-tab studio switcher (#workspace)
  const tabsWrap = document.querySelector('#workspace .tabs');
  const studio = document.getElementById('studio');
  const caption = document.querySelector('[data-studio-caption]');
  if (!tabsWrap || !studio) return;

  const tabs = Array.from(tabsWrap.querySelectorAll('button[data-tab]'));
  const slides = Array.from(studio.querySelectorAll('[data-slide]'));

  function selectTab(key, moveFocus = false) {
    tabs.forEach(tab => {
      const active = tab.dataset.tab === key;
      tab.setAttribute('aria-pressed', active ? 'true' : 'false');
      if (active) {
        if (caption && tab.dataset.caption) caption.textContent = tab.dataset.caption;
        if (moveFocus) tab.focus();
      }
    });
    slides.forEach(slide => {
      const active = slide.dataset.slide === key;
      slide.classList.toggle('is-active', active);
      slide.setAttribute('aria-hidden', active ? 'false' : 'true');
    });
  }

  tabs.forEach((tab, index) => {
    tab.addEventListener('click', () => selectTab(tab.dataset.tab));
    tab.addEventListener('keydown', event => {
      if (event.key === 'ArrowRight') {
        event.preventDefault();
        selectTab(tabs[(index + 1) % tabs.length].dataset.tab, true);
      } else if (event.key === 'ArrowLeft') {
        event.preventDefault();
        selectTab(tabs[(index - 1 + tabs.length) % tabs.length].dataset.tab, true);
      }
    });
  });

  if (tabs[0]) selectTab(tabs[0].dataset.tab);
})();
