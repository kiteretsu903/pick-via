// Explicit locale URLs are authoritative. No storage, language sniffing or redirect
// can override an English selection, including when browser storage is blocked.
(() => {
  const selector = document.querySelector('#website-language');
  if (!selector) return;
  selector.addEventListener('change', () => {
    const destination = new URL(selector.value, window.location.href);
    destination.search = window.location.search;
    destination.hash = window.location.hash;
    window.location.assign(destination.href);
  });
})();

(() => {
  const badges = document.querySelectorAll('[data-gh-stars]');
  if (!badges.length || typeof fetch !== 'function') return;
  fetch('https://api.github.com/repos/kiteretsu903/pick-via', {
    headers: { Accept: 'application/vnd.github+json' },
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
