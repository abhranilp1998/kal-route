// Load the planner only after a choice. Capture Chrome's one-shot event even
// when it arrives before the Flutter engine or while the planner is open.
(() => {
  const dialog = document.querySelector('#choices');
  const install = document.querySelector('#install');
  const browse = document.querySelector('#browse');
  const message = document.querySelector('#message');
  const verify = document.querySelector('#verify');
  const manifest = document.querySelector('link[rel="manifest"]').href;
  const help = document.querySelector('#help');
  const loading = document.querySelector('#loading');
  const standalone = matchMedia('(display-mode: standalone)');
  const key = 'kal-route:browser-v1';
  let prompt, requested = false, installed = false, pending = false, started = false;
  const inApp = () => standalone.matches || navigator.standalone === true;
  function update() {
    install.hidden = installed || pending || inApp();
    verify.hidden = !pending || installed || inApp();
    install.disabled = requested;
    if (started || inApp()) browse.textContent = 'Back to planner';
    if (inApp()) message.textContent = 'You’re using Kal Route in its own window.';
  }
  // Chrome can dispatch appinstalled before Play finishes. A 1 × 1 shortcut
  // is not a successful installation. Ask only about this exact web app.
  async function checkInstalled(manual = false) {
    if (inApp()) return;
    try {
      const apps = await navigator.getInstalledRelatedApps?.();
      const match = apps?.some(app => app.platform === 'webapp' && app.url &&
        new URL(app.url, manifest).href === manifest);
      if (match && !inApp()) {
        installed = true;
        pending = false;
        prompt = null;
        message.textContent = 'Kal Route is installed. Open it from your app list.';
        update();
        return;
      }
    } catch (_) { /* A blocked API cannot prove installation. */ }
    if (manual && !installed && !inApp()) {
      pending = false;
      help.open = true;
      message.textContent = 'Installation unconfirmed. Check Android Settings → Apps. Cancel any shortcut offer. If Kal Route is missing, check Google Play and try again.';
      update();
    }
  }
  verify.onclick = () => checkInstalled(true);
  function requestedInstall() {
    if (installed || pending || inApp()) return;
    pending = true;
    prompt = null;
    message.textContent = 'Installation requested. Cancel any shortcut or 1 × 1 prompt. Check Android Settings → Apps for Kal Route.';
    update();
    for (const delay of [3000, 8000, 16000]) {
      setTimeout(() => { if (pending && !installed) checkInstalled(); }, delay);
    }
  }
  window.addEventListener('beforeinstallprompt', event => {
    if (typeof event.prompt !== 'function' || inApp() || installed) return;
    event.preventDefault();
    prompt = event;
    update();
    if (help.open) message.textContent = 'Chrome is ready. Tap Install web app to continue.';
  });
  window.addEventListener('appinstalled', requestedInstall);
  standalone.addEventListener?.('change', update);
  install.onclick = async () => {
    if (requested || installed || pending || inApp()) return;
    if (!prompt) {
      help.open = true;
      message.textContent = !isSecureContext
        ? 'Installation needs a secure connection. Open the HTTPS site in Chrome.'
        : 'No install prompt yet. Try Chrome’s menu. If it only offers a shortcut, continue in the browser.';
      return;
    }
    const current = prompt;
    prompt = null;
    requested = true;
    update();
    try {
      const result = await current.prompt();
      const choice = result || await current.userChoice;
      if (choice?.outcome === 'accepted') requestedInstall();
      else if (!installed && !pending) message.textContent = 'Installation cancelled. You can keep using the browser.';
    } catch (_) {
      help.open = true;
      message.textContent = 'Chrome could not start installation. Use its menu or continue in the browser.';
    } finally {
      requested = false;
      update();
    }
  };

  // Only our own static app files can be cached. A blocked service worker
  // or quota error must not prevent using the connected app.
  const worker = 'serviceWorker' in navigator && isSecureContext
    ? navigator.serviceWorker.register('kal-route-sw.js', {scope:'./', updateViaCache:'none'})
      .then(() => navigator.serviceWorker.ready).catch(() => null)
    : Promise.resolve(null);

  function start() {
    if (dialog.open) dialog.close();
    if (started) return;
    // Flutter's preferences plugin reads site storage during bootstrap.
    // A blocked read otherwise leaves the rider looking at a blank canvas.
    try {
      localStorage.getItem(key);
    } catch (_) {
      window.kalRouteLoadError('Allow site storage for Kal Route in your browser settings, then try again. Your saved trips stay in this browser.');
      return;
    }
    started = true;
    try { localStorage.setItem(key, '1'); } catch (_) { /* still allow read-only access */ }
    loading.hidden = false;
    const script = document.createElement('script');
    script.src = 'flutter_bootstrap.js';
    script.onerror = window.kalRouteLoadError;
    // Give a newly installed worker a chance to capture the first load.
    Promise.race([worker, new Promise(resolve => setTimeout(resolve, 1200))])
      .then(() => document.body.appendChild(script));
  }
  window.kalRouteLoadError = (detail) => {
    loading.hidden = false;
    loading.textContent = typeof detail === 'string' ? detail :
      'Could not open Kal Route. Check your connection and available storage.';
    const retry = document.createElement('button');
    retry.textContent = 'Try again';
    retry.onclick = () => location.reload();
    loading.append(retry);
  };
  window.kalRouteOptions = () => {
    update();
    checkInstalled();
    if (!dialog.open) dialog.showModal();
    dialog.scrollTop = 0;
  };
  browse.onclick = start;
  dialog.addEventListener('cancel', () => { if (!started) start(); });
  let returning = false;
  try { returning = localStorage.getItem(key) === '1'; } catch (_) { /* optional */ }
  const explicit = new URLSearchParams(location.search).get('install') === '1';
  if (inApp() || (!explicit && (returning || location.hash.startsWith('#/')))) start();
  else window.kalRouteOptions();
})();
