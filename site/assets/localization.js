// Explicit locale URLs are authoritative. Manual selection of English persists
// in storage (or ?lang=en when storage is blocked) so auto-detection stays off.
(() => {
  const selectors = document.querySelectorAll('[data-locale-select], #website-language');
  selectors.forEach(selector => {
    selector.addEventListener('change', () => {
      const option = selector.selectedOptions && selector.selectedOptions[0];
      const locale = option ? option.dataset.locale : '';
      const destination = new URL(selector.value, window.location.href);
      destination.search = window.location.search;
      destination.hash = window.location.hash;
      if (locale === 'en') {
        let persisted = false;
        try {
          localStorage.setItem('pickvia-locale', 'en');
          persisted = true;
        } catch {}
        try {
          sessionStorage.setItem('pickvia-locale', 'en');
          persisted = true;
        } catch {}
        if (!persisted) {
          destination.searchParams.set('lang', 'en');
        } else {
          destination.searchParams.delete('lang');
        }
      } else if (locale) {
        try { localStorage.removeItem('pickvia-locale'); } catch {}
        try { sessionStorage.removeItem('pickvia-locale'); } catch {}
        destination.searchParams.delete('lang');
      }
      window.location.assign(destination.href);
    });
  });
})();

(() => {
  const badges = document.querySelectorAll('[data-gh-stars]');
  if (!badges.length || typeof fetch !== 'function') return;
  fetch('https://api.github.com/repos/kiteretsu903/pick-via', {
    headers: { Accept: 'application/vnd.github+json' },
    referrerPolicy: 'no-referrer',
    credentials: 'omit',
  })
    .then(response => (response.ok ? response.json() : null))
    .then(data => {
      if (!data || typeof data.stargazers_count !== 'number') return;
      const formatted = new Intl.NumberFormat(document.documentElement.lang || 'en').format(data.stargazers_count);
      badges.forEach(badge => {
        badge.textContent = formatted;
        badge.hidden = false;
      });
    })
    .catch(() => {});
})();
