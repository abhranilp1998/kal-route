// Cache a single local shell, never the timetable, maps, live observations,
// browser permissions, or user-supplied URLs. Fetch current files online and
// fall back to the last successful load only on network failures.
const base = new URL(self.registration.scope);
const prefix = 'kal-route:' + base.pathname + ':shell:';
const name = prefix + '1';
const entry = new URL('index.html', base).href;
const initial = ['index.html', 'install.js', 'manifest.json', 'icons/Icon-192.png'];
self.addEventListener('install', event => {
  event.waitUntil(caches.open(name).then(cache => cache.addAll(initial))
    .catch(() => {}).then(() => self.skipWaiting()));
});
self.addEventListener('activate', event => {
  event.waitUntil(Promise.all([
    self.clients.claim(),
    caches.keys().then(keys => Promise.all(keys.filter(key => key.startsWith(prefix) && key !== name)
      .map(key => caches.delete(key)))).catch(() => {}),
  ]));
});
const shell = /^(?:index\.html|install\.js|manifest\.json|icons\/Icon-(?:maskable-)?(?:192|512)\.png|flutter_bootstrap\.js|main\.dart\.js|drift_worker\.js|sqlite3\.wasm|canvaskit\/(?:chromium\/)?canvaskit\.(?:js|wasm)|assets\/(?:AssetManifest\.bin(?:\.json)?|FontManifest\.json|fonts\/MaterialIcons-Regular\.otf|assets\/(?:kolkata_water|rail-stations)\.json|shaders\/[\w.-]+\.frag))$/;
self.addEventListener('fetch', event => {
  const req = event.request;
  if (req.method !== 'GET' || req.headers.has('range')) return;
  const url = new URL(req.url);
  if (url.origin !== base.origin || !url.pathname.startsWith(base.pathname)) return;
  const path = url.pathname.slice(base.pathname.length);
  const nav = req.mode === 'navigate' && (path === '' || path === 'index.html');
  const directory = /^assets\/assets\/(?:india_transit|live_networks|open_networks)\.json$/.test(path);
  if (!nav && ((!shell.test(path) && !directory) || url.search)) return;
  const key = nav ? entry : url.href;
  const network = fetch(req);
  const saved = network.then(async response => {
    if (response.status !== 200 || response.redirected || (!nav && response.headers.get('Content-Type')?.includes('text/html'))) return;
    const copy = response.clone();
    await (await caches.open(name)).put(key, copy);
  }).catch(() => {});
  event.waitUntil(saved);
  event.respondWith(network.catch(async () => {
    const cached = await caches.match(key, {cacheName:name}).catch(() => null);
    if (cached) return cached;
    if (nav) return new Response('Reconnect to open Kal Route for the first time.', {
      status:503, headers:{'Content-Type':'text/plain; charset=utf-8'},
    });
    return Response.error();
  }));
});
