// System-synced Light/Dark theme controller (ProperMultitask theme.js pattern).
// Defaults to OS prefers-color-scheme; manual toggle stores override in sessionStorage;
// returning to the OS appearance clears the override and resumes automatic OS sync.
(() => {
  const systemTheme = matchMedia('(prefers-color-scheme: dark)');
  const systemTone = () => (systemTheme.matches ? 'dark' : 'light');

  function readTheme() {
    try {
      const saved = sessionStorage.getItem('theme');
      if (saved === 'dark' || saved === 'light') return saved;
    } catch {}
    return systemTone();
  }

  const root = document.documentElement;
  const button = document.getElementById('theme');

  function apply(tone, manual = false) {
    root.dataset.theme = tone;
    if (button) {
      const label =
        tone === 'dark'
          ? button.dataset.labelLight || 'Light'
          : button.dataset.labelDark || 'Dark';
      button.title = label;
      button.setAttribute('aria-label', label);
    }
    if (!manual) return;
    try {
      if (tone === systemTone()) sessionStorage.removeItem('theme');
      else sessionStorage.setItem('theme', tone);
    } catch {}
  }

  apply(readTheme());

  if (button) {
    button.addEventListener('click', () => {
      apply(root.dataset.theme === 'dark' ? 'light' : 'dark', true);
    });
  }

  const sync = () => apply(readTheme());
  if (typeof systemTheme.addEventListener === 'function') {
    systemTheme.addEventListener('change', sync);
  } else if (typeof systemTheme.addListener === 'function') {
    systemTheme.addListener(sync);
  }
  window.addEventListener('pageshow', event => {
    if (event.persisted) sync();
  });
})();
